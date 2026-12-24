import Tracker.Model.Core

open Tracker.Model

namespace Tracker.Codec

/-- Classification of a semantic delta during module format conversion. -/
inductive ChangeKind where
  | omission
  | conversion
  | normalization
deriving DecidableEq, Repr

/-- Individual structured record explaining an observed field alteration. -/
structure ChangeRecord where
  kind : ChangeKind
  field : String
  beforeVal : String
  afterVal : String
deriving DecidableEq, Repr

/-- The declared observable field inventory for tracker module conversion diagnostics. -/
structure ObservableModule where
  title : List Char
  active : Nat
  linear : Bool
  bpm : Nat
  speed : Nat
  orders : List Nat
  patterns : List Nat
  instruments : List Nat
  samples : List Nat
  poolLayout : Nat
deriving DecidableEq, Repr

/-- Generates the structured conversion diagnostic report covering all observable differences. -/
def describeChanges (before after : ObservableModule) : List ChangeRecord :=
  let rTitle := if before.title = after.title then []
    else [{
      kind := if after.title = [] then .omission else .conversion
      field := "title"
      beforeVal := "title_before"
      afterVal := "title_after"
    }]
  let rActive := if before.active = after.active then []
    else [{ kind := .conversion, field := "active", beforeVal := "active_before", afterVal := "active_after" }]
  let rLinear := if before.linear = after.linear then []
    else [{ kind := .conversion, field := "linear", beforeVal := "linear_before", afterVal := "linear_after" }]
  let rBpm := if before.bpm = after.bpm then []
    else [{ kind := .conversion, field := "bpm", beforeVal := "bpm_before", afterVal := "bpm_after" }]
  let rSpeed := if before.speed = after.speed then []
    else [{ kind := .conversion, field := "speed", beforeVal := "speed_before", afterVal := "speed_after" }]
  let rOrders := if before.orders = after.orders then []
    else [{ kind := .conversion, field := "orders", beforeVal := "orders_before", afterVal := "orders_after" }]
  let rPatterns := if before.patterns = after.patterns then []
    else [{ kind := .conversion, field := "patterns", beforeVal := "patterns_before", afterVal := "patterns_after" }]
  let rInstruments := if before.instruments = after.instruments then []
    else [{ kind := .conversion, field := "instruments", beforeVal := "instruments_before", afterVal := "instruments_after" }]
  let rSamples := if before.samples = after.samples then []
    else [{ kind := .conversion, field := "samples", beforeVal := "samples_before", afterVal := "samples_after" }]
  let rPool := if before.poolLayout = after.poolLayout then []
    else [{ kind := .normalization, field := "pool_layout", beforeVal := "pool_before", afterVal := "pool_after" }]
  rTitle ++ rActive ++ rLinear ++ rBpm ++ rSpeed ++ rOrders ++ rPatterns ++ rInstruments ++ rSamples ++ rPool

/-!
### Mathematical Theorems for Conversion Diagnostic Reports (CODEC-09)
-/

/-- Identical observable module states produce an empty conversion diagnostic report. -/
theorem identical_modules_empty_report (m : ObservableModule) :
    describeChanges m m = [] := by
  unfold describeChanges
  simp

