# 2. Memory Provenance, Mutability, and Places

At run time in Erased Core IR ([01-core.md](01-core.md)), a pointer `ptr` is a
bare `W`-bit address with zero metadata overhead. Provenance, bounds,
alignment, initialization, mutability, and thread synchronization are tracked
statically through erased `ghost` propositions and linear/fractional resources
(`Res`). Pre-erasure optimization passes and backend instruction schedulers
([07-targets-and-models.md](07-targets-and-models.md) §7.1) exploit these
verified disjointness and immutability facts, after which every `ghost` and
`lin` binder erases completely.

---

## 2.1 Binder Modes, Masks, and Telescopes

Every binder in a typed low-level `fn`, block header, or capability member has
one of three modes:

| Mode | Syntax | At run time | Structural rule |
|---|---|---|---|
| machine | `%x : T` (`T : MType`) | register / value | copy and drop freely |
| ghost | `ghost %h : A` or `ghost (x : A)` | erased | copy and drop freely |
| linear | `lin %o : R` (`R : Res`) | erased | consumed once on every exit path (`lin borrow (%o : R)` borrows and auto-returns `%o`) |

```text
fn_decl   = ["export" [abi_tag] str_lit] fn_attr* ["total"] "fn" sym_name specialization_args
            "(" [fn_params] ")" [fn_ghost_lin]
            "→" demand_ret ["/" row] [fn_clauses]
            ["fills" term "by" handler_expr] "{" fn_block+ "}"
fn_params = fn_param ("," fn_param)*
fn_param  = ssa_name ":" type | "block" ["ctl_free"] ssa_name ":" fn_sig
```

Concrete specialization arguments and the prohibition on low-level static
binders are specified in [03-generics-and-effects.md](03-generics-and-effects.md) §3.1.
Machine signatures are concrete; ghost contracts may remain universally quantified.

Each typed `fn` also carries an erased **invariant mask** `mask ℰ` (`ℰ : Set[Namespace]`,
defaulting to `⊤` — all invariant namespaces closed and available — when
omitted).

### Pure Instruction Transparency and Branch Facts

Every Core IR value instruction of [01-core.md](01-core.md) §1.4.1 and §1.4.2
(excluding `addr`, memory, atomic, call, and TCB `fhw.*` / `arch.*` / `thread.*`
instructions) is **transparent**: its bound `%name` unfolds definitionally to
its pure mathematical expression in subsequent types and proofs.

`br %c, L_true(…), L_false(…)` binds `ghost %c_true : %c == 1` in `L_true` and
`ghost %c_false : %c == 0` in `L_false`. `switch %v, default L_def, [k1: L1, …]`
binds `ghost %v_eq : %v == ki` in each `Li` and `ghost %v_def : %v ≠ k1 ∧ …` in
`L_def`.

### Affine and Persistent Resources

`Affine R` permits explicit `drop %o`; `Persistent R` permits explicit
`dup %o as (%o1, %o2)`. `Persistent` does not imply `Affine`; resources allowing
both implement both classes.

---

## 2.2 The Resource Algebra (`Res`)

```text
emp                         empty resource (Persistent, Affine, Objective)
R ∗ S                       separating conjunction (disjoint ownership)
∃ (x : A), R                existential quantification
⌜P⌝                         pure proposition P : Prop (Persistent, Affine, Objective)
p ↦ T v                     exclusive writable plain ownership of T at p holding v : ⟦T⟧
p ↦{q} T v                  fractional plain ownership (q : Frac, 0 < q ≤ 1); read-only when q < 1
p ↦ T ?                     uninitialized form: exclusive writable plain ownership of the size(T) bytes at p, holding anything (implements Writable, never Readable)
StructPad q S p             padding-byte ownership, alignment, and single-allocation witness for non-packed struct S at p (q : Frac, 0 < q ≤ 1)
p ↦ [T] xs                  exclusive contiguous slice of xs : List[⟦T⟧] at stride(T)
p ↦{q} [T] xs               fractional contiguous slice (p ↦{1} [T] xs is p ↦ [T] xs)
p ↦□ T v                    permanently frozen read-only points-to (Persistent, Affine; implements Readable, never Writable)
p ↦ₐ{q, V_hist} T H         initialized AtomicCell at p with fraction q ∈ (0, 1], modification-order history H : List[AtomicEntry[⟦T⟧]] (H ≠ []), and cumulative cell history view V_hist (Objective; p ↦ₐ{V_hist} T H is q == 1)
@V R                        resource R frozen at view V (Objective)
AcqReceipt V                witness that current thread's view satisfies V_cur ⊒ V (Persistent, Affine)
block p n A                 deallocation right for n-byte Mapped allocation at p aligned to A
code f S                    f : fnptr S is a valid function of signature S (Persistent, Affine, Objective)
inv N R                     shared invariant R in namespace N, requiring Objective R (Persistent, Affine, Objective)
own γ a                     ghost resource-algebra element a : M at ghost name γ (Objective)
▷ R                         step-indexed later guard for impredicative invariants
```

