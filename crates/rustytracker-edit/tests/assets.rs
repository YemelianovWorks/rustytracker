use rustytracker_core::{Module, Note, PatternCell};
use rustytracker_edit::ModuleEditor;

#[test]
fn instrument_edits_preserve_identity_and_one_undo_in_hidden_channels() {
    let mut module = Module::empty();
    for (channel, instrument) in [(0, 0), (1, 1), (31, 2)] {
        module.patterns[0]
            .set_cell(
                channel,
                0,
                PatternCell {
                    note: Note::Key(49),
                    instrument,
                    ..Default::default()
                },
            )
            .unwrap();
    }
    let original = module.clone();
    let mut editor = ModuleEditor::new(module);
    editor
        .create_instrument(Some(0), Some("Inserted".into()), None)
        .unwrap();
    assert_eq!(
        editor.module().patterns[0].cell(0, 0).unwrap().instrument,
        0
    );
    assert_eq!(
        editor.module().patterns[0].cell(1, 0).unwrap().instrument,
        2
    );
    assert_eq!(
        editor.module().patterns[0].cell(31, 0).unwrap().instrument,
        3
    );
    let inserted = editor.module().clone();
    assert!(editor.undo());
    assert_eq!(editor.module(), &original);
    assert!(!editor.undo());
    assert!(editor.redo());
    assert_eq!(editor.module(), &inserted);
    editor.delete_instrument(1).unwrap();
    assert_eq!(
        editor.module().patterns[0].cell(1, 0).unwrap().instrument,
        0
    );
    assert_eq!(
        editor.module().patterns[0].cell(1, 0).unwrap().note,
        Note::Key(49)
    );
    assert_eq!(
        editor.module().patterns[0].cell(31, 0).unwrap().instrument,
        2
    );
    assert!(editor.undo());
    assert_eq!(editor.module(), &inserted);
    assert!(editor.redo());
}

#[test]
fn unrepresentable_instrument_reference_is_atomic() {
    let mut module = Module::empty();
    module.patterns[0]
        .set_cell(
            31,
            0,
            PatternCell {
                instrument: 255,
                ..Default::default()
            },
        )
        .unwrap();
    let original = module.clone();
    let mut editor = ModuleEditor::new(module);
    assert!(editor.create_instrument(Some(0), None, None).is_err());
    assert_eq!(editor.module(), &original);
    assert!(!editor.can_undo());
}

#[test]
fn new_instrument_has_one_default_slot_and_protocol_v1_default() {
    let mut editor = ModuleEditor::new(Module::empty());
    let index = editor.create_instrument(None, None, None).unwrap();
    let instrument = &editor.module().instruments[index];
    assert_eq!(
        instrument
            .sample_slots
            .iter()
            .filter(|s| s.is_some())
            .count(),
        1
    );
    assert_eq!(instrument.sample_slots[0], Some(0));
    assert!(instrument.note_sample_map.iter().all(|s| *s == Some(0)));
}

#[test]
fn attachment_validates_indexes_and_is_undoable() {
    let module = Module::empty();
    let mut editor = ModuleEditor::new(module.clone());
    assert!(editor.attach_sample(128, 0, 0).is_err());
    assert!(editor.attach_sample(0, 16, 0).is_err());
    assert!(editor.attach_sample(0, 0, 2048).is_err());
    assert_eq!(editor.module(), &module);
    assert!(!editor.can_undo());
    editor.attach_sample(0, 0, 16).unwrap();
    assert_eq!(editor.module().instruments[0].sample_slots[0], Some(16));
    assert!(editor.module().instruments[0]
        .note_sample_map
        .iter()
        .all(|s| *s == Some(16)));
    assert!(editor.undo());
    assert_eq!(editor.module(), &module);
    assert!(editor.redo());
    assert_eq!(editor.module().instruments[0].sample_slots[0], Some(16));
}
