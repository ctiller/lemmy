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
Within id p n R             R (owning ≥ 1 byte in [u(p), u(p)+n)) with live single-allocation identity id : AllocId for [u(p), u(p)+n)
PlainOnly R                 R refined so every owned byte is PlainByte/RetiredByte (never AtomicHead/AtomicTail)
Unread R                    exclusive (q = 1) R refined so every owned byte has empty plain-reader stamps (read_stamps/init_readers = [])
AtomicSlot p T              exclusive p ↦ T ? with PlainOnly (p ↦ T ?) or an exact-width AtomicHead at p (§2.4)
AtomicValue p T v           exclusive p ↦ T v with that same shape (§2.4)
p ↦ [T] xs                  exclusive contiguous slice of xs : List[⟦T⟧] at stride(T)
p ↦{q} [T] xs               fractional contiguous slice (p ↦{1} [T] xs is p ↦ [T] xs)
p ↦□ T v                    permanently frozen read-only points-to (Persistent, Affine; implements Readable, never Writable)
p ↦ₐ{q, V_hist, B} T H      Objective atomic fraction q, full modification history H, cumulative view V_hist and plain-reader bound B (§2.4)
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
and retained read prerequisites ([§1.6](01-core.md)), plus `read_stamps` and
`init_readers` when `q = 1`. `p ↦ T ?` asserts the same
at `q = 1` without the `encode_zero` clause, so the `size(T)` bytes at `p` may
hold anything. At **every** fraction a plain points-to range must contain
in full each retained atomic cell it touches, including at every recursive
split boundary below (fields, elements, padding parts and packed bytes).
Thus two individually readable halves of a retained `i64` are not a slice
of two `i32` cells: `frame` cannot grant a partial write by splitting or
recombining shares.

- `p ↦{q1 + q2} T v ⊣⊢ p ↦{q1} T v ∗ p ↦{q2} T v`, `p ↦ T v1 ∗ p ↦{q} T v2 ⊢ ⌜False⌝`,
  `p ↦ T ? ∗ p ↦{q} T v ⊢ ⌜False⌝`, `p ↦ T ? ∗ p ↦ T ? ⊢ ⌜False⌝`,
  and one-way `freeze_ro : (p ↦ T v) ==∗ (p ↦□ T v)` permanently freezes `[u(p), u(p)+size(T))`
  for `Persistent` read-only sharing (`Readable (p ↦□ T v) p T (align(T)) v`).
- `PlainOnly R` refines a plain-ownership resource `R` by asserting every byte
  owned by `R` is physically `PlainByte` or `RetiredByte` (never `AtomicHead`
  or `AtomicTail`). `Unread R` refines an **exclusive** (`q = 1`) plain or
  exact-width resource `R` (`p ↦ T ?`, `p ↦ T v`, `PlainOnly …`, `AtomicSlot`,
  `AtomicValue`, arrays/structs/exclusive slices, `FrameSlot`) by asserting
  every owned byte has empty plain-reader stamps (`read_stamps == []` on
  `PlainByte` and `RetiredByte`, `init_readers == []` on any owned
  `AtomicHead`). Neither can be separated from `R` across a write or
  conversion. Both weaken one-way (`Unread R ⊢ R`, `PlainOnly R ⊢ R`), commute
  (`Unread (PlainOnly R) ⊣⊢ PlainOnly (Unread R)`), distribute over `∃`,
  `Within`, and disjoint `∗` splits (arrays, structs, exclusive slices), and
  are the identity when `R` owns no bytes (`emp`, `⌜P⌝`, `SlotAnchor`).
  `PlainOnly` is preserved by `Readable` borrows and fractional `q1 + q2`
  splits (concurrent readers cannot convert to atomic while `q < 1`). `Unread`
  is **never** preserved by fractional splits or any plain read (`load`,
  `memcpy` source, `"write"`, `"open"`): those must first weaken `Unread R ⊢ R`,
  because plain reads append to `read_stamps`/`init_readers`.
