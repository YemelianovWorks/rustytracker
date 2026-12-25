import Tracker.Edit.Structure

namespace Tracker.Edit
open Tracker.Model

theorem order_duplicate_success (m : Module) (index target : Nat)
    (hl : m.orders.length < 255) (h : m.orders[index]? = some target) :
    duplicateOrder m index = .ok ({ m with orders := m.orders.insertIdx (index + 1) target }, 0) := by
  simp [duplicateOrder, Nat.not_le.mpr hl, h]; rfl

theorem order_duplicate_full (m : Module) (index : Nat) (h : 255 ≤ m.orders.length) :
    duplicateOrder m index = .error "order_count" := by simp [duplicateOrder, h]; rfl

theorem order_duplicate_preserves_before (orders : List Nat) (index other target : Nat) (h : other < index + 1) :
    (orders.insertIdx (index + 1) target)[other]? = orders[other]? := List.getElem?_insertIdx_of_lt h

theorem order_duplicate_preserves_after (orders : List Nat) (index other target : Nat) (h : index < other) :
    (orders.insertIdx (index + 1) target)[other + 1]? = orders[other]? := by
  rw [List.getElem?_insertIdx_of_gt (by omega)]; simp

theorem order_delete_single (m : Module) (h : m.orders.length = 1) :
    deleteOrder m 0 = .ok ({ m with orders := [0] }, 0) := by simp [deleteOrder, h]; rfl

theorem order_delete_success (m : Module) (index : Nat) (h : index < m.orders.length)
    (hn : m.orders.length ≠ 1) :
    deleteOrder m index = .ok ({ m with orders := m.orders.eraseIdx index }, 0) := by
  simp [deleteOrder, Nat.not_le.mpr h, hn]; rfl

theorem order_delete_nonempty (orders : List Nat) (index : Nat) (h : 0 < orders.length)
    (hi : index < orders.length) :
    0 < (if orders.length = 1 then [0] else orders.eraseIdx index).length := by
  split <;> simp_all [List.length_eraseIdx] <;> omega

theorem order_set_success (m : Module) (index target : Nat) (h : index < m.orders.length) :
    setOrder m index target = .ok ({ m with orders := m.orders.set index target }, 0) := by
  simp [setOrder, Nat.not_le.mpr h]; rfl

theorem order_set_target (orders : List Nat) (index target : Nat) (h : index < orders.length) :
    (orders.set index target)[index]? = some target := List.getElem?_set_self h

theorem order_set_frame (orders : List Nat) (index other target : Nat) (h : index ≠ other) :
    (orders.set index target)[other]? = orders[other]? := List.getElem?_set_ne h

theorem order_move_success (m : Module) (source target item : Nat)
    (hs : source < m.orders.length) (ht : target < m.orders.length) (h : m.orders[source]? = some item) :
    moveOrder m source target = .ok ({ m with orders := (m.orders.eraseIdx source).insertIdx target item }, 0) := by
  simp [moveOrder, Nat.not_le.mpr hs, Nat.not_le.mpr ht, h]; rfl

theorem order_move_length (orders : List Nat) (source target item : Nat)
    (hs : source < orders.length) (ht : target < orders.length) :
    ((orders.eraseIdx source).insertIdx target item).length = orders.length := by
  simp only [List.length_insertIdx, List.length_eraseIdx, hs, ite_true]
  split <;> omega

theorem pattern_blank_shape (rows channels : Nat) :
    (blankPattern rows channels).rows = rows ∧ (blankPattern rows channels).allocated = channels ∧
    (blankPattern rows channels).effectSlots = 2 ∧
    (blankPattern rows channels).cells.length = rows * channels := by simp [blankPattern]

theorem pattern_create_success (m : Module) (rows : Nat) (hl : m.patterns.length < 256) (hr : rows ≠ 0)
    (hm : rows ≤ 256) :
    createPattern m rows = .ok ({ m with patterns := m.patterns ++ [blankPattern rows m.active] }, m.patterns.length) := by
  simp [createPattern, Nat.not_le.mpr hl, hr, Nat.not_lt.mpr hm]; rfl

theorem pattern_create_full (m : Module) (rows : Nat) (h : 256 ≤ m.patterns.length) :
    createPattern m rows = .error "pattern" := by simp [createPattern, h]; rfl

theorem pattern_create_zero (m : Module) (h : m.patterns.length < 256) :
    createPattern m 0 = .error "row" := by simp [createPattern, Nat.not_le.mpr h]; rfl

theorem pattern_delete_target_removed (index : Nat) : deletePatternTarget index index = 0 := by
  simp [deletePatternTarget]

theorem pattern_delete_target_survives (patterns : List Pattern) (index target : Nat) (h : target ≠ index) :
    (patterns.eraseIdx index)[deletePatternTarget index target]? = patterns[target]? := by
  by_cases ht : target > index
  · simp only [deletePatternTarget, h, ht, ite_false, ite_true]
    rw [List.getElem?_eraseIdx_of_ge (by omega)]; congr 1; omega
  · simp only [deletePatternTarget, h, ht, ite_false]
    exact List.getElem?_eraseIdx_of_lt (by omega)

theorem pattern_delete_target_bound (count index target : Nat) (hc : 1 < count)
    (hi : index < count) (ht : target < count) : deletePatternTarget index target < count - 1 := by
  unfold deletePatternTarget; split <;> (try split) <;> omega

theorem pattern_delete_success (m : Module) (index : Nat)
    (hl : 1 < m.patterns.length) (hi : index < m.patterns.length) :
    deletePattern m index = .ok ({ m with patterns := m.patterns.eraseIdx index, orders := m.orders.map (deletePatternTarget index) }, 0) := by
  simp [deletePattern, Nat.not_le.mpr hl, Nat.not_le.mpr hi]; rfl

theorem pattern_delete_minimum (m : Module) (index : Nat) (h : m.patterns.length ≤ 1) :
    deletePattern m index = .error "pattern" := by simp [deletePattern, h]; rfl

theorem pattern_delete_nonempty (patterns : List Pattern) (index : Nat)
    (hl : 1 < patterns.length) (hi : index < patterns.length) :
    0 < (patterns.eraseIdx index).length := by simp [List.length_eraseIdx, hi]; omega

end Tracker.Edit