Where `⟦T⟧` maps machine types to pure types (`⟦iN⟧ = BitVec[N]`,
`⟦ptr⟧ = BitVec[W]`, `⟦fnptr S⟧ = BitVec[W]`, `⟦f32⟧ = BitVec[32]`,
`⟦f64⟧ = BitVec[64]`, `⟦⟨K × E⟩⟧ = Vector[⟦E⟧, K]`, `⟦[N × E]⟧ = Vector[⟦E⟧, N]`,
`⟦{T0, …}⟧ = ⟦T0⟧ × …`). Named struct/`place` layouts `type S { f0 : T0, f1 : T1, … }`
erase to `{T0, T1, …}`; `field_addr(S, p, .f1)` denotes `wrap_W(u(p) + offset_S(1))`
in pure terms, and `%p.f1` elaborates to `fieldptr {T0, T1, …}, %p, 1` in code.

### Points-To, Slices, and Unaligned SWAR/SIMD Access

`p ↦{q} T v` asserts `[u(p), u(p)+size(T))` lies in one live `Plain` allocation
(writable when `q = 1`), `u(p) mod align(T) = 0`, non-padding bytes match
`encode_zero(T, v)`, and the holding thread's `view` covers all `write_stamp`s
(and `read_stamps` + `init_readers` when `q = 1`). `p ↦ T ?` asserts the same
at `q = 1` without the `encode_zero` clause, so the `size(T)` bytes at `p` may
hold anything.

- `p ↦{q1 + q2} T v ⊣⊢ p ↦{q1} T v ∗ p ↦{q2} T v`, `p ↦ T v1 ∗ p ↦{q} T v2 ⊢ ⌜False⌝`,
  `p ↦ T ? ∗ p ↦{q} T v ⊢ ⌜False⌝`, `p ↦ T ? ∗ p ↦ T ? ⊢ ⌜False⌝`,
  and one-way `freeze_ro : (p ↦ T v) ==∗ (p ↦□ T v)` permanently freezes `[u(p), u(p)+size(T))`
  for `Persistent` read-only sharing (`Readable (p ↦□ T v) p T (align(T)) v`).
- `alloca` yields `p ↦ T ?` (in `FrameSlot`, below). `p ↦ T v ⊢ p ↦ T ?` is
  one-way: there is no erased ghost shift `(p ↦ T ?) ==∗ (∃ v : ⟦T⟧, p ↦ T v)`
  for any `T`; only a physical write (`store`) yields `p ↦ T v`, with
  `Writable R p T (align(T)) v (p ↦ T v)` for `R = p ↦ T ?` and `R = p ↦ T w`.
- For any non-packed struct layout `S = {T0, …, T{k-1}}` with fields
  `f0 : T0, …, f{k-1} : T{k-1}` (so `align(Tj)` divides `offset_S(j)` and
  `align(S)` for every `j`; `packed` structs split over `[i8]` via
  `Readable.from_bytes`/`Writable.to_bytes` instead):
  `p ↦{q} S (v0, …, v{k-1}) ⊣⊢ (∗_{j=0}^{k-1} field_addr(S, p, .fj) ↦{q} Tj vj) ∗ StructPad q S p`,
  where `StructPad q S p` carries `u(p) mod align(S) = 0`, single-allocation
  provenance pinning `[u(p), u(p)+size(S))` to one live `Plain` allocation, and
  `q`-fraction ownership of all non-field padding bytes in `[u(p), u(p)+size(S))`
  (requiring the holding thread's `view` to cover all `write_stamp`s on every
  padding byte for all `0 < q ≤ 1`, and additionally all `read_stamps` and
  `init_readers` when `q = 1`, matching `p ↦{q}` and `plain_read_range`;
  `StructPad (q1 + q2) S p ⊣⊢ StructPad q1 S p ∗ StructPad q2 S p`).
  Likewise for uninitialized non-packed structs:
  `p ↦ S ? ⊣⊢ (∗_{j=0}^{k-1} field_addr(S, p, .fj) ↦ Tj ?) ∗ StructPad 1 S p`.
