import Tracker.Model.Core

namespace Tracker.Playback

open Tracker.Model

/-- Playback Validity witness (PV) linking orders and patterns. -/
structure PV (m : Module) : Prop where
  orders_nonempty : 0 < m.orders.length
  orders_bound : ∀ idx ∈ m.orders, idx < m.patterns.length
  patterns_nonempty : ∀ p ∈ m.patterns, 0 < p.rows
  channels_bound : ∀ p ∈ m.patterns, m.active ≤ p.allocated

/-- Cursor visible position. -/
structure Position where
  orderIndex : Nat
  row : Nat
deriving DecidableEq, Repr

/-- In-bounds position predicate relative to a module. -/
def ValidPosition (m : Module) (pos : Position) : Prop :=
  pos.orderIndex < m.orders.length ∧
  ∃ patIdx, m.orders[pos.orderIndex]? = some patIdx ∧
    ∃ p : Pattern, m.patterns[patIdx]? = some p ∧
      pos.row < p.rows

/-- Result of row advancement. -/
inductive RowStepResult where
  | sameOrder (pos : Position)
  | nextOrder (pos : Position)
  | songEnd
  | errorOutOfRange
deriving DecidableEq, Repr

/-- Playback cursor state. -/
structure Cursor where
  orderIndex : Nat
  row : Nat
  jumpTarget : Option Position
deriving DecidableEq, Repr

/-- Initial playback cursor at song start. -/
def initialCursor : Cursor :=
  { orderIndex := 0, row := 0, jumpTarget := none }

/-- Advances the cursor by one row or executes a pending jump target. -/
def advanceRow (m : Module) (cur : Cursor) : Cursor × RowStepResult :=
  match cur.jumpTarget with
  | some target =>
    if target.orderIndex < m.orders.length then
      match m.orders[target.orderIndex]? with
      | some patIdx =>
        match m.patterns[patIdx]? with
        | some p =>
          let targetRow := if target.row < p.rows then target.row else 0
          let newCur := { orderIndex := target.orderIndex, row := targetRow, jumpTarget := none }
          let res := if target.orderIndex = cur.orderIndex
                     then RowStepResult.sameOrder ⟨target.orderIndex, targetRow⟩
                     else RowStepResult.nextOrder ⟨target.orderIndex, targetRow⟩
          (newCur, res)
        | none => ({ cur with jumpTarget := none }, RowStepResult.errorOutOfRange)
      | none => ({ cur with jumpTarget := none }, RowStepResult.errorOutOfRange)
    else
      ({ cur with jumpTarget := none }, RowStepResult.errorOutOfRange)
  | none =>
    match m.orders[cur.orderIndex]? with
    | some patIdx =>
      match m.patterns[patIdx]? with
      | some p =>
        if cur.row + 1 < p.rows then
          let nextRow := cur.row + 1
          let newCur := { cur with row := nextRow }
          (newCur, RowStepResult.sameOrder ⟨cur.orderIndex, nextRow⟩)
        else
          let nextOrder := cur.orderIndex + 1
          if nextOrder < m.orders.length then
            let newCur := { orderIndex := nextOrder, row := 0, jumpTarget := none }
            (newCur, RowStepResult.nextOrder ⟨nextOrder, 0⟩)
          else
            (cur, RowStepResult.songEnd)
      | none => (cur, RowStepResult.errorOutOfRange)
    | none => (cur, RowStepResult.errorOutOfRange)

/-- Result of tick advancement. -/
inductive TickStepResult where
  | sameRow (tick : Nat)
  | nextRow (pos : Position)
  | nextOrder (pos : Position)
  | songEnd
  | errorOutOfRange
deriving DecidableEq, Repr

/-- Clock state tracking cursor, tick count, and tick speed. -/
structure PlaybackClock where
  cursor : Cursor
  tick : Nat
  speed : Nat
deriving DecidableEq, Repr

