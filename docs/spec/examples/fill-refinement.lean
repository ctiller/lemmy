import Std

/- A proof-composition witness, not an implementation of Lemmy's memory model.
   Addresses are mathematical naturals; production store/packing lemmas must
   additionally establish machine bounds, alignment, ownership, and encoding. -/
namespace FillRefinement

abbrev Heap (A : Type) := Nat → A

structure Code where
  base : Nat
  stride : Nat
  lanes : Nat

def slot (c : Code) (j : Nat) : Nat := c.base + j * c.stride

def chunk (c : Code) (remaining : Nat) : Nat :=
  if c.lanes ≤ remaining then c.lanes else 1

noncomputable def writeChunk (c : Code) (h : Heap A) (i d : Nat) (v : A) : Heap A := by
  classical
  exact fun address => if ∃ j, i ≤ j ∧ j < i + d ∧ slot c j = address then v else h address

noncomputable def run (c : Code) (n : Nat) (v : A) : Nat → Nat → Heap A → Nat × Heap A
  | 0, i, h => (i, h)
  | fuel + 1, i, h =>
    if i < n then
      let d := chunk c (n - i)
      run c n v fuel (i + d) (writeChunk c h i d v)
    else (i, h)

def Filled (c : Code) (h : Heap A) (i : Nat) (v : A) : Prop :=
  ∀ j, j < i → h (slot c j) = v

theorem slot_injective (c : Code) (stride_pos : 0 < c.stride) :
    Function.Injective (slot c) := by
  intro x y h
  exact Nat.eq_of_mul_eq_mul_right stride_pos (Nat.add_left_cancel h)

theorem chunk_bounds (c : Code) (lanes_pos : 0 < c.lanes)
    (remaining : Nat) (positive : 0 < remaining) :
    0 < chunk c remaining ∧ chunk c remaining ≤ remaining := by
  unfold chunk
  split <;> omega

theorem write_read (c : Code) (stride_pos : 0 < c.stride)
    (h : Heap A) (i d j : Nat) (v : A) :
    writeChunk c h i d v (slot c j) =
      if i ≤ j ∧ j < i + d then v else h (slot c j) := by
  classical
  have membership : (∃ k, i ≤ k ∧ k < i + d ∧ slot c k = slot c j) ↔
      (i ≤ j ∧ j < i + d) := by
    constructor
    · rintro ⟨k, lower, upper, same⟩
      have eq := slot_injective c stride_pos same
      subst k
      exact ⟨lower, upper⟩
    · intro bounds
      exact ⟨j, bounds.1, bounds.2, rfl⟩
  simp only [writeChunk, membership]

theorem preserve (c : Code) (stride_pos : 0 < c.stride)
    (h : Heap A) (i d : Nat) (v : A) (filled : Filled c h i v) :
    Filled c (writeChunk c h i d v) (i + d) v := by
  intro j upper
  rw [write_read c stride_pos]
  split
  · rfl
  · apply filled j
    omega

theorem frame (c : Code) (h : Heap A) (i d address : Nat) (v : A)
    (outside : ¬ ∃ j, i ≤ j ∧ j < i + d ∧ slot c j = address) :
    writeChunk c h i d v address = h address := by
  classical
  simp [writeChunk, outside]

theorem run_correct (c : Code) (stride_pos : 0 < c.stride)
    (lanes_pos : 0 < c.lanes) (n : Nat) (v : A) (fuel : Nat) :
    ∀ i h, i ≤ n → n - i ≤ fuel → Filled c h i v →
      let out := run c n v fuel i h
      out.1 = n ∧ Filled c out.2 n v := by
  induction fuel with
  | zero =>
    intro i h upper budget filled
    have eq : i = n := by omega
    subst i
    exact ⟨rfl, filled⟩
  | succ fuel ih =>
    intro i h upper budget filled
    simp only [run]
    split
    · rename_i active
      have positive : 0 < n - i := by omega
      have bounds := chunk_bounds c lanes_pos (n - i) positive
      apply ih (i + chunk c (n - i)) (writeChunk c h i (chunk c (n - i)) v)
      · omega
      · omega
      · exact preserve c stride_pos h i _ v filled
    · have eq : i = n := by omega
      subst i
      exact ⟨rfl, filled⟩

theorem run_frame (c : Code) (lanes_pos : 0 < c.lanes)
    (n : Nat) (v : A) (fuel : Nat) :
    ∀ i h address, i ≤ n →
      (∀ j, j < n → slot c j ≠ address) →
      (run c n v fuel i h).2 address = h address := by
  induction fuel with
  | zero => intros; rfl
  | succ fuel ih =>
    intro i h address upper outside
    simp only [run]
    split
    · rename_i active
      have bounds := chunk_bounds c lanes_pos (n - i) (by omega)
      rw [ih (i + chunk c (n - i)) _ address (by omega) outside]
      apply frame
      rintro ⟨j, lower, high, same⟩
      exact outside j (by omega) same
    · rfl

theorem generated_fill (c : Code) (stride_pos : 0 < c.stride)
    (lanes_pos : 0 < c.lanes) (n : Nat) (h : Heap A) (v : A) :
    let out := run c n v n 0 h
    out.1 = n ∧ (∀ j, j < n → out.2 (slot c j) = v) ∧
      (∀ address, (∀ j, j < n → slot c j ≠ address) →
        out.2 address = h address) := by
  have filled : Filled c h 0 v := by intro j impossible; omega
  have correct := run_correct c stride_pos lanes_pos n v n 0 h
    (by omega) (by omega) filled
  exact ⟨correct.1, correct.2, fun address outside =>
    run_frame c lanes_pos n v n 0 h address (by omega) outside⟩

-- Dense scalar, padded scalar, and a four-lane block with scalar tail.
example (n base : Nat) (h : Heap A) (v : A) :=
  generated_fill ⟨base, 4, 1⟩ (by simp) (by simp) n h v
example (n base : Nat) (h : Heap A) (v : A) :=
  generated_fill ⟨base, 16, 1⟩ (by simp) (by simp) n h v
example (n base : Nat) (h : Heap A) (v : A) :=
  generated_fill ⟨base, 4, 4⟩ (by simp) (by simp) n h v

#print axioms generated_fill
end FillRefinement