- For uninitialized fixed-size arrays (`N ≥ 1`) and `packed` structs
  (`S = packed {T0, …, T{k-1}}`):
  `p ↦ [N × E] ? ⊣⊢ ∗_{k=0}^{N-1} (wrap_W(u(p) + k·stride(E)) ↦ E ? ∗ Pad_k)`
  in one live `Plain` allocation (with `u(p) mod align(E) == 0` and
  `u(p) + N·stride(E) ≤ 2^W`, where `Pad_k` is `emp` when `stride(E) == size(E)`
  and `wrap_W(u(p) + k·stride(E) + size(E)) ↦ [(stride(E) - size(E)) × i8] ?`
  otherwise); `p ↦ [N × i8] ? ⊣⊢ p ↦ [m × i8] ? ∗ wrap_W(u(p) + m) ↦ [(N - m) × i8] ?`
  in one live `Plain` allocation (with `u(p) + N ≤ 2^W`) for `0 < m < N`; and
  `p ↦ S ? ⊣⊢ p ↦ [size(S) × i8] ?`.
- `p ↦{q} [T] xs` is `⌜u(p) mod align(T) == 0⌝` for `xs = []`, and
  `∗_{k=0}^{xs.length-1} wrap_W(u(p) + k·stride(T)) ↦{q} T xs[k]` in one
  allocation for `xs ≠ []`.
- **Unaligned SWAR/SIMD:** `Readable.from_bytes` and `Writable.to_bytes` permit
  `load T, %q, align 1` and `store T %v, %q, align 1` for any byte-packed integer,
  float, or vector `T` (no `fnptr` or `i1`) over `%p ↦{q} [i8] bs` whenever
  `u(%q) = u(%p) + k` and `k + size(T) ≤ bs.length`; `Writable.to_bytes` also
  writes into `%q ↦ [size(T) × i8] ?`, yielding `%q ↦ [i8] encode_zero(T, %v)`.

### Plain Accesses and `FrameSlot`

```text
%v = load T, %p [, align A] using %o by pf       ; %o : R borrowed; pf : Readable R %p T A ?v
store T %v, %p [, align A] using %o as %o' by pf ; %o : R → %o' : R'; pf : Writable R %p T A %v R'
%p = alloca T [, align A] as %slot               ; %slot : FrameSlot %frame %p T A
```

`FrameSlot %frame %p T A ⊣⊢ (%p ↦ T ? ∗ SlotAnchor %frame %p T A)`. Every exit
(`ret`, `become`, outer `unwind`) consumes `FrameSlot` for each frame `alloca`
(auto-folded by [04-forms.md](04-forms.md) §4.3). Indirect calls require
`code %f S` from `%f = addr @g as %c`.

### Erased Ghost Instructions

```text
shift %a1, … ⇒ %b1, … by thm       ; thm : R_a1 ∗ … ==∗_{ℰ} R_b1 ∗ …
unpack %e as (x, %o)               ; opens ∃ (x : A), R
pack (w, %o) as %e : ∃ (x : A), R  ; introduces ∃ (x : A), R
have %h : P := pf                  ; binds ghost fact
dup %o as (%o1, %o2)               ; requires Persistent R
drop %o                            ; requires Affine R
ghost.alloc a as (γ, %o)           ; allocates valid resource-algebra state own γ a
inv.alloc N %o as %i               ; requires Objective R; consumes %o : R, binds %i : inv N R
```

---

## 2.3 Sealed Resources and Explicit Enders