- Fresh plain allocations and whole-range plain writes produce
  `Unread (PlainOnly …)`: `alloca` yields
  `Unread (PlainOnly (FrameSlot %frame %p T A))` (unfolding to
  `Unread (PlainOnly (%p ↦ T ?)) ∗ SlotAnchor %frame %p T A`, weakening to
  `FrameSlot %frame %p T A`), mutable `global @g : T mut = init` supplies
  `Unread (PlainOnly (p ↦ T init))` at entry (`const` globals supply
  `p ↦□ T init`), and non-null `"map"` (`m = round_up(u(%n), 4096)`) supplies
  `block %p m 4096 ∗ Unread (PlainOnly (%p ↦ [i8] (replicate m 0x00)))`.
  `p ↦ T v ⊢ p ↦ T ?` is one-way: there is no erased ghost shift
  `(p ↦ T ?) ==∗ (∃ v : ⟦T⟧, p ↦ T v)` for any `T`; only a physical write
  (`store`) yields `p ↦ T v` and retires any covered atomic cells, with
  `Writable R p T (align(T)) v (Unread (PlainOnly (p ↦ T v)))` for
  `R = p ↦ T ?` and `R = p ↦ T w`. Likewise, whole-range `memcpy`/`memset` of
  `u(%n) > 0` bytes yield `Unread (PlainOnly …)` on the written destination
  range; `"read"` returning `k > 0` physically writes fresh `PlainByte`s on
  `[u(%p), u(%p)+k)` and `RetiredByte`s (retaining prior `init_readers`) on
  `[u(%p)+k, cell.base_a + cell.width)` if `u(%p) + k` lies strictly inside a
  retired atomic cell, so typed proofs obtain `Unread (PlainOnly …)` on
  `[u(%p), u(%p)+k)` and `PlainOnly …` (without `Unread`) on `[u(%p)+k, u(b) + size(U))`
  for any cell statically known via `AtomicSlot b U` or `AtomicValue b U v` to
  satisfy `u(%p) ≤ u(b) < u(%p)+k < u(b) + size(U)`, preserving prior shape
  elsewhere (and across the whole buffer when `k ≤ 0`); and each non-empty
  `extern "C"` write `(addr, bytes)` yields `Unread (PlainOnly …)` on its
  written range.
- For any non-packed struct layout `S = {T0, …, T{k-1}}` with fields
  `f0 : T0, …, f{k-1} : T{k-1}` (so `align(Tj)` divides `offset_S(j)` and
  `align(S)` for every `j`; `packed` structs split over `[i8]` via
  `Readable.from_bytes`/`Writable.to_bytes` instead):
  `p ↦{q} S (v0, …, v{k-1}) ⊣⊢ (∗_{j=0}^{k-1} field_addr(S, p, .fj) ↦{q} Tj vj) ∗ StructPad q S p`,
  where `StructPad q S p` carries `u(p) mod align(S) = 0`, single-allocation
  provenance pinning `[u(p), u(p)+size(S))` to one live `Plain` allocation, and
  `q`-fraction ownership of all non-field padding bytes in `[u(p), u(p)+size(S))`
  (respecting the same whole-cell boundaries and view rules as the parent:
  the holding thread's `view` covers all `write_stamp`s on every
  padding byte for all `0 < q ≤ 1`, and additionally all `read_stamps` and
  `init_readers` when `q = 1`, matching `p ↦{q}` and `plain_read_range`;
  `StructPad (q1 + q2) S p ⊣⊢ StructPad q1 S p ∗ StructPad q2 S p`).
  Likewise for uninitialized non-packed structs:
  `p ↦ S ? ⊣⊢ (∗_{j=0}^{k-1} field_addr(S, p, .fj) ↦ Tj ?) ∗ StructPad 1 S p`.
- `Within id p n R` requires `n > 0` and `R` to own a positive fraction (`q > 0`,
  plain, frozen, or atomic) of at least one byte in `[u(p), u(p)+n)` (never
  byte-empty resources such as `emp` or `⌜P⌝`). It annotates `R` with the erased
  ghost identity `id : AllocId` (`Alloc.id`, `lemmyi/mem.demand`) of one live
  data allocation containing `[u(p), u(p)+n)` without wrap; every owned byte of
  `R` lies in `[u(p), u(p)+n)` and belongs to `id`. It adds no byte ownership
  (including of gaps), is forgettable (`Within id p n R ⊢ R`), and preserves
  `R`'s view obligations and `Objective`/`Subjective` classification. Because
  deallocation requires exclusive (`q = 1`) ownership of every byte of `id`, no
  `Within` witness can outlive deallocation or detach across a gap. Monotonicity
  (`(R1 ⊢ R2) ⇒ (Within id p n R1 ⊢ Within id p n R2)`) requires `R2` to remain
  supported within and own at least one byte in `[u(p), u(p)+n)`. `Within`
  distributes over `∃` (`Within id p n (∃ (x : A), R) ⊣⊢ ∃ (x : A), Within id p n R`
  when `R` owns at least one byte in, and is supported within, `[u(p), u(p)+n)`
  for every `x`). Non-byte-owning
  resources frame freely (`Within id p n (R ∗ S) ⊣⊢ Within id p n R ∗ S`). Both
  same-interval fractional distribution
  (`Within id p n (R1 ∗ R2) ⊣⊢ Within id p n R1 ∗ Within id p n R2`) and disjoint
  subrange split/rejoin (adjacent or separated by an unowned stride gap in the
  same contiguous allocation `id`:
  `Within id p n (R1 ∗ R2) ⊣⊢ Within id p n1 R1 ∗ Within id q n2 R2` for
  `n1, n2 > 0`, `u(p) + n1 ≤ u(q)`, `u(q) + n2 == u(p) + n ≤ 2^W`) require `R1`
  and `R2` each to own at least one byte in, and be supported within, their
  respective intervals; overlapping owned bytes in one live allocation agree on
  `id` (`id1 == id2`). Plain writes, weakening, `PlainOnly` distribution, atomic
  conversion/operations, and `from_atomic` preserve `id`. Rejoining requires
  **the same** live `id` across parts; neither adjacency nor address reuse after
  free can unify distinct identities. `frame` opens, tracks, and checks `id` (§5.2).
