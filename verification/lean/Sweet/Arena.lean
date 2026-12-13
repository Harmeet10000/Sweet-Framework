/- Abstract specification for src/sweet/memory/arena.mojo (BlockCursor subset).
   A single block with natural-number epochs, offsets and no alignment padding.
   No pointer semantics, machine wraparound or cleanup cost is assumed here. -/
namespace Sweet
structure Arena where
  capacity : Nat
  used : Nat
  epoch : Nat
  arenaId : Nat

structure View where
  start : Nat
  size : Nat
  epoch : Nat
  arenaId : Nat

def Live (a : Arena) (v : View) : Prop :=
  v.epoch = a.epoch ∧ v.start + v.size ≤ a.used ∧ a.used ≤ a.capacity ∧ v.arenaId = a.arenaId

def reserve (a : Arena) (n : Nat) : Option (Arena × View) :=
  if a.used + n ≤ a.capacity then
    some ({ a with used := a.used + n }, ⟨a.used, n, a.epoch, a.arenaId⟩)
  else none

def reset (a : Arena) : Arena := { a with used := 0, epoch := a.epoch + 1 }

theorem reserve_live {a b : Arena} {n : Nat} {v : View}
    (h : reserve a n = some (b, v)) : Live b v := by
  unfold reserve at h
  split at h
  · cases h
    exact ⟨rfl, Nat.le_refl _, by assumption, rfl⟩
  · contradiction

theorem reset_invalidates {a : Arena} {v : View} (h : Live a v) :
    ¬ Live (reset a) v := by
  intro stale
  exact (Nat.ne_of_lt (Nat.lt_succ_self a.epoch)) (h.1.symm.trans stale.1)

-- Reusing the exact byte range must not revive a pre-reset handle.
theorem reuse_invalidates {a b : Arena} {v : View} (h : Live a v)
    (newEpoch : b.epoch = (reset a).epoch) : ¬ Live b v := by
  intro stale
  exact (Nat.ne_of_lt (Nat.lt_succ_self a.epoch))
    (h.1.symm.trans (stale.1.trans newEpoch))

theorem foreign_rejected {a b : Arena} {v : View}
    (live : Live a v) (distinct : a.arenaId ≠ b.arenaId) : ¬ Live b v := by
  intro other
  exact distinct (live.2.2.2.symm.trans other.2.2.2)

theorem exhausted {a : Arena} {n : Nat} (full : a.capacity < a.used + n) :
    reserve a n = none := by
  unfold reserve
  exact if_neg (Nat.not_le_of_lt full)

end Sweet