```text
resource_decl = "resource" ident static_params "(" [fn_params] ")" [fn_ghost_lin] ":=" term
                ["sealed" "to" function_target ("," function_target)*]
                ["ends" "by" function_target ("|" function_target)*]
function_target = sym_name specialization_args

resource Open (%fd : i32) := ⌜%fd ≥ 0⌝ ∗ FdTicket %fd
  sealed to @open, @read, @write
  ends by   @close | @into_raw
```

Outside `sealed to` and `ends by`, `Open %fd` is opaque; every exit path must
pass `%o` out or invoke an `ends by` target.

Targets use the same instance resolution as calls (§3.1). In a generic resource,
target arguments may refer to its non-ghost static parameters; substitution
at the resource instance must produce a closed target key. A target naming a
generic function must supply all its non-ghost arguments: a bare name is not a
family wildcard. Ghost parameters cannot select an authorized executable.
A non-generic function, or one with only ghost static parameters, keeps its
bare target and universally quantified ghost contracts.

For example, `resource R static (T : MType) (%p : ptr) := emp sealed to
@make[T] ends by @drop[T]` authorizes only the selected implementations of
`@make[i16]` and `@drop[i16]` to unfold `R[i16]`. `@drop[i32]` cannot unfold
or end it. Merely calling an authorized function does not grant its caller
unfolding permission; it must use the function's contract and pass the token.
An ender must consume that resource instance under its checked contract on
every normal or exceptional exit, as with a non-generic ender.

Authorization compares resolved demand identity and canonical arguments, then
uses the build's selected implementation hash. Sealed-group identities and
dependencies (§8.1) include the instantiated resource, resolved targets, and
selected bodies; replacing a body rechecks its sealing and ender obligations.
Missing, ambiguous, wrong-arity, or non-closing targets reject checking. Target
resolution participates in the mutual sealed group, so forward references to
its own defining functions are permitted.

Required semantic acceptance cases (beyond grammar recognition):

| Resource declaration / attempted use | Result |
|---|---|
| `R[T]` lists `@make[T]` / `@drop[T]`; matching instance unfolds / consumes it | Accept after ordinary contract checks |
| `R[i16]` lists `@drop[i16]`; `@drop[i32]` tries to unfold or end it | Reject |
| Bare `@drop` refers to a function with a non-ghost static parameter | Reject; no wildcard or inferred argument mapping |
| Two selected bodies for the listed instance, or no available listed target | Reject |
| Ordinary non-generic `Open` and `@close` above | Preserve the existing rule |


---

## 2.4 View-Based Weak-Memory Rules, Operational Atomic Init, and Masks

- **`Objective R`** (`∀ V1 V2, ⟦R⟧(V1) ↔ ⟦R⟧(V2)`): `emp`, `⌜P⌝`, `own γ a`,
  `code f S`, `p ↦ₐ{q, V_hist} T H`, `@V S`, `inv N R`, `Seen p s`,
  `P.State p s`, and closures under `∗`, `∃`, and `▷`.
- **`Subjective` resources** (`p ↦{q} T v`, `p ↦ T ?`, `StructPad q S p`,
  `block p n A`, `AcqReceipt V`, and guarded-field tokens §2.5): depend on the
  holding thread's `V` (with
  `self_receipt : emp ==∗ AcqReceipt V_cur` for the executing thread's current
  view `V_cur`, and `AcqReceipt V1 ∗ AcqReceipt V2 ⊣⊢ AcqReceipt (V1 ⊔ V2)`).

### Operational Atomic Initialization, Modification-Order Histories, and Cumulative Views

Because `lemmyi` ([01-core.md](01-core.md) §1.5, `lemmyi/mem.demand`) keeps
fresh allocations `Plain` until an `atomic.*` instruction executes and tracks a
per-cell modification-order message list `cell.history`,
`p ↦ₐ{q, V_hist} T H` (`0 < q ≤ 1`; `p ↦ₐ{V_hist} T H` is shorthand for `q == 1`)
projects `cell.history` 1-to-1 onto a non-empty list `H : List[AtomicEntry[⟦T⟧]]`
(`type AtomicEntry static (A : Type) { val : A, rel : View, rmw_consumed : Bool }`,
with `¬H.last.rmw_consumed` and `m_i.rel_view ⊒ H[i].rel` including `m_i.ts` at `p`)
plus cumulative cell history view `V_hist`:

