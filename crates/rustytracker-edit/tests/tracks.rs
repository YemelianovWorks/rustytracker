use rustytracker_core::{Module, Note, Pattern, PatternCell};
use rustytracker_edit::ModuleEditor;
#[test]
fn insertion_reuses_editor_capacity_and_returns_actual_index() {
    for index in [0, 4, 8] {
        let module = Module::empty();
        let mut editor = ModuleEditor::new(module.clone());
        assert_eq!(editor.insert_track(index).unwrap(), usize::from(index));
        assert_eq!(editor.module().header.channel_count, 9);
        assert_eq!(editor.module().patterns[0].channels(), 32);
        assert!(editor.undo());
        assert_eq!(editor.module(), &module);
        assert!(editor.redo());
        editor.delete_track(index).unwrap();
        assert_eq!(editor.module(), &module);
    }
}
#[test]
fn mixed_allocations_shift_cells_and_structural_failure_is_atomic() {
    let mut module = Module::empty_with_channels(1).unwrap();
    module.patterns = vec![Pattern::new(4, 1, 2), Pattern::new(4, 32, 2)];
    for pattern in &mut module.patterns {
        pattern
            .set_cell(
                0,
                0,
                PatternCell {
                    note: Note::Key(49),
                    ..Default::default()
                },
            )
            .unwrap();
    }
    let original = module.clone();
    let mut editor = ModuleEditor::new(module);
    assert_eq!(editor.insert_track(0).unwrap(), 0);
    assert_eq!(
        editor
            .module()
            .patterns
            .iter()
            .map(|p| p.channels())
            .collect::<Vec<_>>(),
        vec![2, 32]
    );
    for pattern in &editor.module().patterns {
        assert_eq!(pattern.cell(0, 0).unwrap().note, Note::Empty);
        assert_eq!(pattern.cell(1, 0).unwrap().note, Note::Key(49));
    }
    assert!(editor.undo());
    assert_eq!(editor.module(), &original);
    assert!(editor.redo());
    editor.delete_track(0).unwrap();
    assert_eq!(editor.module(), &original);
    let mut invalid = original.clone();
    invalid.patterns[1] = Pattern::new(4, 1, 2);
    invalid.header.channel_count = 2;
    let mut editor = ModuleEditor::new(invalid.clone());
    assert!(editor.insert_track(0).is_err());
    assert_eq!(editor.module(), &invalid);
    assert!(!editor.can_undo());
    assert!(editor.delete_track(0).is_err());
    assert_eq!(editor.module(), &invalid);
    assert!(!editor.can_undo());
}
#[test]
fn maximum_active_count_and_occupied_spare_are_atomic() {
    let module = Module::empty_with_channels(32).unwrap();
    let mut editor = ModuleEditor::new(module.clone());
    assert!(editor.insert_track(0).is_err());
    assert_eq!(editor.module(), &module);
    assert!(!editor.can_undo());
    let mut module = Module::empty();
    module.patterns[0]
        .set_cell(
            8,
            0,
            PatternCell {
                note: Note::Key(49),
                ..Default::default()
            },
        )
        .unwrap();
    let mut editor = ModuleEditor::new(module.clone());
    assert!(editor.insert_track(0).is_err());
    assert_eq!(editor.module(), &module);
    assert!(!editor.can_undo());
}