/-- Advances the clock by one tick. -/
def advanceTick (m : Module) (clk : PlaybackClock) : PlaybackClock × TickStepResult :=
  let nextTick := clk.tick + 1
  if nextTick < clk.speed then
    ({ clk with tick := nextTick }, TickStepResult.sameRow nextTick)
  else
    let (newCur, rowRes) := advanceRow m clk.cursor
    match rowRes with
    | RowStepResult.sameOrder pos =>
      ({ clk with cursor := newCur, tick := 0 }, TickStepResult.nextRow pos)
    | RowStepResult.nextOrder pos =>
      ({ clk with cursor := newCur, tick := 0 }, TickStepResult.nextOrder pos)
    | RowStepResult.songEnd =>
      (clk, TickStepResult.songEnd)
    | RowStepResult.errorOutOfRange =>
      ({ clk with cursor := newCur }, TickStepResult.errorOutOfRange)

/-! ### Theorems for PLAY-01 -/

theorem pv_orders_get (m : Module) (hpv : PV m) (idx : Nat) (h : idx < m.orders.length) :
    ∃ patIdx, m.orders[idx]? = some patIdx ∧ ∃ p : Pattern, m.patterns[patIdx]? = some p ∧ 0 < p.rows := by
  have hpat : m.orders[idx]? = some m.orders[idx] := List.getElem?_eq_getElem h
  have h_mem : m.orders[idx] ∈ m.orders := List.getElem_mem h
  have h_bound := hpv.orders_bound m.orders[idx] h_mem
  have hp : m.patterns[m.orders[idx]]? = some m.patterns[m.orders[idx]] := List.getElem?_eq_getElem h_bound
  have hp_mem : m.patterns[m.orders[idx]] ∈ m.patterns := List.getElem_mem h_bound
  have hp_rows := hpv.patterns_nonempty m.patterns[m.orders[idx]] hp_mem
  exact ⟨m.orders[idx], hpat, m.patterns[m.orders[idx]], hp, hp_rows⟩

theorem initial_cursor_valid (m : Module) (hpv : PV m) :
    ValidPosition m ⟨initialCursor.orderIndex, initialCursor.row⟩ := by
  dsimp [initialCursor, ValidPosition]
  have h_len := hpv.orders_nonempty
  have ⟨patIdx, hpat, p, hp, hp_rows⟩ := pv_orders_get m hpv 0 h_len
  exact ⟨h_len, patIdx, hpat, p, hp, hp_rows⟩

theorem jump_target_always_cleared (m : Module) (cur : Cursor) :
    (advanceRow m cur).1.jumpTarget = none := by
  dsimp [advanceRow]
  cases h_jt : cur.jumpTarget with
  | some target =>
    dsimp
    split
    · split
      · split
        · rfl
        · rfl
      · rfl
    · rfl
  | none =>
    dsimp
    split
    · split
      · split
        · rfl
        · split
          · rfl
          · exact h_jt
      · exact h_jt
    · exact h_jt

theorem no_jump_row_step (m : Module) (cur : Cursor) (h_no_jump : cur.jumpTarget = none)
    (patIdx : Nat) (hpat : m.orders[cur.orderIndex]? = some patIdx)
    (p : Pattern) (hp : m.patterns[patIdx]? = some p)
    (h_row : cur.row + 1 < p.rows) :
    advanceRow m cur = ({ cur with row := cur.row + 1 }, RowStepResult.sameOrder ⟨cur.orderIndex, cur.row + 1⟩) := by
  dsimp [advanceRow]
  rw [h_no_jump]
  dsimp
  rw [hpat]
  dsimp
  rw [hp]
  dsimp
  split
  · rfl
  · contradiction

theorem no_jump_next_order (m : Module) (cur : Cursor) (h_no_jump : cur.jumpTarget = none)
    (patIdx : Nat) (hpat : m.orders[cur.orderIndex]? = some patIdx)
    (p : Pattern) (hp : m.patterns[patIdx]? = some p)
    (h_row : ¬(cur.row + 1 < p.rows))
    (h_next : cur.orderIndex + 1 < m.orders.length) :
    advanceRow m cur = ({ orderIndex := cur.orderIndex + 1, row := 0, jumpTarget := none },
                        RowStepResult.nextOrder ⟨cur.orderIndex + 1, 0⟩) := by
  dsimp [advanceRow]
  rw [h_no_jump]
  dsimp
  rw [hpat]
  dsimp
  rw [hp]
  dsimp
  split
  · contradiction
  · rfl