```text
p ↦ₐ{q1, V1} T H ∗ p ↦ₐ{q2, V2} T H  ⊣⊢  p ↦ₐ{q1 + q2, V1 ⊔ V2} T H
```

Across all live fractions `∑ q_j == 1`, `⨆_j V_j ⊒ atomic_cell_hist_view(cell)`
(`cell.init_readers`, `cell.atomic_readers`, and every message's `rel_view` and
`write_stamp`; `V_hist` weakens **upward only**: `V_hist ⊑ V_hist'`, and each
`H[i].rel` weakens **downward only**: `V_i' ⊑ V_i`). Holding full ownership
`p ↦ₐ{V_hist} T H` (`q == 1`) guarantees `V_hist ⊒ atomic_cell_hist_view(cell)`
covering **every** prior atomic write and **every** prior atomic read. There is
**no** erased ghost `to_atomic` shift on `Plain` memory; instead, an atomic cell
is initialized by a physical `atomic.store` while holding exclusive plain
ownership `%p ↦ T ?`:

- **`atomic.store` initialization:** Executing `atomic.store ord T %v, %p using %plain as (%at, %acq)`
  on `%plain : %p ↦ T ?` (`T` atomic-eligible, `u(%p) mod size(T) == 0`) performs
  the physical `atomic.store` in `.core` (converting `%p` to `AtomicCell` in
  `lemmyi` while the owning thread's view covers all prior plain accesses),
  producing `%at : %p ↦ₐ{V_new} T [AtomicEntry { val := %v, rel := V_rel, rmw_consumed := false }]`
  and `%acq : AcqReceipt V_new` (`V_new ⊒ V_rel`, with `V_rel = V_new` and
  optional freeze of `%s : S` into `@V_new S` on `ord ∈ {release, seq_cst}`).
- **De-atomizing (`from_atomic`):** Ghost shift
  `(%p ↦ₐ{V_hist} T H ∗ AcqReceipt V_acq ∗ ⌜V_acq ⊒ V_hist⌝) ==∗ (%p ↦ T H.last.val)`
  requires **full** atomic ownership (`q == 1`, so all reader fractions have
  recombined their `atomic.load` views into `V_hist`) and `AcqReceipt V_acq`
  covering `V_hist ⊒ atomic_cell_hist_view(cell)` (authorizing both plain `load`
  of `H.last.val` and whole-cell plain `store` / `unmap` in `lemmyi/mem.demand`
  without data race).

### Namespace Masks, Single-Step `open`, `▷`, and `@V` Freeze/Thaw

`inv.alloc N %o as %i` **requires `Objective R`**. Opening `%i : inv N R`
(`open_stmt = "open" ssa_name "as" ssa_name "{" fn_stmt* "}" "close" ssa_name`)
obeys three strict rules:

1. **Mask exclusion (no re-entrant opening):** `open %i as %r { body } close %r'`
   requires `N ∈ ℰ` (the current mask), checks `body` under reduced mask
   `ℰ \ {N}` (preventing any nested `open` of namespace `N`), and restores `ℰ`
   at `close %r'`.
2. **At most one physical atomic step:** `body` may contain **at most one
   physical instruction**, which must be an `atomic.*` instruction (no `call`,
   no plain `load`/`store`, no control-flow exit out of `open`), surrounded only
   by erased ghost instructions (`shift`, `unpack`, `pack`, `have`, `dup`,
   `drop`, `commit`).
3. **`▷ R` introduction and atomic-step stripping:** `later_intro : R ⊢ ▷ R`
   holds in ghost `shift`s. When `open` executes its single physical `atomic.*`
   instruction, that physical step strips one `▷` modality from conjuncts extracted
   before the instruction (`▷ S` becomes `S` at and after the atomic step;
   re-closing `inv N R` re-introduces `▷` via `later_intro`).
4. **Location-bound `@V` freeze, history placement (`atomic_store_back`), RMW consumption, and thaw:**
   - `atomic.load ord T, %p` on `%p ↦ₐ{q, V_old} T H` (`q > 0`) selects some
     `i < H.length` consistent with the thread's receipts (`∀ j < H.length, AcqReceipt V_a ∧ V_a ⊒ H[j].rel → i ≥ j`),
     returns `%r == H[i].val`, leaves `H` unchanged while **advancing**
     cumulative history to `∃ V_cur, %p ↦ₐ{q, V_old ⊔ V_cur} T H`, and when
     `ord ∈ {acquire, seq_cst}` yields `AcqReceipt V_read` with **`⌜V_read ⊒ H[i].rel⌝`**.
   - `atomic.store ord T %v, %p` requires full `q == 1` (`%p ↦ₐ{V_old} T H`),
     inserts `e_new = AtomicEntry { val := %v, rel := V_rel, rmw_consumed := false }`
     immediately after some `i < H.length` with `¬H[i].rmw_consumed` consistent
     with the thread's receipts (`∀ j < H.length, AcqReceipt V_a ∧ V_a ⊒ H[j].rel → i ≥ j`;
     in particular, holding `AcqReceipt V_a` with **`⌜V_a ⊒ H.last.rel⌝`** forces
     `i == H.length - 1`, appending `H' = H ++ [e_new]` regardless of
     `atomic_store_back`), updates cumulative history to `V_old ⊔ V_new`, yields
     `AcqReceipt V_new` (`⌜V_new ⊒ V_rel⌝`), and when `ord ∈ {release, seq_cst}`
     sets `V_rel = V_new` and freezes subjective `%s : S` into `@V_new S`.
   - `atomic.rmw` and **succeeding** `atomic.cmpxchg` require full `q == 1`
     (`%p ↦ₐ{V_old} T H`), select `i < H.length` with `¬H[i].rmw_consumed` (and
     `H[i].val == %exp` for succeeding `cmpxchg`), mark `H[i].rmw_consumed := true`
     and insert `AtomicEntry { val := v_new, rel := V_rel', rmw_consumed := false }`
     at `i + 1` (so any cell updated solely by RMWs/CAS maintains a single
     un-consumed entry `H.last`), yield `AcqReceipt V_new` (`⌜V_new ⊒ V_rel'⌝`,
     plus **`⌜V_new ⊒ H[i].rel⌝`** on `acquire`/`acq_rel`/`seq_cst`), continue
     the release sequence (`V_rel' = H[i].rel ⊔ V_new` and freeze `%s : S` into
     `@V_rel' S` on `release`/`acq_rel`/`seq_cst`, else `V_rel' = H[i].rel`),
     and update cumulative history to `V_old ⊔ V_new`; **failing**
     `atomic.cmpxchg` acts as `atomic.load` with `ord_f`.
   - `atomic.fence ord` type-checks wherever another `atomic.*` instruction may
     appear, including as the single physical instruction of an `open` body
     (rules 2–3), and itself requires, consumes and produces no resource or
     receipt, so a protocol that depends on its view updates (`atomic_fence_mem`
     in `lemmyi/mem.demand`) cannot be proved until rules for them are added.
   - `thaw : (@V S ∗ AcqReceipt V_acq ∗ ⌜V_acq ⊒ V⌝) ==∗ (S ∗ AcqReceipt V_acq)`.