/-- An empty conversion diagnostic report implies identity of all observable fields. -/
theorem report_empty_implies_identical (before after : ObservableModule)
    (h : describeChanges before after = []) : before = after := by
  unfold describeChanges at h
  have ht : before.title = after.title := by
    by_cases hc : before.title = after.title
    · exact hc
    · simp only [hc, ↓reduceIte] at h
      cases (if after.title = [] then ChangeKind.omission else ChangeKind.conversion) <;> contradiction
  have ha : before.active = after.active := by
    by_cases hc : before.active = after.active
    · exact hc
    · simp only [ht, hc, ↓reduceIte] at h; contradiction
  have hl : before.linear = after.linear := by
    by_cases hc : before.linear = after.linear
    · exact hc
    · simp only [ht, ha, hc, ↓reduceIte] at h; contradiction
  have hb : before.bpm = after.bpm := by
    by_cases hc : before.bpm = after.bpm
    · exact hc
    · simp only [ht, ha, hl, hc, ↓reduceIte] at h; contradiction
  have hs : before.speed = after.speed := by
    by_cases hc : before.speed = after.speed
    · exact hc
    · simp only [ht, ha, hl, hb, hc, ↓reduceIte] at h; contradiction
  have ho : before.orders = after.orders := by
    by_cases hc : before.orders = after.orders
    · exact hc
    · simp only [ht, ha, hl, hb, hs, hc, ↓reduceIte] at h; contradiction
  have hp : before.patterns = after.patterns := by
    by_cases hc : before.patterns = after.patterns
    · exact hc
    · simp only [ht, ha, hl, hb, hs, ho, hc, ↓reduceIte] at h; contradiction
  have hi : before.instruments = after.instruments := by
    by_cases hc : before.instruments = after.instruments
    · exact hc
    · simp only [ht, ha, hl, hb, hs, ho, hp, hc, ↓reduceIte] at h; contradiction
  have hsa : before.samples = after.samples := by
    by_cases hc : before.samples = after.samples
    · exact hc
    · simp only [ht, ha, hl, hb, hs, ho, hp, hi, hc, ↓reduceIte] at h; contradiction
  have hpl : before.poolLayout = after.poolLayout := by
    by_cases hc : before.poolLayout = after.poolLayout
    · exact hc
    · simp only [ht, ha, hl, hb, hs, ho, hp, hi, hsa, hc, ↓reduceIte] at h; contradiction
  cases before; cases after
  congr

/-- The conversion report is empty if and only if both module states are identical. -/
theorem report_empty_iff_identical (before after : ObservableModule) :
    describeChanges before after = [] ↔ before = after :=
  ⟨report_empty_implies_identical before after, fun h => h ▸ identical_modules_empty_report before⟩

/-- If two observable states differ, the report contains at least one change record. -/
theorem report_nonempty_if_different (before after : ObservableModule)
    (h : before ≠ after) : describeChanges before after ≠ [] := by
  intro heq
  exact h (report_empty_implies_identical before after heq)

/-- Any difference in title is explained by a "title" record. -/
theorem report_explains_title_change (before after : ObservableModule)
    (h : before.title ≠ after.title) :
    ∃ r ∈ describeChanges before after, r.field = "title" := by
  unfold describeChanges
  have hne : ¬(before.title = after.title) := h
  refine ⟨{ kind := if after.title = [] then .omission else .conversion, field := "title",
            beforeVal := "title_before", afterVal := "title_after" }, ?_, rfl⟩
  simp [hne]

/-- Any difference in channel count is explained by an "active" record. -/
theorem report_explains_active_change (before after : ObservableModule)
    (h : before.active ≠ after.active) :
    ∃ r ∈ describeChanges before after, r.field = "active" := by
  unfold describeChanges
  have hne : ¬(before.active = after.active) := h
  refine ⟨{ kind := .conversion, field := "active", beforeVal := "active_before", afterVal := "active_after" }, ?_, rfl⟩
  simp [hne]

/-- Any difference in linear frequency table flag is explained by a "linear" record. -/
theorem report_explains_linear_change (before after : ObservableModule)
    (h : before.linear ≠ after.linear) :
    ∃ r ∈ describeChanges before after, r.field = "linear" := by
  unfold describeChanges
  have hne : ¬(before.linear = after.linear) := h
  refine ⟨{ kind := .conversion, field := "linear", beforeVal := "linear_before", afterVal := "linear_after" }, ?_, rfl⟩
  simp [hne]

/-- Any difference in BPM tempo is explained by a "bpm" record. -/
theorem report_explains_bpm_change (before after : ObservableModule)
    (h : before.bpm ≠ after.bpm) :
    ∃ r ∈ describeChanges before after, r.field = "bpm" := by
  unfold describeChanges
  have hne : ¬(before.bpm = after.bpm) := h
  refine ⟨{ kind := .conversion, field := "bpm", beforeVal := "bpm_before", afterVal := "bpm_after" }, ?_, rfl⟩
  simp [hne]

/-- Any difference in tick speed is explained by a "speed" record. -/
theorem report_explains_speed_change (before after : ObservableModule)
    (h : before.speed ≠ after.speed) :
    ∃ r ∈ describeChanges before after, r.field = "speed" := by
  unfold describeChanges
  have hne : ¬(before.speed = after.speed) := h
  refine ⟨{ kind := .conversion, field := "speed", beforeVal := "speed_before", afterVal := "speed_after" }, ?_, rfl⟩
  simp [hne]

