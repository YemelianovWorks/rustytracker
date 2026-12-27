//! What a song loses when it is saved as XM.

use crate::{parse_xm_module, XmResult};
use rustytracker_core::{EffectCommand, Envelope, Instrument, Module, PatternCell};

const EFFECT_PANNING: u8 = 0x08;
/// A cutoff that is all the way open lets everything through.
const OPEN_CUTOFF: u8 = 127;

/// Compares `module` with `file`, the XM it was written to, and says what is
/// missing there, a line for each kind of loss.
pub fn describe_xm_losses(module: &Module, file: &[u8]) -> XmResult<Vec<String>> {
    let saved = parse_xm_module(file)?;
    let instruments = || module.instruments.iter().zip(&saved.instruments);
    let mut losses = Vec::new();

    let cells = count_changed_cells(module, &saved);
    if cells > 0 {
        losses.push(format!(
            "Notes or effects in {cells} cells that XM does not have"
        ));
    }
    if instruments().any(|(old, _)| old.pitch_envelope.point_count > 0 || filters(old)) {
        losses.push("Filters and pitch envelopes of instruments".to_owned());
    }
    if instruments().any(|(old, new)| {
        !keeps_envelope(&new.volume_envelope, &old.volume_envelope)
            || !keeps_envelope(&new.panning_envelope, &old.panning_envelope)
    }) {
        losses.push("Parts of volume or panning envelopes".to_owned());
    }
    Ok(losses)
}

/// Whether nothing of `cell` is missing in `saved`. Effects may change places,
/// and the volume column rounds a panning.
fn keeps_cell(saved: &PatternCell, cell: &PatternCell) -> bool {
    let rounded = |effect: &EffectCommand| match effect.effect {
        EFFECT_PANNING => (effect.effect, effect.operand >> 4),
        _ => (effect.effect, effect.operand),
    };
    let kept = |effect: &EffectCommand| {
        *effect == EffectCommand::default()
            || (saved.effects.iter()).any(|other| rounded(other) == rounded(effect))
    };
    saved.note == cell.note && saved.instrument == cell.instrument && cell.effects.iter().all(kept)
}

fn count_changed_cells(module: &Module, saved: &Module) -> usize {
    let channels = module.header.channel_count;
    (module.patterns.iter().zip(&saved.patterns))
        .flat_map(|(old, new)| {
            (0..old.rows())
                .flat_map(move |row| (0..channels).map(move |channel| (channel, row)))
                .filter(|(channel, row)| {
                    match (old.cell(*channel, *row), new.cell(*channel, *row)) {
                        (Ok(old), Ok(new)) => !keeps_cell(new, old),
                        (old, _) => old.is_ok(),
                    }
                })
        })
        .count()
}

fn keeps_envelope(saved: &Envelope, envelope: &Envelope) -> bool {
    let count = usize::from(envelope.point_count);
    let used = |envelope: &Envelope| {
        let points: Vec<_> = envelope.points.iter().take(count).copied().collect();
        let marks = (
            envelope.sustain_point,
            envelope.loop_start_point,
            envelope.loop_end_point,
        );
        (points, envelope.point_count, envelope.flags, marks)
    };
    count == 0 || used(saved) == used(envelope)
}

fn filters(instrument: &Instrument) -> bool {
    instrument.filter.is_some_and(|filter| {
        filter.has_envelope
            || filter.cutoff.is_some_and(|cutoff| cutoff < OPEN_CUTOFF)
            || filter.resonance.is_some_and(|resonance| resonance > 0)
    })
}
