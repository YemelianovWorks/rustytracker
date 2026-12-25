import Tracker.Edit.Model

namespace Tracker.Edit
open Tracker.Model

def duplicateOrder (m : Module) (index : Nat) : Except String (Module × Nat) := do
  if m.orders.length ≥ 255 then throw "order_count"
  let some target := m.orders[index]? | throw "order"
  return ({ m with orders := m.orders.insertIdx (index + 1) target }, 0)

def deleteOrder (m : Module) (index : Nat) : Except String (Module × Nat) := do
  if index ≥ m.orders.length then throw "order"
  return ({ m with orders := if m.orders.length = 1 then [0] else m.orders.eraseIdx index }, 0)

def setOrder (m : Module) (index target : Nat) : Except String (Module × Nat) := do
  if index ≥ m.orders.length then throw "order"
  return ({ m with orders := m.orders.set index target }, 0)

def moveOrder (m : Module) (source target : Nat) : Except String (Module × Nat) := do
  if source ≥ m.orders.length || target ≥ m.orders.length then throw "order"
  let some item := m.orders[source]? | throw "order"
  return ({ m with orders := (m.orders.eraseIdx source).insertIdx target item }, 0)

def blankPattern (rows channels : Nat) : Pattern :=
  { rows, allocated := channels, cells := List.replicate (rows * channels) {} }

def createPattern (m : Module) (rows : Nat) : Except String (Module × Nat) := do
  if m.patterns.length ≥ 256 then throw "pattern"
  if rows = 0 then throw "row"
  if rows > 256 then throw "row"
  return ({ m with patterns := m.patterns ++ [blankPattern rows m.active] }, m.patterns.length)

def deletePatternTarget (index target : Nat) : Nat :=
  if target = index then 0 else if target > index then target - 1 else target

def deletePattern (m : Module) (index : Nat) : Except String (Module × Nat) := do
  if m.patterns.length ≤ 1 || index ≥ m.patterns.length then throw "pattern"
  return ({ m with patterns := m.patterns.eraseIdx index
                   orders := m.orders.map (deletePatternTarget index) }, 0)

end Tracker.Edit