- For `N ≥ 1`, write `s = stride(E)` and `p_k = wrap_W(u(p) + k·s)`.
  `p ↦ [N × E] ? ⊣⊢ ∃ (id : AllocId), Within id p (N·s) (∗_{k=0}^{N-1} (p_k ↦ E ? ∗ Pad_k))`,
  where `Pad_k` owns the `s - size(E)` bytes immediately after element `k`
  as an uninitialized byte array (`emp` for zero bytes), **including** the
  final stride gap. In particular, for `0 < m < N`,
  `p ↦ [N × i8] ? ⊣⊢ ∃ (id : AllocId), Within id p m (p ↦ [m × i8] ?) ∗ Within id (wrap_W(u(p)+m)) (N - m) (wrap_W(u(p)+m) ↦ [(N-m) × i8] ?)`.
  For `S = packed {T0, …, T{k-1}}`, `p ↦ S ? ⊣⊢ p ↦ [size(S) × i8] ?`.
- `p ↦{q} [T] []` is just `⌜u(p) mod align(T) == 0⌝`. For `n = xs.length > 0`,
  write `span(T, n) = (n - 1)·stride(T) + size(T)` and
  `p_m = wrap_W(u(p) + m·stride(T))`; then
  `p ↦{q} [T] xs ⊣⊢ ∃ (id : AllocId), Within id p (span(T, n)) (∗_{k=0}^{n-1} wrap_W(u(p)+k·stride(T)) ↦{q} T xs[k])`.
  A slice owns the elements, not the gaps. `Slice.split(m)` and `Slice.join` are
  built-in `shift` forms (below); the offset, lengths, and `id` are ghost:
  - `shift %s ⇒ %left, %right by Slice.split(m)` requires `0 ≤ m ≤ n`; `auto`
    must statically discharge which of the four regimes below holds at the
    `shift` site (a symbolic index satisfying only `0 ≤ m ≤ n` requires
    branching first):
    - If `n == 0` (`m == 0`): splits `%s : p ↦{q} [T] []` into two copies of
      `p ↦{q} [T] []` (no `Within`).
    - If `0 < m < n`: accepts either packed `p ↦{q} [T] xs` (first opening a
      fresh ghost binder `id : AllocId` in scope, as if preceded by `unpack`) or
      `Within id p (span(T, n)) (p ↦{q} [T] xs)` (keeping `id`), and yields
      `%left : Within id p (span(T, m)) (p ↦{q} [T] xs.slice(0, m))` and
      `%right : Within id p_m (span(T, n - m)) (p_m ↦{q} [T] xs.slice(m, n))`.
    - If `n > 0` and `m == 0`: yields `%left : p ↦{q} [T] []` (no `Within`) and
      `%right` with `%s`'s exact input type.
    - If `n > 0` and `m == n`: yields `%left` with `%s`'s exact input type and
      `%right : p_n ↦{q} [T] []` (no `Within`, where `p_n = wrap_W(u(p)+n·stride(T))`).
  - `shift %left, %right ⇒ %joined by Slice.join` requires matching element type
    `T` and fraction `q` across both halves (`m = xs1.length`, `k = xs2.length`),
    and `auto` must statically discharge which of the three regimes below holds
    at the `shift` site:
    - If `m > 0 ∧ k > 0`: requires
      `%left : Within id p (span(T, m)) (p ↦{q} [T] xs1)` and
      `%right : Within id p_m (span(T, k)) (p_m ↦{q} [T] xs2)` with **matching**
      `id : AllocId`, exact adjacency `p_m == wrap_W(u(p) + m·stride(T))`, and
      `u(p) + span(T, m + k) ≤ 2^W`; preserves `Within id`, yielding
      `%joined : Within id p (span(T, m + k)) (p ↦{q} [T] (xs1 ++ xs2))`
      (dropping `Within id` back to packed `p ↦{q} [T] (xs1 ++ xs2)` uses
      `Within id p n R ⊢ R` via `shift … by frame`).
    - If exactly one half is empty: requires the empty half's base pointer to
      match the join boundary (`p` when `m == 0`; `p_m = wrap_W(u(p) + m·stride(T))`
      when `k == 0`), consumes its `⌜… mod align(T) == 0⌝`, and returns the
      nonempty half with its exact input type.
    - If `m == 0 ∧ k == 0`: requires matching base pointer `p`, consumes both
      `p ↦{q} [T] []`, and yields `p ↦{q} [T] []`.
    Two adjacent independent allocations unpack to distinct existential `id1`,
    `id2` that cannot unify.
