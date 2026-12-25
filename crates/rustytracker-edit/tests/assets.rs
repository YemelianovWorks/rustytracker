use rustytracker_core::{Module, Note, PatternCell, Sample, SampleData, SampleLoopKind};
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

#[test]
fn an_editor_without_history_makes_the_same_edits() {
    type Edit = fn(&mut ModuleEditor) -> bool;
    let pcm = |frames: usize| Sample {
        data: SampleData::pcm16((0..frames as i16).collect::<Vec<_>>()),
        ..Sample::default()
    };
    let mut source = Module::empty_with_channels(4).unwrap();
    source.samples = vec![pcm(16), pcm(8)];
    let mut replacement = source.clone();
    replacement.header.bpm = 99;
    // Each edit reports whether it succeeded; the failing ones must match too.
    let edits: [Edit; 21] = [
        |e| e.insert_track(1).is_ok(),
        |e| e.insert_track(99).is_ok(),
        |e| e.delete_track(0).is_ok(),
        |e| e.create_pattern(Some(16)).is_ok(),
        |e| e.create_pattern(Some(0)).is_ok(),
        |e| e.create_pattern(Some(257)).is_ok(),
        |e| e.set_note(1, 0, 3, Note::Key(49)).is_ok(),
        |e| e.create_instrument(Some(0), None, Some(1)).is_ok(),
        |e| e.set_instrument(1, 0, 3, 2).is_ok(),
        |e| e.rename_instrument(0, "Lead".into()).is_ok(),
        |e| e.attach_sample(0, 1, 1).is_ok(),
        |e| e.attach_sample(0, 1, 99).is_ok(),
        |e| e.create_sample(Some(0), Sample::default()).is_ok(),
        |e| e.rename_sample(1, "Kick".into()).is_ok(),
        |e| e.set_sample_loop(1, SampleLoopKind::Forward, 2, 4).is_ok(),
        |e| e.crop_sample(1, 1, 12).is_ok(),
        |e| e.reverse_sample(1).is_ok(),
        |e| e.delete_sample(0).is_ok(),
        |e| e.delete_instrument(0).is_ok(),
        |e| e.insert_row(1, 0).is_ok(),
        |e| e.delete_pattern(0).is_ok(),
    ];
    let mut recorded = ModuleEditor::new(source.clone());
    let mut plain = ModuleEditor::without_history(source);
    for (step, edit) in edits.iter().enumerate() {
        assert_eq!(edit(&mut recorded), edit(&mut plain), "edit {step}");
        assert_eq!(recorded.module(), plain.module(), "edit {step}");
        assert!(!plain.can_undo(), "edit {step}");
    }
    plain.replace_module_with_undo(replacement.clone());
    assert_eq!(plain.module(), &replacement);
    assert!(!plain.undo());
    assert!(recorded.can_undo());
}