---

## 2.5 `place` Declarations: Concurrent, Exclusive, and Device Protocols as Demands

A **`place`** specifies a concurrent, exclusive, or device memory protocol as
human-readable `demand fn` state-transition contracts refined by ordinary sealed
`fn` implementations:

```text
place_decl = "place" ident static_params ("(" param_or_ssa ")")+ ":" ("shared" | "exclusive" | "mmio") "{"
               ["layout" "{" field_decl* [".."] "}"]
               "states" "(" param_list ")" ["preordered" "by" term]
               guard_decl*
               demand_decl*
             "}"
guard_decl = "guard" ident ":" ("write" "while" term "using" term | "read" "from" term "using" term)+
impl_place = "impl" "place" ident specialization_args ("(" param_or_ssa ")")+ "{"
               "layout" "{" field_decl* "}"
               ["ghost" "(" param_list ")"]
               "repr" ":=" term
             "}"
commit_stmt  = "commit" "(" term ("," term)* ")" ["give" ssa_name*] ["take" ssa_name*]
commit_shift = "commit" "shift" "(" ssa_name ("," ssa_name)* ")" "⇒" "(" ssa_name ("," ssa_name)* ")" "by" proof
```

- **Place kinds (`: shared`, `: exclusive`, `: mmio`) and exposed state token `P.State %p s`:**
  Every place `P` with `states (s : S)` defines an `Objective` linear state
  resource **`P.State %p s`** held inside `impl place`'s `repr` and exposed to
  callers **exclusively** inside a call's atomic `commit shift`:
  - **`: shared`:** `P %p …` automatically has **`Persistent`, `Affine`, and
    `Objective`** instances (freely shared across threads) and invariant
    namespace **`P.ns : Namespace`** (`P.ns ∈ ℰ` at calls); `impl place` wraps
    `repr` in `inv P.ns (…)` (requiring `Objective repr`, accessed via
    single-atomic-step `open … close`). Any `: shared` place whose
    implementation executes a standalone `atomic.load` or `atomic.store`
    declares `states (s : S) preordered by (⊑)` (reflexive and transitive), and
    every `commits` transition `(s', Post)` must satisfy `Post → s ⊑ s'`.
  - **`: exclusive`:** `P %p …` is a **linear (`Subjective`, non-`Persistent`)**
    handle (`Affine` iff `repr` is `Affine`) holding `P.State %p s ∗ repr`
    directly with **no** `inv` wrapper, **no** namespace `P.ns` (`∅` mask),
    **no** `open`, and **no** preorder requirement; operations taking
    `lin borrow (%pl : P %p …)` (or linear `%pl`) mutate plain `%p ↦ …` fields
    across multi-instruction sequences and update `s ↦ s'` at `commit (s', pf)`.
  - **`: mmio`:** `P %p …` is a **linear (`Subjective`, non-`Persistent`,
    non-`Affine`)** handle over a disjoint MMIO address range
    `[u(%p), u(%p)+size(Layout))` (`mmio_range_disjoint` in `lemmyi/mem.demand`)
    with **no** `inv` or `P.ns` (unless explicitly wrapped in a `: shared`
    `Lock`/place); `impl place` holds linear per-field
    `mmio_reg(field_addr(Layout, %p, .f), Tf)` tokens (minted solely inside an
    audited `tcb handler` at device-map time,
    [03-generics-and-effects.md](03-generics-and-effects.md) §3.4), authorizing
    `load.io Tf, %pf` and `store.io Tf %v, %pf` inside `P`'s sealed operations
    with abstract device transitions recorded at `commit (s', pf)`.