- **Unaligned SWAR/SIMD:** `Readable.from_bytes` and `Writable.to_bytes` permit
  `load T, %q, align 1` and `store T %v, %q, align 1` for any byte-packed integer,
  float, or vector `T` (no `fnptr` or `i1`) over `%p ↦{q} [i8] bs` whenever
  `u(%q) = u(%p) + k` and `k + size(T) ≤ bs.length`. Reading requires `q > 0`;
  writing requires `q = 1` on every written byte and must cover any retained
  atomic cell it touches in full, yielding
  `Unread (PlainOnly (%q ↦ [i8] encode_zero(T, %v)))` on the written bytes
  (preserving untouched prefix/suffix slice shares and their `Within` identity);
  `Writable.to_bytes` also writes into `%q ↦ [size(T) × i8] ?` under that
  whole-cell condition, yielding
  `Unread (PlainOnly (%q ↦ [i8] encode_zero(T, %v)))`.

### Plain Accesses and `FrameSlot`

```text
%v = load T, %p [, align A] using %o by pf       ; %o : R borrowed; pf : Readable R %p T A ?v
store T %v, %p [, align A] using %o as %o' by pf ; %o : R → %o' : R'; pf : Writable R %p T A %v R'
%p = alloca T [, align A] as %slot               ; %slot : Unread (PlainOnly (FrameSlot %frame %p T A))
```

`FrameSlot %frame %p T A ⊣⊢ (%p ↦ T ? ∗ SlotAnchor %frame %p T A)`. Every exit
(`ret`, `become`, outer `unwind`) consumes `FrameSlot` for each frame `alloca`
(auto-folded by [04-forms.md](04-forms.md) §4.3). Indirect calls require
`code %f S` from `%f = addr @g as %c`.

### Erased Ghost Instructions

```text
shift %a1, … ⇒ %b1, … by thm       ; thm : R_a1 ∗ … ==∗_{ℰ} R_b1 ∗ … (or built-in frame / Slice.split(m) / Slice.join)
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
  `code f S`, `p ↦ₐ{q, V_hist, B} T H` (and its abbreviated forms), `@V S`,
  `inv N R`, `Seen p s`, `P.State p s`, `Within id p n R` (when `Objective R`),
  and closures under `∗`, `∃`, and `▷`.
- **`Subjective` resources** (`p ↦{q} T v`, `p ↦ T ?`, `PlainOnly R` and
  `Unread R` when `R` owns bytes, `AtomicSlot p T`, `AtomicValue p T v`,
  `StructPad q S p`, `Within id p n R` when `Subjective R`, `block p n A`,
  `AcqReceipt V`, and guarded-field tokens §2.5): depend on the holding thread's
  current view `V_cur`, with:
  - `self_receipt : emp ==∗ AcqReceipt V_cur`,
    `AcqReceipt V1 ∗ AcqReceipt V2 ⊣⊢ AcqReceipt (V1 ⊔ V2)`, and
    `(AcqReceipt V1 ∗ ⌜V1 ⊒ V2⌝) ⊢ AcqReceipt V2` (so `AcqReceipt empty_view()`
    holds unconditionally via `self_receipt`);
  - `freeze_cur : S ==∗ (@V_cur S ∗ AcqReceipt V_cur)`,
    freezing any resource `S` at the executing thread's **actual** current view
    `V_cur` (matching `self_receipt`; a stale lower-bound `AcqReceipt V` with
    `V ⊑ V_cur` does **not** justify freezing `S` at `V`). Immediately after a
    physical step with post-view `V_new`, the thread's actual current view is
    `V_new`, so `freeze_cur` freezes `S` directly into `@V_new S`.

### Operational Atomic Initialization, Modification-Order Histories, and Cumulative Views

Because `lemmyi` ([01-core.md](01-core.md) §1.5, `lemmyi/mem.demand`) keeps
fresh allocations `Plain` until an `atomic.*` instruction executes and tracks a
per-cell modification-order message list `cell.history`,
`p ↦ₐ{q, V_hist, B} T H` (`0 < q ≤ 1`) projects the **entire** history
one-to-one onto `H : List[AtomicEntry[⟦T⟧]]` in timestamp order.
`type AtomicEntry static (A : Type) { val : A, rel : View, rmw_consumed : Bool }`
records the decoded message bytes, a lower bound on its release view,
and `updated_by_rmw`, respectively. The list is nonempty and its last entry
is unconsumed. Write `ts(V,p) = view_ts_of(V,u(p))`;
`ts(H[i].rel,p)` is the exact message timestamp, even after weakening `rel`.

`B` is the join of `view_bump_step(empty_view(), st)` for **all** stamps in
`cell.init_readers` (empty join: `empty_view()`). It is shared by all fractions,
not a receipt. Omitting `B` hides it existentially; one view argument also
means `q = 1`. For `q1 + q2 ≤ 1`:

```text
p ↦ₐ{q1, V1, B} T H ∗ p ↦ₐ{q2, V2, B} T H  ⊣⊢  p ↦ₐ{q1 + q2, V1 ⊔ V2, B} T H
```

Across all live fractions `∑ q_j == 1`, `⨆_j V_j ⊒ atomic_cell_hist_view(cell)`
(`cell.init_readers`, `cell.atomic_readers`, and every message's `rel_view` and
`write_stamp`; `V_hist` weakens **upward only**: `V_hist ⊑ V_hist'`, and each
`H[i].rel` weakens **downward only** while keeping the message timestamp at
`p`: `V_i' ⊑ V_i ∧ ts(V_i', p) == ts(V_i, p)`). Holding full ownership
`p ↦ₐ{V_hist} T H` (`q == 1`) guarantees `V_hist ⊒ atomic_cell_hist_view(cell)`
covering **every** prior atomic write and **every** prior atomic read. There is
**no** erased ghost `to_atomic` shift on `Plain` memory. The first physical
atomic access itself performs any conversion; it needs no prefill.

