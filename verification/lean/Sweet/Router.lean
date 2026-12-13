/- Uncompressed byte trie. A child lookup is one abstract branch operation.
   The function representation models a dense table. It makes no claim about
   the runtime cost of a chain of closures, allocation, or path decoding. -/
namespace Sweet.Router

inductive Trie where
  | empty
  | node (handler : Option Nat) (children : UInt8 → Trie)

def value : Trie → Option Nat
  | .empty => none
  | .node h _ => h

def child : Trie → UInt8 → Trie
  | .empty => fun _ => .empty
  | .node _ f => f

def register (t : Trie) (path : List UInt8) (id : Nat) : Trie :=
  match path with
  | [] => .node (some id) (child t)
  | b :: rest =>
    let updated := register (child t b) rest id
    .node (value t) (fun k => if k = b then updated else child t k)

def lookup (t : Trie) (path : List UInt8) : Option Nat × Nat :=
  match path with
  | [] => (value t, 1)
  | b :: rest =>
    match t with
    | .empty => (none, 1)
    | .node _ children =>
      let result := lookup (children b) rest
      (result.1, result.2 + 1)

theorem registered (t : Trie) (path : List UInt8) (id : Nat) :
    (lookup (register t path id) path).1 = some id := by
  induction path generalizing t with
  | nil => rfl
  | cons b rest ih =>
    rw [register, lookup]
    dsimp only
    rw [if_pos rfl]
    exact ih (child t b)

theorem lookup_bound (t : Trie) (path : List UInt8) :
    (lookup t path).2 ≤ path.length + 1 := by
  induction path generalizing t with
  | nil =>
    rw [lookup]
    exact Nat.le_refl 1
  | cons b rest ih =>
    cases t with
    | empty => exact Nat.succ_le_succ (Nat.zero_le _)
    | node h f => exact Nat.succ_le_succ (ih (f b))

theorem sibling_preserved (t : Trie) (x y : UInt8) (different : y ≠ x)
    (rest : List UInt8) (id : Nat) :
    child (register t (x :: rest) id) y = child t y := by
  rw [register]
  exact if_neg different

theorem two_byte_hit (x y : UInt8) : (lookup (register .empty [x,y] 7) [x,y]).1 = some 7 := by
  exact registered .empty [x,y] 7

end Sweet.Router
