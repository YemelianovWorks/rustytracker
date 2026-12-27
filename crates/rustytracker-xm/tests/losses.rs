use rustytracker_core::{EffectCommand, Filter, Module, Note, Pattern, PatternCell};
use rustytracker_xm::{describe_xm_losses, write_xm_module};

const PANNING: u8 = 0x08;
const FILTER: u8 = 0x23;

fn losses(module: &Module) -> Vec<String> {
    describe_xm_losses(module, &write_xm_module(module).unwrap()).unwrap()
}

/// A song with these effects in its first cell.
fn song(effects: &[(u8, u8)]) -> Module {
    let mut module = Module::empty();
    let old = &module.patterns[0];
    let mut pattern = Pattern::new(old.rows(), old.channels(), effects.len().max(2) as u8);
    let mut cell = PatternCell {
        note: Note::Key(49),
        ..pattern.cell(0, 0).unwrap().clone()
    };
    for (slot, &(effect, operand)) in cell.effects.iter_mut().zip(effects) {
        *slot = EffectCommand { effect, operand };
    }
    pattern.set_cell(0, 0, cell).unwrap();
    module.patterns[0] = pattern;
    module
}

#[test]
fn what_xm_has_is_kept() {
    assert_eq!(losses(&Module::empty()), [""; 0]);
    assert_eq!(losses(&song(&[(PANNING, 0x87), (0x0a, 0x0f)])), [""; 0]);
}

#[test]
fn a_third_effect_is_lost() {
    let module = song(&[(0x0c, 255), (0x04, 0x37), (0x0a, 0x0f)]);
    assert_eq!(
        losses(&module),
        ["Notes or effects in 1 cells that XM does not have"]
    );
}

#[test]
fn filters_are_lost_unless_they_are_open() {
    let mut module = song(&[(0, 0), (FILTER, 40)]);
    module.instruments[0].filter = Some(Filter {
        cutoff: Some(127),
        ..Filter::default()
    });
    assert_eq!(losses(&module).len(), 1);
    module.instruments[0].filter = Some(Filter {
        cutoff: Some(60),
        ..Filter::default()
    });
    assert_eq!(
        losses(&module),
        [
            "Notes or effects in 1 cells that XM does not have",
            "Filters and pitch envelopes of instruments"
        ]
    );
}

#[test]
fn a_damaged_file_is_an_error() {
    assert!(describe_xm_losses(&Module::empty(), b"Extended Module: ").is_err());
}