theorem no_jump_song_end (m : Module) (cur : Cursor) (h_no_jump : cur.jumpTarget = none)
    (patIdx : Nat) (hpat : m.orders[cur.orderIndex]? = some patIdx)
    (p : Pattern) (hp : m.patterns[patIdx]? = some p)
    (h_row : ¬(cur.row + 1 < p.rows))
    (h_end : ¬(cur.orderIndex + 1 < m.orders.length)) :
    advanceRow m cur = (cur, RowStepResult.songEnd) := by
  dsimp [advanceRow]
  rw [h_no_jump]
  dsimp
  rw [hpat]
  dsimp
  rw [hp]
  dsimp
  split
  · contradiction
  · rfl

theorem jump_target_inbounds (m : Module) (cur : Cursor) (target : Position)
    (h_jump : cur.jumpTarget = some target)
    (h_ord : target.orderIndex < m.orders.length)
    (patIdx : Nat) (hpat : m.orders[target.orderIndex]? = some patIdx)
    (p : Pattern) (hp : m.patterns[patIdx]? = some p)
    (h_row : target.row < p.rows) :
    (advanceRow m cur).2 =
      (if target.orderIndex = cur.orderIndex
       then RowStepResult.sameOrder ⟨target.orderIndex, target.row⟩
       else RowStepResult.nextOrder ⟨target.orderIndex, target.row⟩) ∧
    (advanceRow m cur).1 = { orderIndex := target.orderIndex, row := target.row, jumpTarget := none } := by
  dsimp [advanceRow]
  rw [h_jump]
  dsimp
  split
  · rw [hpat]
    dsimp
    rw [hp]
    dsimp
    have h_rw : (if target.row < p.rows then target.row else 0) = target.row := by simp [h_row]
    rw [h_rw]
    exact ⟨rfl, rfl⟩
  · contradiction

theorem jump_target_row_clamp (m : Module) (cur : Cursor) (target : Position)
    (h_jump : cur.jumpTarget = some target)
    (h_ord : target.orderIndex < m.orders.length)
    (patIdx : Nat) (hpat : m.orders[target.orderIndex]? = some patIdx)
    (p : Pattern) (hp : m.patterns[patIdx]? = some p)
    (h_row : ¬(target.row < p.rows)) :
    (advanceRow m cur).2 =
      (if target.orderIndex = cur.orderIndex
       then RowStepResult.sameOrder ⟨target.orderIndex, 0⟩
       else RowStepResult.nextOrder ⟨target.orderIndex, 0⟩) ∧
    (advanceRow m cur).1 = { orderIndex := target.orderIndex, row := 0, jumpTarget := none } := by
  dsimp [advanceRow]
  rw [h_jump]
  dsimp
  split
  · rw [hpat]
    dsimp
    rw [hp]
    dsimp
    have h_rw : (if target.row < p.rows then target.row else 0) = 0 := by simp [h_row]
    rw [h_rw]
    exact ⟨rfl, rfl⟩
  · contradiction

theorem jump_target_out_of_range (m : Module) (cur : Cursor) (target : Position)
    (h_jump : cur.jumpTarget = some target)
    (h_ord : ¬(target.orderIndex < m.orders.length)) :
    advanceRow m cur = ({ cur with jumpTarget := none }, RowStepResult.errorOutOfRange) := by
  dsimp [advanceRow]
  rw [h_jump]
  dsimp
  split
  · contradiction
  · rfl