```text
place Lock (%p : ptr) (R : Res) : shared {
  layout { state : i32, .. }
  states (n : Nat) preordered by (fun (a, b) ⇒ a ≤ b)

  demand fn @Lock.acquire(%p : ptr)
    lin borrow (%pl : Lock %p R)
    → ret(%ok : i1)
    commits (fun (n : Nat) ⇒ (n, true))
    give    emp
    take    (if %ok == 1 then R ∗ Held %p else emp)

  demand fn @Lock.release(%p : ptr)
    lin borrow (%pl : Lock %p R)
    → ret()
    commits (fun (n : Nat) ⇒ (n + 1, true))
    give    R ∗ Held %p
    take    emp
}

resource Held(%p : ptr) ghost (γ_h : GhostName) :=
  ∃ (V_h : View), own γ_h (Excl V_h) ∗ AcqReceipt V_h
  sealed to @Lock.acquire, @Lock.release

impl place Lock (%p : ptr) (R : Res) {
  layout { state : i32 }
  ghost  (γ : GhostName, γ_h : GhostName)
  repr := inv Lock.ns (∃ (n : Nat, H : List[AtomicEntry[BitVec[32]]], V_hist : View),
            Lock.State %p n ∗ field_addr(Lock, %p, .state) ↦ₐ{V_hist} i32 H ∗ own γ (Auth n)
            ∗ ⌜H.length ≥ 1 ∧ ∀ (i : Nat), i + 1 < H.length → H[i].val == 1 ∨ H[i].rmw_consumed⌝
            ∗ (if H.last.val == 0
               then @(H.last.rel) (R ∗ own γ_h (Excl H.last.rel))
               else ⌜H.last.val == 1⌝ ∗ own γ_h (AuthView H.last.rel)))
}
```

### Lock-Free Retry Loops and Caller `commit shift` Composition

