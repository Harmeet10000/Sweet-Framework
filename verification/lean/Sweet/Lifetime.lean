import Sweet.Arena

namespace Sweet

-- The single-block arithmetic theorem remains separate from the ownership protocol.
theorem prior_preserved {a b : Arena} {n : Nat} {v old : View}
    (prior : Live a old) (h : reserve a n = some (b, v)) :
    Live b old ∧ old.start + old.size ≤ v.start := by
  unfold reserve at h
  split at h
  · cases h
    exact ⟨⟨prior.1, Nat.le_trans prior.2.1 (Nat.le_add_right _ _), by assumption, prior.2.2.2⟩, prior.2.1⟩
  · contradiction

def attempt (a : Arena) (n : Nat) : Arena :=
  match reserve a n with
  | none => a
  | some (b, _) => b

theorem failure_atomic {a : Arena} {n : Nat} (h : reserve a n = none) :
    attempt a n = a := by
  unfold attempt
  rw [h]

structure Owned where
  arena : Arena
  owner : Nat
  borrowers : Nat
  cleanups : List Nat
  extraBlocks : Nat
  active : Bool

def retire (a : Owned) (worker : Nat) : Option (Owned × List Nat × Nat) :=
  if worker = a.owner ∧ a.borrowers = 0 ∧ a.active = true then
    some ({a with arena := reset a.arena, active := false, cleanups := [], extraBlocks := 0},
          a.cleanups.reverse, 1 + a.cleanups.length + a.extraBlocks)
  else none

theorem retirement_guard {a b : Owned} {w cost : Nat} {log : List Nat}
    (ok : retire a w = some (b, log, cost)) :
    w = a.owner ∧ a.borrowers = 0 ∧ log = a.cleanups.reverse ∧
    cost = 1 + a.cleanups.length + a.extraBlocks ∧ b.active = false := by
  unfold retire at ok
  split at ok
  · rename_i gate
    cases ok
    exact ⟨gate.1, gate.2.1, rfl, rfl, rfl⟩
  · contradiction

-- This function emits a dispatch event only in an actual eligible scheduler step.
def dispatchTick (due now : Nat) (cancelled fired : Bool) : Option Nat :=
  if due ≤ now ∧ cancelled = false ∧ fired = false then some now else none

theorem dispatch_safe {due now tick : Nat} {cancelled fired : Bool}
    (seen : dispatchTick due now cancelled fired = some tick) :
    due ≤ tick ∧ cancelled = false ∧ fired = false := by
  unfold dispatchTick at seen
  split at seen
  · rename_i gate
    cases seen
    exact gate
  · contradiction

end Sweet

namespace Sweet

-- Construct concrete traces so the guards above have reachable premises.
theorem retirement_witness :
    ∃ (a b : Owned) (log : List Nat) (cost : Nat), a.arena.used = 8 ∧ a.cleanups = [1, 2] ∧
      retire a 7 = some (b, log, cost) ∧ log = [2, 1] ∧ cost = 4 := by
  let a : Owned := ⟨⟨8, 8, 41, 3⟩, 7, 0, [1, 2], 1, true⟩
  exact ⟨a, {a with arena := reset a.arena, active := false, cleanups := [], extraBlocks := 0},
         [2, 1], 4, rfl, rfl, rfl, rfl, rfl⟩

theorem reuse_witness :
    ∃ (a b : Arena) (v w : View), Live a v ∧ reserve a 1 = none ∧
      reserve (reset a) 8 = some (b, w) ∧ v.start = w.start ∧ ¬ Live b v := by
  let a : Arena := ⟨8, 8, 41, 3⟩
  let v : View := ⟨0, 8, 41, 3⟩
  have live : Live a v := ⟨rfl, Nat.le_refl _, Nat.le_refl _, rfl⟩
  exact ⟨a, ⟨8, 8, 42, 3⟩, v, ⟨0, 8, 42, 3⟩, live, rfl, rfl, rfl,
         reuse_invalidates live rfl⟩

end Sweet