theorem advanceRow_error_jumpTarget (m : Module) (cur : Cursor)
    (hpos : ValidPosition m ⟨cur.orderIndex, cur.row⟩) (c' : Cursor)
    (h : advanceRow m cur = (c', RowStepResult.errorOutOfRange)) :
    cur.jumpTarget.isSome := by
  dsimp [advanceRow] at h
  cases h_jt : cur.jumpTarget with
  | some target =>
    simp
  | none =>
    rw [h_jt] at h
    dsimp at h
    have ⟨h_ord, patIdx, hpat, p, hp, _⟩ := hpos
    rw [hpat] at h
    dsimp at h
    rw [hp] at h
    dsimp at h
    split at h
    · injection h with _ h2; contradiction
    · split at h
      · injection h with _ h2; contradiction
      · injection h with _ h2; contradiction

theorem advanceRow_sameOrder (m : Module) (hpv : PV m) (cur : Cursor)
    (hpos : ValidPosition m ⟨cur.orderIndex, cur.row⟩) (c' : Cursor) (pos : Position)
    (h : advanceRow m cur = (c', RowStepResult.sameOrder pos)) :
    ValidPosition m pos ∧ c'.orderIndex = pos.orderIndex ∧ c'.row = pos.row := by
  dsimp [advanceRow] at h
  cases h_jt : cur.jumpTarget with
  | some target =>
    rw [h_jt] at h
    dsimp at h
    split at h
    · rename_i h_ord
      split at h
      · rename_i patIdx hpat
        split at h
        · rename_i p hp
          split at h
          · rename_i h_row_lt
            split at h
            · rename_i h_same_ord
              injection h with h1 h2
              injection h2 with h_pos
              subst h1 h_pos
              dsimp
              refine ⟨⟨h_ord, patIdx, hpat, p, hp, h_row_lt⟩, rfl, rfl⟩
            · rename_i h_diff_ord
              injection h with _ h2
              contradiction
          · rename_i h_row_ge
            split at h
            · rename_i h_same_ord
              injection h with h1 h2
              injection h2 with h_pos
              subst h1 h_pos
              dsimp
              have ⟨pat2, hpat2, p2, hp2, hp2_rows⟩ := pv_orders_get m hpv target.orderIndex h_ord
              rw [hpat] at hpat2
              injection hpat2 with hpat_eq
              subst hpat_eq
              rw [hp] at hp2
              injection hp2 with hp_eq
              subst hp_eq
              refine ⟨⟨h_ord, patIdx, hpat, p, hp, hp2_rows⟩, rfl, rfl⟩
            · rename_i h_diff_ord
              injection h with _ h2
              contradiction
        · injection h with _ h2; contradiction
      · injection h with _ h2; contradiction
    · injection h with _ h2; contradiction
  | none =>
    rw [h_jt] at h
    dsimp at h
    have ⟨h_ord, patIdx, hpat, p, hp, _⟩ := hpos
    rw [hpat] at h
    dsimp at h
    rw [hp] at h
    dsimp at h
    split at h
    · rename_i h_adv
      injection h with h1 h2
      injection h2 with h_pos
      subst h1 h_pos
      dsimp
      refine ⟨⟨h_ord, patIdx, hpat, p, hp, h_adv⟩, rfl, rfl⟩
    · split at h
      · injection h with _ h2; contradiction
      · injection h with _ h2; contradiction

theorem advanceRow_nextOrder (m : Module) (hpv : PV m) (cur : Cursor)
    (hpos : ValidPosition m ⟨cur.orderIndex, cur.row⟩) (c' : Cursor) (pos : Position)
    (h : advanceRow m cur = (c', RowStepResult.nextOrder pos)) :
    ValidPosition m pos ∧ c'.orderIndex = pos.orderIndex ∧ c'.row = pos.row := by
  dsimp [advanceRow] at h
  cases h_jt : cur.jumpTarget with
  | some target =>
    rw [h_jt] at h
    dsimp at h
    split at h
    · rename_i h_ord
      split at h
      · rename_i patIdx hpat
        split at h
        · rename_i p hp
          split at h
          · rename_i h_row_lt
            split at h
            · rename_i h_same_ord
              injection h with _ h2
              contradiction
            · rename_i h_diff_ord
              injection h with h1 h2
              injection h2 with h_pos
              subst h1 h_pos
              dsimp
              refine ⟨⟨h_ord, patIdx, hpat, p, hp, h_row_lt⟩, rfl, rfl⟩
          · rename_i h_row_ge
            split at h
            · rename_i h_same_ord
              injection h with _ h2
              contradiction
            · rename_i h_diff_ord
              injection h with h1 h2
              injection h2 with h_pos
              subst h1 h_pos
              dsimp
              have ⟨pat2, hpat2, p2, hp2, hp2_rows⟩ := pv_orders_get m hpv target.orderIndex h_ord
              rw [hpat] at hpat2
              injection hpat2 with hpat_eq
              subst hpat_eq
              rw [hp] at hp2
              injection hp2 with hp_eq
              subst hp_eq
              refine ⟨⟨h_ord, patIdx, hpat, p, hp, hp2_rows⟩, rfl, rfl⟩
        · injection h with _ h2; contradiction
      · injection h with _ h2; contradiction
    · injection h with _ h2; contradiction
  | none =>
    rw [h_jt] at h
    dsimp at h
    have ⟨h_ord, patIdx, hpat, p, hp, _⟩ := hpos
    rw [hpat] at h
    dsimp at h
    rw [hp] at h
    dsimp at h
    split at h
    · injection h with _ h2; contradiction
    · split at h
      · rename_i h_next
        injection h with h1 h2
        injection h2 with h_pos
        subst h1 h_pos
        dsimp
        have ⟨pat2, hpat2, p2, hp2, hp2_rows⟩ := pv_orders_get m hpv (cur.orderIndex + 1) h_next
        refine ⟨⟨h_next, pat2, hpat2, p2, hp2, hp2_rows⟩, rfl, rfl⟩
      · injection h with _ h2; contradiction

/-- PLAY-01 Core Theorem: From PV, advancing a row produces a valid position, ends the song, or was an invalid jump. -/
theorem Cursor.step_preserves_position_bounds (m : Module) (hpv : PV m) (cur : Cursor)
    (hpos : ValidPosition m ⟨cur.orderIndex, cur.row⟩) (c' : Cursor) (res : RowStepResult)
    (h_step : advanceRow m cur = (c', res)) :
    match res with
    | RowStepResult.sameOrder pos =>
        ValidPosition m pos ∧ c'.orderIndex = pos.orderIndex ∧ c'.row = pos.row
    | RowStepResult.nextOrder pos =>
        ValidPosition m pos ∧ c'.orderIndex = pos.orderIndex ∧ c'.row = pos.row
    | RowStepResult.songEnd => True
    | RowStepResult.errorOutOfRange => cur.jumpTarget.isSome := by
  cases res with
  | sameOrder pos => exact advanceRow_sameOrder m hpv cur hpos c' pos h_step
  | nextOrder pos => exact advanceRow_nextOrder m hpv cur hpos c' pos h_step
  | songEnd => trivial
  | errorOutOfRange => exact advanceRow_error_jumpTarget m cur hpos c' h_step

theorem tick_advance_sub_speed (m : Module) (clk : PlaybackClock) (h : clk.tick + 1 < clk.speed) :
    advanceTick m clk = ({ clk with tick := clk.tick + 1 }, TickStepResult.sameRow (clk.tick + 1)) := by
  dsimp [advanceTick]
  split
  · rfl
  · contradiction

theorem tick_advance_resets_tick (m : Module) (clk : PlaybackClock) (clk' : PlaybackClock)
    (res : TickStepResult) (h_step : advanceTick m clk = (clk', res))
    (h_reset : match res with | .nextRow _ | .nextOrder _ => True | _ => False) :
    clk'.tick = 0 := by
  dsimp [advanceTick] at h_step
  split at h_step
  · rename_i h_lt
    injection h_step with h1 h2
    subst h2
    contradiction
  · rename_i h_not_lt
    split at h_step
    · rename_i pos h_so
      injection h_step with h1 h2
      subst h1
      rfl
    · rename_i pos h_no
      injection h_step with h1 h2
      subst h1
      rfl
    · rename_i h_se
      injection h_step with h1 h2
      subst h2
      contradiction
    · rename_i h_err
      injection h_step with h1 h2
      subst h2
      contradiction

end Tracker.Playback
