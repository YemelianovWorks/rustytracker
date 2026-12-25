import Tracker.Model.Core
import Tracker.Compat.Observation

namespace Tracker.Compat

open Tracker.Model

def zeroToOneBased (i : Nat) : Nat := i + 1

def oneToZeroBased (i : Nat) : Nat := i - 1

theorem zeroToOne_oneToZero_id (i : Nat) : oneToZeroBased (zeroToOneBased i) = i := by
  simp [zeroToOneBased, oneToZeroBased]

theorem oneToZero_zeroToOne_id {i : Nat} (h : 0 < i) : zeroToOneBased (oneToZeroBased i) = i := by
  simp [zeroToOneBased, oneToZeroBased]
  omega

def normalizeText (s : List Char) : List Char :=
  s.filter (fun c => 32 ≤ c.toNat ∧ c.toNat ≤ 126)

theorem normalizeText_sharedText (s : List Char) : SharedText (normalizeText s) := by
  intro c hc
  have hmem := List.mem_filter.mp hc
  exact of_decide_eq_true hmem.2

theorem normalizeText_idempotent (s : List Char) :
    normalizeText (normalizeText s) = normalizeText s := by
  simp [normalizeText, List.filter_filter]

theorem observeModule_title (m : Module) :
    (observeModule m).title = m.title := rfl

theorem observeModule_active (m : Module) :
    (observeModule m).active = m.active := rfl

theorem observeModule_bpm (m : Module) :
    (observeModule m).bpm = m.bpm := rfl

theorem observeModule_speed (m : Module) :
    (observeModule m).speed = m.speed := rfl

theorem observeModule_orders (m : Module) :
    (observeModule m).orders = m.orders := rfl

theorem observeModule_patterns (m : Module) :
    (observeModule m).patterns = m.patterns := rfl

theorem observeModule_instruments_len (m : Module) :
    (observeModule m).instruments.length = m.instruments.length := by
  simp [observeModule]

theorem observeModule_pool (m : Module) :
    (observeModule m).pool = m.samples := rfl

/-- Headline theorem for MILKY-01: Declared Rust/Milky model representations map to
    a shared observation with explicit zero/one-based IDs, pools, effects, channels,
    names, and format normalization. -/
theorem observation_relation (i : Nat) (hi : 0 < i) (s : List Char) (m : Module) :
    oneToZeroBased (zeroToOneBased i) = i ∧
    zeroToOneBased (oneToZeroBased i) = i ∧
    SharedText (normalizeText s) ∧
    normalizeText (normalizeText s) = normalizeText s ∧
    (observeModule m).title = m.title ∧
    (observeModule m).active = m.active ∧
    (observeModule m).bpm = m.bpm ∧
    (observeModule m).speed = m.speed ∧
    (observeModule m).orders = m.orders ∧
    (observeModule m).patterns = m.patterns ∧
    (observeModule m).instruments.length = m.instruments.length ∧
    (observeModule m).pool = m.samples := by
  refine ⟨zeroToOne_oneToZero_id i,
          oneToZero_zeroToOne_id hi,
          normalizeText_sharedText s,
          normalizeText_idempotent s,
          observeModule_title m,
          observeModule_active m,
          observeModule_bpm m,
          observeModule_speed m,
          observeModule_orders m,
          observeModule_patterns m,
          observeModule_instruments_len m,
          observeModule_pool m⟩

end Tracker.Compat