- **Shape:** `AtomicSlot p T` refines `p ↦ T ?` and `AtomicValue p T v` refines
  `p ↦ T v` by the physical shape checked in `ensure_atomic_cell`: either all
  `size(T)` entries are plain (`PlainOnly`) or one `AtomicHead` at `p` has
  exactly width `size(T)` and matching tails. Formal introduction and
  weakening rules (all one-way):
  `PlainOnly (p ↦ T ?) ⊢ AtomicSlot p T`,
  `PlainOnly (p ↦ T v) ⊢ AtomicValue p T v`,
  `Unread (PlainOnly (p ↦ T ?)) ⊢ Unread (AtomicSlot p T)`,
  `Unread (PlainOnly (p ↦ T v)) ⊢ Unread (AtomicValue p T v)`,
  `Unread (AtomicValue p T v) ⊢ Unread (AtomicSlot p T)`,
  `AtomicValue p T v ⊢ AtomicSlot p T`, `AtomicValue p T v ⊢ p ↦ T v`, and
  `AtomicSlot p T ⊢ p ↦ T ?`. Bare `?` or `p ↦ T v` alone cannot introduce
  either form. `Readable (AtomicValue p T v) p T (align(T)) v` holds (plain
  `load` borrows non-`Unread` `AtomicValue p T v` unchanged, preserving
  exact-width shape after weakening any `Unread` wrapper per §2.2;
  `AtomicSlot p T` is never `Readable`). `frame` distributes `PlainOnly` and
  `Unread` across disjoint arrays, slices, and structs; joining bare
  permissions never introduces `PlainOnly`, `Unread`, or exact-width shape.
- **First access from exclusive plain ownership:** Append
  `using %plain as (%at, %acq)` to the §1.4.4 instruction. Require eligible
  `T`, size alignment, and `%plain` of one of these forms (optionally wrapped
  in `Unread`): `PlainOnly (%p ↦ T v)` or `AtomicValue %p T v` for any atomic
  instruction, or — for **store alone** — `PlainOnly (%p ↦ T ?)` or
  `AtomicSlot %p T`. Consume `%plain`. Operationally, `ensure_atomic_cell`
  converts plain bytes into a singleton `[m₀]` (timestamp above all prior
  lifetimes, release view covering prior writes and retained read
  prerequisites, all plain readers in `cell.init_readers`) or keeps the full
  history of a retained cell. Statically, the pre-step history `H_pre` is:
  - for `PlainOnly (%p ↦ T v)` (or `Unread` thereof): the singleton
    `H_pre = [AtomicEntry { val := v, rel := V_0, rmw_consumed := false }]`
    (with existential `V_0 : View`, `V_new ⊒ V_0`, `ts(V_0, %p) > qts_zero()`);
  - for `PlainOnly (%p ↦ T ?)` (or `Unread` thereof, `atomic.store` only):
    the same singleton `H_pre` with existential `v_0 : ⟦T⟧` as `val`;
  - for `AtomicValue %p T v` (or `Unread` thereof): an existential nonempty
    `H_pre` with `H_pre.last.val == v`, `¬H_pre.last.rmw_consumed`, and
    `V_new ⊒ H_pre.last.rel`;
  - for `AtomicSlot %p T` (or `Unread` thereof, `atomic.store` only): an
    existential nonempty `H_pre` with `¬H_pre.last.rmw_consumed` and
    `V_new ⊒ H_pre.last.rel`.
  In every case `H_pre.last` is unconsumed and the only eligible read or store
  predecessor: either it is the sole entry or plain ownership already covers
  its timestamp.
