import Tracker.Edit.Pool

namespace Tracker.Edit
open Tracker.Model

theorem sample_insert_preserves_resolution (pool : List Sample) (fresh : Sample)
    (index reference : Nat) :
    (pool.insertIdx index fresh)[insertSampleIndex index reference]? = pool[reference]? := by
  by_cases h : reference < index
  · simp only [insertSampleIndex, h, ite_true]
    exact List.getElem?_insertIdx_of_lt h
  · simp only [insertSampleIndex, h, ite_false]
    rw [List.getElem?_insertIdx_of_gt (by omega)]
    simp

theorem sample_insert_none (index : Nat) : insertSampleRef index none = none := rfl

theorem sample_delete_none (index : Nat) : deleteSampleRef index none = none := rfl

theorem sample_delete_clears_removed (index : Nat) : deleteSampleRef index (some index) = none := by
  simp [deleteSampleRef]

theorem sample_delete_preserves_resolution (pool : List Sample) (index reference : Nat)
    (h : reference ≠ index) :
    (deleteSampleRef index (some reference)).bind (fun n => (pool.eraseIdx index)[n]?) = pool[reference]? := by
  by_cases hr : reference > index
  · simp only [deleteSampleRef, Option.bind_some, h, ite_false, hr, ite_true]
    rw [List.getElem?_eraseIdx_of_ge (by omega)]
    congr 1
    omega
  · simp only [deleteSampleRef, Option.bind_some, h, ite_false, hr]
    exact List.getElem?_eraseIdx_of_lt (by omega)

theorem sample_insert_bound (index reference limit : Nat) (h : reference < limit)
    (hs : index ≤ reference → reference + 1 < limit) : insertSampleIndex index reference < limit := by
  unfold insertSampleIndex
  split <;> omega

theorem sample_slots_lookup (f : Option Nat → Option Nat) (i : Instrument) (slot : Nat) :
    (mapSampleReferences f i).slots[slot]? = i.slots[slot]?.map f := by
  simp [mapSampleReferences, List.getElem?_map]

theorem sample_notes_lookup (f : Option Nat → Option Nat) (i : Instrument) (note : Nat) :
    (mapSampleReferences f i).noteMap[note]? = i.noteMap[note]?.map f := by
  simp [mapSampleReferences, List.getElem?_map]

theorem sample_reference_shapes (f : Option Nat → Option Nat) (i : Instrument) :
    (mapSampleReferences f i).slots.length = i.slots.length ∧
    (mapSampleReferences f i).noteMap.length = i.noteMap.length := by simp [mapSampleReferences]

theorem sample_reference_metadata (f : Option Nat → Option Nat) (i : Instrument) :
    { mapSampleReferences f i with slots := i.slots, noteMap := i.noteMap } = i := rfl

theorem sample_normalization_pcm (sample : Sample) :
    (normalizeNewSample sample).pcm = sample.pcm ∧
    { normalizeNewSample sample with length := sample.length } = sample := by exact ⟨rfl, rfl⟩

theorem sample_normalization_length (sample : Sample) (h : sample.length = 0) :
    (normalizeNewSample sample).length = sample.pcm.length := by simp [normalizeNewSample, h]

theorem sample_explicit_length (sample : Sample) (h : sample.length ≠ 0) :
    normalizeNewSample sample = sample := by simp [normalizeNewSample, h]

theorem sample_create_success (m : Module) (index : Nat) (sample : Sample) (h : index ≤ m.samples.length) :
    createSample m index sample = .ok ({ m with
      samples := m.samples.insertIdx index (normalizeNewSample sample)
      instruments := m.instruments.map (mapSampleReferences (insertSampleRef index)) }, index) := by
  simp [createSample, Nat.not_lt.mpr h]
  rfl

theorem sample_create_invalid (m : Module) (index : Nat) (sample : Sample) (h : m.samples.length < index) :
    createSample m index sample = .error "sample" := by
  simp [createSample, h]
  rfl

theorem sample_delete_success (m : Module) (index : Nat) (h : index < m.samples.length) :
    deleteSample m index = .ok ({ m with
      samples := m.samples.eraseIdx index
      instruments := m.instruments.map (mapSampleReferences (deleteSampleRef index)) }, index) := by
  simp [deleteSample, Nat.not_le.mpr h]
  rfl

theorem sample_delete_invalid (m : Module) (index : Nat) (h : m.samples.length ≤ index) :
    deleteSample m index = .error "sample" := by
  simp [deleteSample, h]
  rfl

theorem sample_insert_entry_resolution (pool : List Sample) (fresh : Sample) (index : Nat) (entry : Option Nat) :
    (insertSampleRef index entry).bind (fun n => (pool.insertIdx index fresh)[n]?) =
      entry.bind (fun n => pool[n]?) := by
  cases entry with
  | none => rfl
  | some reference =>
    simpa [insertSampleRef] using sample_insert_preserves_resolution pool fresh index reference

theorem sample_delete_entry_resolution (pool : List Sample) (index : Nat) (entry : Option Nat)
    (h : entry ≠ some index) :
    (deleteSampleRef index entry).bind (fun n => (pool.eraseIdx index)[n]?) =
      entry.bind (fun n => pool[n]?) := by
  cases entry with
  | none => rfl
  | some reference =>
    have hn : reference ≠ index := by intro he; subst reference; exact h rfl
    exact sample_delete_preserves_resolution pool index reference hn

theorem sample_note_slot_coherence (f : Option Nat → Option Nat) (i : Instrument) (note slot : Nat)
    (h : i.noteMap[note]? = i.slots[slot]?) :
    (mapSampleReferences f i).noteMap[note]? = (mapSampleReferences f i).slots[slot]? := by
  rw [sample_notes_lookup, sample_slots_lookup, h]

end Tracker.Edit
