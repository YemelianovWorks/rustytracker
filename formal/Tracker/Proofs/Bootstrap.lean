import Std

namespace Tracker.Bootstrap

/-- Mathematical row-major indexing, independent of machine-integer overflow. -/
def linearIndex (channels row column : Nat) : Nat :=
  row * channels + column

/-- The bootstrap proves a genuine quantified bound, not production correctness. -/
theorem linear_index_lt (rows channels row column : Nat)
    (hrow : row < rows) (hcolumn : column < channels) :
    linearIndex channels row column < rows * channels := by
  unfold linearIndex
  calc
    row * channels + column < row * channels + channels :=
      Nat.add_lt_add_left hcolumn _
    _ = (row + 1) * channels := by simp [Nat.add_mul]
    _ ≤ rows * channels := Nat.mul_le_mul_right channels (Nat.succ_le_of_lt hrow)

end Tracker.Bootstrap