- **Result in the same step:** Apply the ordinary rules below (including all
  post-view and timestamp guarantees) directly to `H_pre`:
  - `atomic.load` returns `v` and mismatching `cmpxchg` returns `(v, 0)`,
    both with `H' == H_pre` and recording the reader;
  - `atomic.store` appends without consuming `H_pre.last`, yielding
    `H' == H_pre ++ [e_new]` with `ts(e_new.rel, %p) > ts(H_pre.last.rel, %p)`;
  - `atomic.rmw` and matching `cmpxchg` return `v` or `(v, 1)`, consume
    `H_pre.last`, and append with the ordinary release sequence, yielding
    `H' == H_pre.slice(0, H_pre.length - 1) ++ [{ H_pre.last with rmw_consumed := true }, e_new]`.
  When `%plain` is wrapped in `Unread`, `cell.init_readers == []`, so `%at`
  carries `%p ↦ₐ{1, V_new, empty_view()} T H'` (trivial `B == empty_view()`,
  needing no cross-thread synchronization with the initializer, under any
  existential `v_0`/`V_0`/`H_pre` above and their pure facts); otherwise `%at`
  carries `∃ (B : View), (%p ↦ₐ{1, V_new, B} T H' ∗ ⌜V_new ⊒ B⌝)` likewise.
  An enclosing `Within id %p (size(T))` wraps `%p ↦ₐ{1, V_new, …} T H'` inside
  those existentials (equivalent to wrapping the existential by §2.2
  `Within`/`∃` distribution).
  In all cases `%acq : AcqReceipt V_new` holds by `self_receipt`: the executing
  thread's post-view covers the old prerequisites, `B` and this step. This does
  not strengthen the ordering. Neither `?` nor a release store hides `m₀`
  from another thread; the caller's receipt does not travel with the cell.
- **De-atomizing (`from_atomic`):** Ghost shift
  `(%p ↦ₐ{1, V_hist, B} T H ∗ AcqReceipt V_acq ∗ ⌜V_acq ⊒ V_hist⌝) ==∗ (if B == empty_view() then Unread (AtomicValue %p T H.last.val) else AtomicValue %p T H.last.val)`
  requires **full** atomic ownership (`q == 1`, so all reader fractions have
  recombined their `atomic.load` views into `V_hist`) and `AcqReceipt V_acq`
  covering `V_hist ⊒ atomic_cell_hist_view(cell)` (authorizing both plain `load`
  of `H.last.val` and whole-cell plain `store` / `unmap` in `lemmyi/mem.demand`
  without data race; weakening `Unread` yields `AtomicValue %p T H.last.val`
  when `B` is omitted). It preserves any enclosing `Within id %p (size(T))`,
  retains exact-width shape (`AtomicValue %p T H.last.val`, weakening to
  `AtomicSlot %p T`, `%p ↦ T H.last.val`, or `%p ↦ T ?`, never producing
  `PlainOnly`), and changes no physical bytes or messages. While
  the cell remains installed, plain ownership requires the view to cover
  `atomic_cell_atomic_view(cell)` for reads. Full ownership also covers
  `init_readers` (including subsequent plain reads); writes must cover the
  entire cell, as in `check_plain_write_range`.
  A same-cell initializing store after weakening to `AtomicSlot %p T` therefore
  appends to the retained history, with the current `B`; weakening further to
  bare `%p ↦ T H.last.val` or `%p ↦ T ?` discards exact-width shape and rejects
  atomic reinitialization until a whole-cell plain overwrite restores
  `PlainOnly`. A plain write requires whole-cell permission. Even a short `"read"`
  retires a touched cell in full, preserving its unwritten suffix and access
  obligations (§1.6).

Before an atomic store or RMW, the executing thread must cover `B`, e.g. by
`AcqReceipt V` with `V ⊒ B`. The same precondition applies to `cmpxchg` if
any permitted initial selection matches the expected bytes, **before** any
exclusive reselection or acquire effect. A provable mismatch needs no such
receipt. Conversion from plain bytes already requires coverage of their
writes and, for a write, readers. With no plain readers (`Unread` before
conversion), `B == empty_view()` is trivial (`AcqReceipt empty_view()` holds
unconditionally via `self_receipt`); covering `V_hist` is not required for an
ordinary atomic write.

### Namespace Masks, Single-Step `open`, `▷`, and `@V` Freeze/Thaw