```text
place Stack static (T : MType) (%p : ptr) (Item : ⟦T⟧ → Res) : shared {
  layout { head : ptr, .. }
  states (n : Nat, xs : List[⟦T⟧]) preordered by (fun (a, b) ⇒ a.1 ≤ b.1)

  demand fn @Stack.pop(%p : ptr)
    lin borrow (%pl : Stack[T] %p Item, %g : EpochGuard)
    → ret(%r : ptr)
    commits (fun (st : (Nat × List[⟦T⟧])) ⇒ match st.2 {
      []     ⇒ ((st.1, []),     %r == null)
      x :: t ⇒ ((st.1 + 1, t),  %r ≠ null)
    })
    give emp
    take (fun (st : (Nat × List[⟦T⟧])) ⇒ match st.2 {
      []     ⇒ emp
      x :: _ ⇒ DetachedNode %r x ∗ Item x
    })
}
```

- **Caller invariant & sequential composition:** For a call to an operation with
  `commits (fun s ⇒ (s'(s, %r), Post(s, %r)))` (`Post : S → Ret → Prop`) under
  caller mask `ℰ` (requiring `P.ns ∈ ℰ`), a caller may attach:
  `%r = call @Stack.pop(%s) … commit shift (%st, %m) ⇒ (%st, %m') by thm`
  where `thm : ∀ (s, %r), Post(s, %r) → (Stack.State %s (s'(s, %r)) ∗ R_m(s)) ==∗_{ℰ \ {Stack.ns}} (Stack.State %s (s'(s, %r)) ∗ R_m'(s, %r))`.
  Because `thm` receives `Stack.State %s …` linked directly to `s` and `s'`,
  callers holding authoritative or fractional ghost algebra mirrors of `s`
  prove both concurrent protocol steps and sequential properties (`push(x); pop() == x`)!
- **Implementer single-commit check:** Entering the implementing `fn` binds a
  linear `Uncommitted` token carrying the caller's ghost shift; at the winning
  `open … { atomic.* … commit (s', pf) … } close` step, `Uncommitted` runs the
  caller's shift while `P.State %p s` updates to `s'`, yielding `Committed(res)` for `ret`.

### Guarded Non-Atomic Fields

For `guard f : write while Pw(s) using Wg(%p)` and `: read from Pr(s) using Rg(%p)`,
`impl place` partitions ownership of `p_f = field_addr(Layout, %p, .f)` by state
so plain `load`/`store`s execute **outside** `open`:

- While `Pw(s)` holds, `Wg(%p)` carries exclusive `∃ (v : ⟦Tf⟧), p_f ↦ Tf v`
  outside `repr` (and `repr` holds `emp` for `.f`).
- For a **`Persistent` reader guard `Rg(%p)`** (`Guard.Stability` guaranteeing
  `¬Pw(s')` forever once `Pr(s)` holds), entering `Pr(s)` applies `freeze_ro` so
  both `repr` and `Rg(%p)` carry `@V_f (p_f ↦□ Tf v)`; any thread receiving
  `Rg(%p)` + `AcqReceipt V` (`V ⊒ V_f`) thaws `p_f ↦□ Tf v` and reads via plain
  `load` outside `open`! (For reversible non-persistent `Rg(%p, q)`, `Rg` holds
  fractional `p_f ↦{q} Tf v` while `repr` holds the complement `1 - ∑ q`.)

`impl place` proves three CIC theorems:

1. **`Guard.Exclusion`:** `(Wg(%p) ∗ Wg(%p) ⊢ ⌜False⌝) ∧ (Wg(%p) ∗ Rg(%p) ⊢ ⌜False⌝) ∧ (∀ s, ¬(Pw(s) ∧ Pr(s)))`.
2. **`Guard.Stability`** (for persistent `Rg`): `∀ s s', Pr(s) → s ⊑ s' → (Pr(s') ∧ ¬Pw(s'))`.
3. **`Guard.ViewSync`:** Every `commit` issuing `Wg` or `Rg` yields `AcqReceipt V`
   with `⌜V ⊒ V_f⌝`, and leaving `Pw(s)` returns `p_f ↦ Tf v` into `repr` frozen at `V_f' ≤ V_release`.