/-- Any difference in order table is explained by an "orders" record. -/
theorem report_explains_orders_change (before after : ObservableModule)
    (h : before.orders ≠ after.orders) :
    ∃ r ∈ describeChanges before after, r.field = "orders" := by
  unfold describeChanges
  have hne : ¬(before.orders = after.orders) := h
  refine ⟨{ kind := .conversion, field := "orders", beforeVal := "orders_before", afterVal := "orders_after" }, ?_, rfl⟩
  simp [hne]

/-- Any difference in pattern dimensions is explained by a "patterns" record. -/
theorem report_explains_patterns_change (before after : ObservableModule)
    (h : before.patterns ≠ after.patterns) :
    ∃ r ∈ describeChanges before after, r.field = "patterns" := by
  unfold describeChanges
  have hne : ¬(before.patterns = after.patterns) := h
  refine ⟨{ kind := .conversion, field := "patterns", beforeVal := "patterns_before", afterVal := "patterns_after" }, ?_, rfl⟩
  simp [hne]

/-- Any difference in instruments is explained by an "instruments" record. -/
theorem report_explains_instruments_change (before after : ObservableModule)
    (h : before.instruments ≠ after.instruments) :
    ∃ r ∈ describeChanges before after, r.field = "instruments" := by
  unfold describeChanges
  have hne : ¬(before.instruments = after.instruments) := h
  refine ⟨{ kind := .conversion, field := "instruments", beforeVal := "instruments_before", afterVal := "instruments_after" }, ?_, rfl⟩
  simp [hne]

/-- Any difference in samples is explained by a "samples" record. -/
theorem report_explains_samples_change (before after : ObservableModule)
    (h : before.samples ≠ after.samples) :
    ∃ r ∈ describeChanges before after, r.field = "samples" := by
  unfold describeChanges
  have hne : ¬(before.samples = after.samples) := h
  refine ⟨{ kind := .conversion, field := "samples", beforeVal := "samples_before", afterVal := "samples_after" }, ?_, rfl⟩
  simp [hne]

/-- Pool layout differences are strictly classified under the normalization category. -/
theorem pool_layout_normalization_classified (before after : ObservableModule)
    (h : before.poolLayout ≠ after.poolLayout) :
    ∃ r ∈ describeChanges before after, r.field = "pool_layout" ∧ r.kind = .normalization := by
  unfold describeChanges
  have hne : ¬(before.poolLayout = after.poolLayout) := h
  refine ⟨{ kind := .normalization, field := "pool_layout", beforeVal := "pool_before", afterVal := "pool_after" }, ?_, ⟨rfl, rfl⟩⟩
  simp [hne]

/-- Unified master theorem: every observable difference is explained by the conversion report (CODEC-09). -/
theorem report_covers_changes (before after : ObservableModule) :
    (describeChanges before after = [] ↔ before = after) ∧
    (before.title ≠ after.title → ∃ r ∈ describeChanges before after, r.field = "title") ∧
    (before.active ≠ after.active → ∃ r ∈ describeChanges before after, r.field = "active") ∧
    (before.linear ≠ after.linear → ∃ r ∈ describeChanges before after, r.field = "linear") ∧
    (before.bpm ≠ after.bpm → ∃ r ∈ describeChanges before after, r.field = "bpm") ∧
    (before.speed ≠ after.speed → ∃ r ∈ describeChanges before after, r.field = "speed") ∧
    (before.orders ≠ after.orders → ∃ r ∈ describeChanges before after, r.field = "orders") ∧
    (before.patterns ≠ after.patterns → ∃ r ∈ describeChanges before after, r.field = "patterns") ∧
    (before.instruments ≠ after.instruments → ∃ r ∈ describeChanges before after, r.field = "instruments") ∧
    (before.samples ≠ after.samples → ∃ r ∈ describeChanges before after, r.field = "samples") ∧
    (before.poolLayout ≠ after.poolLayout →
      ∃ r ∈ describeChanges before after, r.field = "pool_layout" ∧ r.kind = .normalization) :=
  ⟨report_empty_iff_identical before after,
   report_explains_title_change before after,
   report_explains_active_change before after,
   report_explains_linear_change before after,
   report_explains_bpm_change before after,
   report_explains_speed_change before after,
   report_explains_orders_change before after,
   report_explains_patterns_change before after,
   report_explains_instruments_change before after,
   report_explains_samples_change before after,
   pool_layout_normalization_classified before after⟩

end Tracker.Codec