`inv.alloc N %o as %i` **requires `Objective R`**. Opening `%i : inv N R`
(`open_stmt = "open" ssa_name "as" ssa_name "{" fn_stmt* "}" "close" ssa_name`)
obeys the following rules:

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
   - All operations below preserve `B`. A receipt gives a **lower** bound:
     `ts(V_a,p) ≥ ts(H[j].rel,p)` with `AcqReceipt V_a` excludes `i < j` for
     reads and store predecessors. Selection exists in reachable states by
     [§1.5](01-core.md): all timestamps in thread, fence, SC and message
     views are bounded by the maximum issued at that address. Conversion
     exceeds it, insertions never decrease it, and joins preserve the bound.
     The last entry of an installed cell therefore meets even the SC lower
     bound and is unconsumed. This upper bound is not derived from a receipt.
   - `atomic.load ord T, %p` on `%p ↦ₐ{q, V_old, B} T H` (`q > 0`) selects `i < H.length`,
     returns `%r == H[i].val`, leaves `H` unchanged while **advancing**
     cumulative history to `%p ↦ₐ{q, V_old ⊔ V_read, B} T H`, and yields
     `AcqReceipt V_read` at the executing thread's post-view `V_read` with
     `⌜ts(V_read, %p) ≥ ts(H[i].rel, %p)⌝` (and **`⌜V_read ⊒ H[i].rel⌝`** when
     `ord ∈ {acquire, seq_cst}`).
   - `atomic.store ord T %v, %p` requires full ownership and inserts
     `e_new = AtomicEntry { val := %v, rel := V_rel, rmw_consumed := false }`
     immediately after a permitted `i` with `¬H[i].rmw_consumed`. Seeing the
     last timestamp forces append regardless of `atomic_store_back`. The
     store updates cumulative history to `V_old ⊔ V_new` and yields
     `AcqReceipt V_new` at the executing thread's post-view `V_new` (so
     `freeze_cur` can freeze `%s : S` into `@V_new S` on **any** ordering).
     For `release`/`seq_cst`, `V_rel == V_new` publishes `V_new` to acquiring
     readers; for `relaxed`, `V_rel` is the thread's `rel_fence_view`
     (`rel_fence_view ⊑ V_cur ⊑ V_new` is a thread-view invariant) advanced at
     `%p` to the new timestamp (freezing at `V_new` still holds locally via
     `freeze_cur`, without publishing `V_new` through the relaxed message).
     Hence **`⌜V_new ⊒ V_rel ∧ ts(V_new, %p) == ts(V_rel, %p)⌝`** holds for
     **every** ordering.
   - `atomic.rmw` and **succeeding** `atomic.cmpxchg` require full `q == 1`
     (`%p ↦ₐ{1, V_old, B} T H`), select `i < H.length` with `¬H[i].rmw_consumed`
     (and `H[i].val == %exp` for succeeding `cmpxchg`), mark
     `H[i].rmw_consumed := true` and insert
     `AtomicEntry { val := v_new, rel := V_rel', rmw_consumed := false }` at
     `i + 1`, yield `AcqReceipt V_new`, and continue the release sequence.
     `V_rel'` joins `H[i].rel` with `V_new` for `release`/`acq_rel`/`seq_cst`
     (otherwise with `rel_fence_view ⊑ V_cur ⊑ V_new`), then advances `%p` to
     the new timestamp (`freeze_cur` still allows freezing `%s : S` at `V_new`
     locally). Thus **`⌜ts(V_new, %p) == ts(V_rel', %p) ∧ V_rel' ⊒ H[i].rel⌝`**
     holds for **every** ordering; **`⌜V_new ⊒ V_rel' ∧ V_new ⊒ H[i].rel⌝`**
     holds for **`acquire`/`acq_rel`/`seq_cst`** (enabling `@Lock.acquire` under
     `acquire` CAS to establish `AcqReceipt H'.last.rel` without strengthening
     to `acq_rel`); and **`⌜V_rel' ⊒ V_new⌝`** holds for
     **`release`/`acq_rel`/`seq_cst`** (publishing `V_new` to acquiring
     readers). On `relaxed`/`release`, propagating `H[i].rel` into `V_rel'`
     does not itself acquire `H[i].rel` into `V_new`. Both operations update
     cumulative history to `V_old ⊔ V_new`. **Failing** `atomic.cmpxchg` updates
     views, receipt (`AcqReceipt V_read`), and cumulative history
     (`V_old ⊔ V_read`) as `atomic.load` with `ord_f`; the allocation must still
     be writable and the pre-selection rule for `B` above still applies.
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
place Lock (%p : ptr) (R : Res) (V0 : View) : shared {
  layout { state : i32, .. }
  states (n : Nat) preordered by (fun (a, b) ⇒ a ≤ b)

  demand fn @Lock.acquire(%p : ptr)
    lin borrow (%pl : Lock %p R V0, %ready : AcqReceipt V0)
    → ret(%ok : i1)
    commits (fun (n : Nat) ⇒ (n, true))
    give    emp
    take    (if %ok == 1 then R ∗ Held %p else emp)

  demand fn @Lock.release(%p : ptr)
    lin borrow (%pl : Lock %p R V0, %ready : AcqReceipt V0)
    → ret()
    commits (fun (n : Nat) ⇒ (n + 1, true))
    give    R ∗ Held %p
    take    emp
}

resource Held(%p : ptr) ghost (γ_h : GhostName) :=
  ∃ (V_h : View), own γ_h (Excl V_h) ∗ AcqReceipt V_h
  sealed to @Lock.acquire, @Lock.release

impl place Lock (%p : ptr) (R : Res) (V0 : View) {
  layout { state : i32 }
  ghost  (γ : GhostName, γ_h : GhostName)
  repr := (∃ (n : Nat, H : List[AtomicEntry[BitVec[32]]], V_hist : View, B : View, k : Nat),
    Lock.State %p n ∗ (field_addr(Lock, %p, .state) ↦ₐ{1, V_hist, B} i32 H) ∗ own γ (Auth n)
    ∗ ⌜V0 ⊒ B ∧ k < H.length ∧ ts(H[k].rel, %p) == ts(V0, %p) ∧ H[k].val == 0⌝
    ∗ ⌜∀ (i : Nat), k ≤ i ∧ i + 1 < H.length → H[i].val == 1 ∨ H[i].rmw_consumed⌝
    ∗ (if H.last.val == 0
       then @(if k + 1 == H.length then V0 else H.last.rel) (R ∗ own γ_h (Excl H.last.rel))
       else ⌜H.last.val == 1⌝ ∗ own γ_h (AuthView H.last.rel)))
}
```

Initialize the sole field (offset zero) with **one** atomic store of `0`.
`V0` is its post-view. At this actual post-view `freeze_cur` (§2.4) freezes
`R ∗ own γ_h (Excl H.last.rel)` into `@V0 …` for `inv.alloc Lock.ns`; this
does not publish `V0` through the relaxed store. Clients establish `AcqReceipt V0` before acquisition,
for example by spawning after initialization or acquiring a published handle.
The implementation discharges CAS selection from the §2.4 bound; clients
need no upper-bound proof over the private history.
The timestamp identifies entry `k` even if earlier bytes also decode to zero.
Only the suffix from `k` satisfies the protocol. A successful acquire CAS
consumes an unconsumed zero there, necessarily the last entry; the first such
acquisition thaws `R` using `V0`, later ones using the releasing store's view.

### Required ownership checks

| Case | Required result |
|---|---|
| Fresh `i32` of four `0x42` bytes, relaxed atomic store of 7, then another thread's relaxed load before any further write | With no prior view at that address, `read_back = 1` reads `0x42424242`. With the store's receipt only 7 is eligible. |
| Plain `i32` holding 19, first relaxed load, exchange with 7, or CAS to 7 | Each returns 19. Load and mismatching CAS retain `[19]`; exchange and matching CAS give `[19 (consumed), 7]`. Reject all three operations on `AtomicSlot` alone. Check actual exchange erasure (§7.1). |
| Two zeroed `i32` cells, each thread stores 1 to one then loads the other, all relaxed | Both loads may read 0, whether the initial zeros came from globals or plain stores before spawning. |
| `from_atomic`, weaken to `AtomicSlot`, reinitialize without a plain write (and reject after weakening to bare `?`) | Preserve the old messages and append one for `AtomicSlot`; repeated values do not identify the initialization. Reject atomic reinitialization from bare `?` without a plain overwrite. |
| Plain reader stamp on the last byte only, covered by the initializer | A second thread lacking that stamp cannot store, RMW or attempt a matching CAS. Covering it suffices for this check; a guaranteed mismatching CAS needs no reader receipt. |
| Old zero before lock initialization, fresh address | Reject acquire without the initialization receipt; with it and a selectable history use only the suffix. |
| Reuse after two atomic stores at timestamps 2 and 3; another thread initializes zero over zero | New timestamps are 4 and 5. An SC load with old SC timestamp 3 can select 5, and a client covering `V0` can CAS only the new zero. |
| Split `[2 × i32]`, initialize one element atomically, `from_atomic`, weaken | Retain the allocation witness, rejoin and fold the slot. |
| Four aligned bytes with an installed `i8` cell at byte zero | Reject `i32` atomic initialization despite full byte permission. Accept an `i32` plain overwrite or same-width `i8` reinitialization with the requisite view. |
| Two `i32` elements over a retained `i64` | Reject the slice premise of §5.6: a store to either element would cut the cell. Accept two distinct covered `i32` cells. |
| Two half-owned bytes | Accept an align-1 `i16` read, reject the corresponding write until full shares recombine. |
| Split a stack array of two `⟨3 × i32⟩`, initialize one element, weaken and return | Rejoin all 32 bytes, including both four-byte gaps, and fold `FrameSlot`. Also rejoin a packed struct initialized via byte subranges. |
| Fractional slice with two elements | Split and rejoin with the same allocation witness; require full permission before a write. An empty endpoint needs no witness. |
| Adjacent four-byte allocations at 4096 and 4100, or a freed and reused address | Reject the eight-byte join across allocations and any join relying on the old witness. |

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
