# 5. Proofs, Evidence Ladder, and the CIC Kernel

Lemmy weaves formal verification directly through low-level SSA, high-level
shells, and demand files without external prover subprocesses. Surface
specifications, refinement types, separation-logic steps, and `form` tactics
elaborate into a standalone, DAG-shared **Calculus of Inductive Constructions
(Lean 4 CIC)** proof artifact checked by an embedded kernel checker (`lemmyk`).
Authors write proofs and tactics in Lemmy. The kernel format does not require
Lean source, a Lean installation, or an external prover in the build.
Specialization uses this same proof path and evidence store.

---

## 5.1 The Pure Stratum and Surface Proof Syntax

Pure declarations elaborate to total CIC terms. Capability-parameterized
sketches elaborate with explicit abstract-machine models or pure handlers
([03-generics-and-effects.md](03-generics-and-effects.md) §3.1); proof checking
performs no ambient runtime effects. Executable uses of sketches lower through
the shell or specialization machinery:

```text
def wsum(xs : List[BitVec[64]]) → BitVec[64] {
  match xs {
    []        ⇒ 0
    head :: t ⇒ head + wsum(t)
  }
}

theorem wsum_append(a : List[BitVec[64]], b : List[BitVec[64]])
  : wsum(a ++ b) == wsum(a) + wsum(b)
by {
  induction a {
    []      ⇒ { simp [wsum] }
    x :: xs ⇒ { simp [wsum, ih, BitVec.add_assoc] }
  }
}
```

- **Grammar of pure declarations and expressions** (normative machine-checked
  productions in `lemmyi/grammar.demand`; `block` and `let` statements are shared
  with [06-demands-and-shells.md](06-demands-and-shells.md) §6.3):

```text
type_decl    = ["packed"] "type" ident static_params "{" field_decl* ["where" term] "}"
field_decl   = ident ":" term [align_attr]
enum_decl    = "enum" ident static_params "{" variant_decl* "}"
variant_decl = ident ["(" [param_list] ")"] ["where" term]
def_decl     = ["opaque"] "def" path static_params "(" [param_list] ")" "→" term ["/" row]
               ["requires" term] ["ensures" term] ["decreases" term] block
thm_decl     = "theorem" path static_params ["(" [param_list] ")"] ":" term "by" proof
param_list   = pure_param ("," pure_param)*
pure_param   = ["mut"] (ident | sym_name | ssa_name) ":" term
fun_param    = ident [":" term]

pure_expr    = "if" term "then" term "else" term
             | "match" term "{" (pat ("|" pat)* "⇒" (block | term))+ "}"
             | "fun" "(" [fun_param ("," fun_param)*] ")" "⇒" term
             | path "{" [field_init ("," field_init)*] "}"      ; record construction
             | "{" term "with" field_init ("," field_init)* "}" ; functional record update
             | "(" [term ("," term)*] ")"                       ; Unit () or tuple (a, b)
             | "[" [term ("," term)*] "]"                       ; List literal
field_init   = ident ":=" term
```

- **Record initializers:** Record construction and functional record update
  evaluate their `field_init` terms left to right as written, an update's base
  (the term before `with`) first. Elaboration rejects either if two of its
  `field_init`s have the same `ident`.
- **Types, blocks, and refinements:** Pure types include `Prop`, universes `Type u`,
  `Unit`, `Nat`, `Int`, `Rat` (exact rationals `num / den`, `den > 0`), `Bool`,
  `Symbol`, `String`, `Bytes`, `BitVec[N]`, `Frac`, `View`, `Mask`, `Res`,
  `Option[T]`, `Result[T, E]`, `List[T]`, `Map[K, V]`, `Set[T]`, inductive
  `enum`s, record `type`s (`packed type` lowers to `packed { … }`), parameterized
  applications `F[A, …]`, functions `(x : A) → B`, and subset refinements
  `{ x : T | P }` (`T where P(it)`). In pure specifications and `where` clauses,
  machine integer types `i8..i128` and `iptr` compare by signed value (`s(x)`),
  while `BitVec[N]` uses unsigned `<, ≤, >, ≥` (`u(a) ≤ u(b)`) unless
  `BitVec.slt` / `BitVec.sle` is named. Every `def` body is a `block`
  ([06-demands-and-shells.md](06-demands-and-shells.md) §6.3): when the return
  type is not `Unit`, the final value expression of the block (if not already a
  `return expr` statement) supplies the return value (`{ let x = 1 \n x + 1 }`
  returns `2`); when the return type is `Unit`, statements execute and return `()`.
- **Termination:** Recursive pure `def`s check via structural decrease or a
  well-founded `decreases m` clause elaborating to `WellFounded.fix` in CIC
  using the standard erased `WellFounded` class:

  ```text
  class WellFounded static (T : Type u) {
    lt : T → T → Prop
    wf : WellFoundedRel[T](lt)
  }
  ```

  Canonical built-in `WellFounded[T]` instances cover `Nat` (`<`), `BitVec[N]`
  (unsigned `<`), machine integers `i8..i128` and `iptr` (signed `<`), `String`
  and `Bytes` (byte length `<`), every inductive `enum` `E` (including
  `List[A]`, `Option[A]`, `Result[T, E]`, and every user-defined `enum`), and
  tuples `(T1 × … × Tk)` (`k ≥ 2`, using the left-to-right lexicographic
  product of component `WellFounded[Ti]` instances:
  `(a1, a2) < (b1, b2) ↔ a1 < b1 ∨ (a1 == b1 ∧ a2 < b2)`). For an inductive
  `enum` `E`, canonical `WellFounded[E[P_1, …, P_m]]` uses the transitive
  closure of the immediate structural subterm relation `<₁`, defined over `E`'s
  declared constructor field types with static parameters `P_1, …, P_m` held
  abstract: `x <₁ C(a_1 : U_1, …, a_n : U_n)` iff `Occurs(U_i, a_i, x)` holds
  for some field `i`, where (reducing `U` to WHNF) `Occurs(U, v, x)` is the
  least relation such that (a) for `U = E[P_1, …, P_m]`, `x == v`; (b) for
  `U = { z : W | P }` with underlying value `w : W`, `Occurs(W, w, x)`; (c) for `U = (z : A) → B(z)` with `E`
  not occurring in `A` (directly or through type definitions),
  `∃ z, Occurs(B(z), v z, x)`; (d) for `U` a tuple, record `type`, or inductive
  `enum` other than `E`, `v` is a constructor/record value
  `K(b_1 : W_1, …, b_k : W_k)` and `Occurs(W_j, b_j, x)` holds for some field
  `j`; and `False` otherwise (covering direct fields, higher-order fields
  `f z`, and nested occurrences such as `x ∈ elems → x < Val.Agg(elems)` and
  `f ∈ fs → f.ty < CoreType.Struct(fs)` without inspecting abstract parameters
  like `A` in `WellFounded[List[A]]`). The canonical parametric tuple instance
  reserves all `(T1 × … × Tk)` (`k ≥ 2`) heads under
  [03-generics-and-effects.md](03-generics-and-effects.md) §3.1 global
  coherence (even when some component `Ti` lacks an instance); any type whose
  head has no canonical `WellFounded` instance (such as `Int`, `Rat`, `Bool`,
  `i1`, `Map`, `Set`, or a user-defined record `type`) may be given a single
  globally coherent `instance WellFounded[T] { lt := …, wf := … }` (custom
  orders on canonical heads, including tuples, supply component instances or
  wrap the type in a user `type`).
- **Permitted kernel axioms vs. foreign `extern "C"` axioms:**
  - A proof counts as `proved` when its CIC kernel term uses no axiom outside
    `{propext, Classical.choice, Quot.sound}`.
  - Core IR's built-in host primitives ([01-core.md](01-core.md) §1.6: `"read"`,
    `"write"`, `"open"`, `"close"`, `"map"`, `"unmap"`, `"clock_ns"`, `"exit"`)
    and hardware instructions (`fhw.*`, `fhw.fast.*`, `arch.*`, `thread.*`) are
    defined directly in `lemmyi.step` (§1.5–§1.6), so `tcb handler`s proved
    against `lemmyi.step`'s rules require **no** extra axioms and achieve
    `proved` (`grounded`) status while still appearing in the TCB Audit Manifest
    ([03-generics-and-effects.md](03-generics-and-effects.md) §3.4)!
  - User-declared `axiom`s and unverified foreign `extern "C"` contracts
    classify every statement depending on them at tier `sorry` (assumed).

---

## 5.2 Deterministic Automation Floor (`auto`)

Every obligation without an explicit `by`, `⚠️`, or `🎲` clause runs `auto` in
fixed order under a deterministic `2^20`-step budget:

1. **Context lookup:** exact match or reflexivity against in-scope `ghost`
   parameters, `requires`, prior `have`/`assert` facts, callee `ensures`,
   transparent SSA definitions, and dominated `br`/`switch` conditions.
2. **Normalization and congruence closure (`simp`):** beta/iota reduction,
   non-`opaque` `def` unfolding, propositional simplification, and equality
   congruence closure.
3. **Linear integer arithmetic (`omega`):** certified Presburger decision over
   `Nat`, `Int`, list/slice lengths (`0 ≤ xs.length`), bit-vector range bounds
   (`0 ≤ u(%x) < 2^N`, `-2^(N-1) ≤ s(%x) < 2^(N-1)`), Euclidean `div`/`mod` by
   a positive integer constant `c > 0`
   (`a == (a / c) * c + (a mod c) ∧ 0 ≤ a mod c < c`; zero, negative, or
   non-constant divisors are outside Stage 3), and alignment congruence
   `(p + i * s) mod A == 0` for positive integer constant `A > 0` and integer
   constant stride `s` (or an in-scope multiple `s mod A == 0`).
4. **Certified bit-blasting (`bv_decide`):** SAT/reflection proof certificates
   over concrete-width `BitVec[N]` arithmetic, `.ovf`/`.exact` conditions,
   `bitpack`/`bitunpack`, bitwise ops, shifts, and `icmp`.
5. **Resource class synthesis (`frame`):** type-class search over `Readable`,
   `Writable`, `Objective`, `Affine`, and `Persistent` with structural
   separating-conjunction framing — including array and slice split/recombine
   with the erased `Within id p n R` (`id : AllocId`) witness,
   `List.slice` concatenation and full-range simplification
   (`xs.slice(i, m) ++ xs.slice(m, j) == xs.slice(i, j)` for
   `i ≤ m ≤ j ≤ xs.length` and `xs.slice(0, xs.length) == xs`),
   `PlainOnly`/`Unread` distribution and weakening, `AtomicSlot`/`AtomicValue` introduction,
   non-packed struct field split/recombine via
   `StructPad q S p` ([02-provenance-and-places.md](02-provenance-and-places.md)
   §2.2), opening LHS existential binders (dropping unused `Affine` conjuncts
   under them), packing RHS existential indices determined by the matched
   resources, fractional arithmetic (`q1 + q2`), and `FrameSlot` folding. Stages 1–4
   discharge bounds and address side conditions, not allocation identity.

Every `auto` derivation emits a full CIC kernel proof artifact stored in
`.lemmy/evidence/` ([08-codebase-and-bootstrap.md](08-codebase-and-bootstrap.md) §8.2)
and checked by `lemmyk`. Unclosed goals reject checking immediately.

---

## 5.3 Statements, Inline Proofs, and Out-of-Line Proofs

Each proof obligation at a site (excluding `⚠️`, §5.4) closes universally over
its free typed context to form `∀ ctx, hyps → Goal`, identified by the content
hash of its elaborated CIC proposition (**statement hash**). Function bodies
store statement hashes rather than proof terms, so inline proofs (`by term`,
`by { … }`) and out-of-line proofs (`proof @fn_name[args] { … }` for a
specialization, `proof @fn_name { … }`, `proof thm by { … }`,
`lemmy prove <stmt-hash> <file>`) never change code identity or interface hashes.

---

## 5.4 Weak Evidence (`⚠️`, `🎲`, `⚠️🎲`, `sorry`) and the Evidence Ladder

### 1. `⚠️` — Per-Site Runtime Check

`%r = udiv %a, %b ⚠️` (or `assert P ⚠️` in a shell) evaluates a reflectable
condition (decidable boolean formula over runtime values in scope, yielding a
pure allocation-free `%ok : i1` and a kernel proof `%ok == 1 ↔ P`; forbidden on
`theorem`s, erased `ghost` variables, `Res`, or unbounded quantifiers). It emits
`br %ok, cont_blk, fail_blk` (`fail_blk` executes `trap`, or `Abort.abort` in
shells handling `Abort`; `cont_blk` binds `%ok_true : %ok == 1`). `⚠️` raises
**no** statement in the store and increments the function's checked-site count.

### 2. `🎲` — Deterministic Checked-In Property Testing

`%i1 = add.nuw %i, 1 🎲` or `needs 🎲(samples := N, seed := S, gen := G)` tests
`∀ (ctx : CtxTuple), hyps(ctx) → P(ctx)` over decidable executable `hyps` and `P`:

- **Defaults & custom generator soundness:** `samples := 1024` (`N ≥ 1`);
  `seed := 0x4C454D4D595F3031 ⊕ low64(stmt_hash)`; `gen := Arbitrary`
  (`BitVec[64] → CtxTuple`). Custom `gen := G` (`G : BitVec[64] → CtxTuple`)
  incurs a mandatory `proved` obligation `∀ (r : BitVec[64]), hyps(G(r))`.
- **Synchronous check/commit procedure:** Draws `x = gen(splitmix64(seed, k))`
  for `k = 0 … 16 · N - 1`:
  1. If `hyps(x) = true` and `P(x) = false`, checking **fails immediately** (and
     marks any stored statement `refuted` with a `Bug` object `(stmt_hash, site, x)`).
  2. As soon as `valid_samples = N` inputs pass `hyps` and `P`, stores the
     **Fuzz Evidence Record** `(stmt_hash, gen_hash, seed, N, draws_used)`.
  3. If `16 · N` draws end with `valid_samples < N`, checking **fails
     immediately** with `unreachable-generator`.

### 3. `⚠️🎲`, 4. `sorry("reason")`, and Proof Holes (`?_` / `?name`)

`⚠️🎲` keeps the runtime `⚠️` branch in executable code (never elided on the
strength of `🎲` under any `--facts` setting) while raising and fuzzing the
statement that it never fires. `sorry("reason")` assumes a statement — or closes
a single subgoal inside a `by { … }` tactic block — with a mandatory non-empty
prose reason. Inside `by { … }`, `sorry("reason")` leaves sibling branches to
finish checking normally and marks the enclosing statement `sorry`, recording
all `sorry` reasons from that proof block.

Inside `by` and `proof` bodies (`by { … }`, single-step `by ?_` / `by ?name`,
`proof … { … }`, or any tactic subterm position such as `exact ?_` or `use ?_`),
`?_` (anonymous hole) and every `?name` are unconditionally **independent
non-aborting authoring holes** (disjoint from `using`/signature `?ident`
witness slots outside `by`/`proof` bodies, [SPEC.md](../SPEC.md) §2.3 item 4).
Each occurrence allocates a fresh opaque non-unifying metavariable of its
expected CIC type `T : Sort u` (supporting both `Prop` proof goals and
non-`Prop` witness goals like `use ?_`; repeating `?name` in sibling branches
reports distinct labeled holes rather than unifying them). Checking continues
across sibling branches, reports every remaining hole's source span, optional
label, and goal state (`ctx`, `hyps`, `lin`, `target`), and always **fails** —
holes are never stored as `sorry` evidence.

### Ordering, Policy Flags, and Recursive `grounded`

Stored statement states: `refuted < unimplemented < sorry < 🎲 < proved`. Across
a function's transitive call and proof graph:

```text
refuted  <  unimplemented  <  sorry  <  ⚠️  <  ⚠️🎲  <  🎲  <  proved
```

- `lemmy build` and `lower` unconditionally refuse any target reaching `refuted`
  or an `unimplemented` executable/type/bundle demand.
- `--deny <list>` accepts `{unimplemented, sorry, checked, trap, fuzzed}`, where
  `checked` blocks `⚠️` and `⚠️🎲`, `trap` blocks explicit `trap` terminators as
  well as `⚠️`/`⚠️🎲`, and `fuzzed` blocks `🎲` and `⚠️🎲`.
- **Recursive `grounded`:** A statement or site proof `S` is **grounded** iff
  `S` is `proved` (`lemmyk`-verified with only `{propext, Classical.choice, Quot.sound}`)
  **and** every `theorem`, auxiliary statement, dominating `ghost` block/call
  argument, callee `ensures`, and capability contract referenced anywhere in
  `S`'s kernel proof term is **grounded**.

---

## 5.5 Separation-Logic Adequacy Demand, `LMEV v1`, and `lemmyk`

The standard proof library declares a weakest-precondition logic (`wp`) over
`lemmyi.step` ([01-core.md](01-core.md) §1.5) together with a required root
specification demand (`demand wp_adequacy(f, args) ∀ f, args`), requiring
`lemmyk`-verified proof that any `.core` function satisfying its signature's
`wp` triple (relativized to hypotheses for any non-`proved` statements at their
sites) never enters `Stuck` and satisfies its postcondition telescope on `ret`.

### `LMEV v1` Binary Evidence Format

Every `.lemmy/evidence/<hash>` artifact uses the little-endian `LMEV v1` binary
format checked by `lemmyk`. It begins with an 8-byte header: ASCII magic
`"LMEV"` (`4C 4D 45 56`), `version : u8 = 1`, `kind : u8` (`1` = CIC proof DAG,
`2` = Fuzz Evidence Record), and reserved `flags : u16 = 0`. No trailing bytes
are permitted.

- **Fuzz Evidence Record (`kind = 2`, exact length 96 bytes):** header (8 B),
  `stmt_hash` (32 B), `gen_hash` (32 B; default `Arbitrary` hash is
  `SHA-256("lemmy.gen.Arbitrary.v1")`), `seed : u64`, `samples : u64`
  (`1 ≤ samples ≤ 2^60 - 1`), and `draws_used : u64`
  (`samples ≤ draws_used ≤ 16 · samples`).
- **CIC Proof DAG (`kind = 1`):** four consecutive tables followed by a 40-byte
  footer, where `str(s) = u32(utf8_len) || utf8_bytes`, `vec(u32) = u32(n) || u32[n]`,
  boolean flags are `u8 ∈ {0, 1}`, and every level/expression table is strictly
  topological (every child index `<` its node index):
  1. **Strings:** `u32 count`, then `count` `str(s)` entries.
  2. **Levels:** `u32 count`, then tagged nodes: `0` (`Zero`), `1 u32(a)`
     (`Succ`), `2 u32(a) u32(b)` (`Max`), `3 u32(a) u32(b)` (`IMax`),
     `4 u32(name_str)` (`Param`, non-empty name).
  3. **Expressions:** `u32 count`, then tagged nodes: `0 u32(idx)` (`BVar`),
     `1 u32(id)` (`FVar`), `2 u32(lvl)` (`Sort`), `3 u32(name) vec(lvl)`
     (`Const`), `4 u32(fn) u32(arg)` (`App`), `5 u32(name) u8(bi) u32(ty) u32(body)`
     (`Lam`), `6 u32(name) u8(bi) u32(ty) u32(body)` (`ForallE`),
     `7 u32(name) u32(ty) u32(val) u32(body)` (`LetE`),
     `8 u32(n) u8[n]` (`LitNat`, canonical base-256 little-endian: `0` uses
     `n = 0`; `n > 0` requires `u8[n - 1] ≠ 0`), `9 u32(str_idx)` (`LitStr`),
     `10 u32(type_name) u32(idx) u32(struct_expr)` (`Proj`), with binder info
     `bi ∈ {0=Default, 1=Implicit, 2=StrictImplicit, 3=InstImplicit}`.
  4. **Declarations:** `u32 count`, each starting with
     `u8(tag) u32(name) vec(lparam_str) u32(ty)` (non-empty unique `name`,
     distinct non-empty `lparams`): `0 … u8(is_unsafe)` (`Axiom`),
     `1 … u32(val) u8(red) u32(height)` (`Definition`,
     `red ∈ {0=Opaque, 1=Regular, 2=Abbrev}`), `2 … u32(val)` (`Theorem`,
     type in `Sort 0`), `3 … u32(np) u32(ni) vec(ctor_str) u8(is_rec) u8(is_unsafe)`
     (`Inductive`, immediately followed by its `Constructor`s in `ctor_idx`
     order with no interleaved declarations),
     `4 … u32(induct_str) u32(ctor_idx) u32(np) u32(nf)` (`Constructor`),
     `5 … u32(induct_str) u32(np) u32(ni) u32(nm) u32(nmin) u8(k_flag) u8(is_unsafe) u32(nr) (u32(ctor_str) u32(nf) u32(rhs))[nr]`
     (`Recursor`), `6 … u8(qk)` (`QuotInfo`, `qk ∈ {0=Quot, 1=Quot.mk, 2=Quot.lift, 3=Quot.ind}`).
  5. **Goal footer:** `u32(target_decl_str)`, `u32(stmt_expr_id)`, and
     `stmt_hash` (32 B).
- **Canonical `stmt_hash` (`LMSTMTv1`):** Using `target_decl`'s `lparams`,
  `stmt_hash = SHA-256("LMSTMTv1" || u32(lparams.length) || H_e(stmt_expr))`.
  Levels in the DAG table are normalized bottom-up in index order without
  commuting `Max` operands. Define `nz(Zero) = nz(Param _) = false`,
  `nz(Succ _) = true`, `nz(Max(a, b)) = nz(a) ∨ nz(b)`, `nz(IMax(_, b)) = nz(b)`.
  `norm_max(a, b)` peels `k` common outer `Succ` layers while `a ≠ b` and both
  are `Succ`, picks `base = a` if `a == b`, else `b` if `a = Zero`, else `a` if
  `b = Zero`, else `Max(a, b)`, and re-wraps `k` `Succ` layers.
  `norm_imax(a, b)` dispatches on normalized `b` in strict order:
  1. `b = Zero` → `Zero`;
  2. `b = Max(b1, b2)` → `norm_max(a, b)` if `nz(b)`, else
     `norm_max(norm_imax(a, b1), norm_imax(a, b2))`;
  3. `b = IMax(b1, b2)` → `norm_max(a, b)` if `nz(b)`, else
     `norm_max(norm_imax(a, b2), norm_imax(b1, b2))`;
  4. otherwise (`Param` or `Succ`) → `norm_max(a, b)` if `nz(b)`, else `b` if
     `a = Zero`, else `a` if `a == b`, else `IMax(a, b)`.
  Normalized levels hash via SHA-256 of:
  `"LML0"` (`Zero`), `"LML1" || H_l(a)` (`Succ`), `"LML2" || H_l(a) || H_l(b)`
  (`Max`), `"LML3" || H_l(a) || H_l(b)` (`IMax`), `"LML4" || u32(k)` (`Param` at
  0-based index `k` in `lparams`), `"LML5" || str(p)` (other `Param`).
  Expressions hash via SHA-256 of:
  `"LME0" || u32(idx)` (`BVar`), `"LME1" || u32(id)` (`FVar`),
  `"LME2" || H_l(l)` (`Sort`), `"LME3" || str(n) || u32(k) || H_l(l_0) || … || H_l(l_{k-1})`
  (`Const`), `"LME4" || H_e(f) || H_e(a)` (`App`),
  `"LME5" || H_e(ty) || H_e(body)` (`Lam`, binder name and `bi` omitted),
  `"LME6" || H_e(ty) || H_e(body)` (`ForallE`, binder name and `bi` omitted),
  `"LME7" || H_e(ty) || H_e(val) || H_e(body)` (`LetE`, binder name omitted),
  `"LME8" || u32(n) || le_bytes` (`LitNat`), `"LME9" || str(s)` (`LitStr`),
  `"LMEA" || str(type_name) || u32(idx) || H_e(struct_expr)` (`Proj`).
- **`lemmyk` verification:** Rejects malformed/non-DAG/unsafe (`is_unsafe = 1`)
  entries, non-closed terms, invalid inductives/recursors, any `QuotInfo` not
  matching its canonical type, and any `Axiom` outside
  `{propext, Classical.choice, Quot.sound}`; requires `target_decl` to name a
  `Theorem` or `Definition` (never an `Axiom`) whose type is definitionally
  equal to `stmt_expr`; and requires the recomputed `LMSTMTv1` hash to equal
  the footer `stmt_hash` (and any caller-supplied expected hash). In
  `--proved-only` mode, `kind = 2` fuzz records are rejected. Canonical
  prerequisite inductives (checked up to definitional equality in `Sort 0`,
  `is_unsafe = 0`), `QuotInfo` signatures, and allowlisted `Axiom` types are:
  - `Eq.{u} : ∀ (α : Sort u), α → α → Prop` (`np = 2, ni = 1`, 1 ctor `∀ (α : Sort u) (x : α), Eq.{u} α x x`, `nf = 0`);
    `Iff : Prop → Prop → Prop` (`np = 2, ni = 0`, 1 ctor `∀ (a b : Prop), (a → b) → (b → a) → Iff a b`, `nf = 2`);
    `Nonempty.{u} : ∀ (α : Sort u), Prop` (`np = 1, ni = 0`, 1 ctor `∀ (α : Sort u), α → Nonempty.{u} α`, `nf = 1`).
  - `Quot.{u} : ∀ (α : Sort u), (α → α → Prop) → Sort u` (`qk = 0`);
    `Quot.mk.{u} : ∀ (α : Sort u) (r : α → α → Prop), α → Quot.{u} α r` (`qk = 1`, requires `Quot`);
    `Quot.lift.{u, v} : ∀ (α : Sort u) (r : α → α → Prop) (β : Sort v) (f : α → β), (∀ (a b : α), r a b → Eq.{v} β (f a) (f b)) → Quot.{u} α r → β` (`qk = 2`, requires `Eq`, `Quot`);
    `Quot.ind.{u} : ∀ (α : Sort u) (r : α → α → Prop) (β : Quot.{u} α r → Prop), (∀ (a : α), β (Quot.mk.{u} α r a)) → ∀ (q : Quot.{u} α r), β q` (`qk = 3`, requires `Quot`, `Quot.mk`).
  - `propext` (`lparams = []`, requires canonical `Eq`): either
    `∀ (a b : Prop), Iff a b → Eq.{1} Prop a b` (requiring canonical `Iff`) or
    curried `∀ (a b : Prop), (a → b) → (b → a) → Eq.{1} Prop a b`;
    `Classical.choice.{u}` (requires canonical `Nonempty`):
    `∀ (α : Sort u), Nonempty.{u} α → α`;
    `Quot.sound.{u}` (requires canonical `Eq`, `Quot`, `Quot.mk`):
    `∀ (α : Sort u) (r : α → α → Prop) (a b : α), r a b → Eq.{u} (Quot.{u} α r) (Quot.mk.{u} α r a) (Quot.mk.{u} α r b)`.
  - **Literals and recursors:** `LitNat` requires canonical `Nat : Sort 1`
    (`lparams = []`, `np = 0`, `ni = 0`, ctors `["Nat.zero", "Nat.succ"]` with
    `Nat.zero : Nat` [`nf = 0`] and `Nat.succ : Nat → Nat` [`nf = 1`]),
    unfolding `LitNat(0)` to `Nat.zero` and `LitNat(n + 1)` to
    `Nat.succ (LitNat n)` in definitional equality. `LitStr` requires
    `String : Sort 1` (`lparams = []`, `np = 0`, `ni = 0`) with at least one
    inhabited constructor: either `nf = 0` or `nf = 1` taking
    `List.{u} Char` where `Char : Sort 1` (`lparams = []`, `np = 0`, `ni = 0`)
    and `List` (`lparams.length = 1`, `np = 1`, `ni = 0`) has an `nf = 0`
    constructor; in definitional equality, `LitStr` is opaque (never unfolding
    to constructors or reducing under `Proj`/`Recursor`, and structure eta does
    not apply to `String`) and two `LitStr` expressions are definitionally equal
    iff their UTF-8 byte strings are identical. A `Recursor` must follow all constructors of `induct_str` with
    matching `np`/`ni`, `nm = 1`, `nmin = nr = ctors.length`, rules in
    `ctor_idx` order matching each constructor's `(ctor_str, nf)`, `k_flag = 1`
    only on a `Sort 0` inductive with 1 constructor and `nf = 0`, `lparams`
    equal to `ilp` (motive in `Sort 0`) or `[u_motive] ++ ilp` (only when large
    elimination is allowed: `nz(sort_lvl)` holds, or the inductive has 0
    constructors, or it has 1 constructor whose every field either has
    sort `≤ sort_lvl` or appears verbatim as one of the constructor's return
    indices), and `ty` and every rule `rhs` definitionally equal to the
    canonical dependent or non-dependent eliminator.

---

## 5.6 Reusing Generic Proofs for Concrete Specializations

A generic sketch theorem is proved once under explicit abstract-machine
contracts and laws. Representation, instruction, and handler lemmas connect
those contracts to concrete code. `apply_spec` (§4.5 of
[04-forms.md](04-forms.md)) composes these ordinary library theorems.

For a pure code generator `emit`, the reusable certificate has the shape:

```text
∀ config, Side(config) → Cert(emit(config), Demand(config))
```

Here code is ordinary immutable data. `Cert` abbreviates the existing `wp`,
resource, effect, termination, and demanded observation/evidence obligations;
it introduces no new kernel judgment or evidence gate. `Side` contains the
remaining layout, instruction, model, and security premises. A generated body
`B` can use this theorem only with a checked equality `B = emit(config)`
(definitional equality suffices). A handwritten or optimized body that does
not match requires its own refinement theorem. Matching a name, signature,
layout, or sketch does not establish this equality.

Thus a certified recipe requires **no newly authored algorithm invariant or
induction per specialization**: supply its configuration and discharge its
side conditions, commonly by computation or existing lemmas. This is the
incremental proof-burden criterion. A new representation or primitive may need
a reusable refinement lemma; a new algorithm or observation contract may need
a new algorithm proof. Neither generated proof size nor kernel checking time
is claimed constant. Evidence always identifies the actual code, demand,
representation, and handlers by content identity; dependency changes follow
[08-codebase-and-bootstrap.md](08-codebase-and-bootstrap.md) §8.1.

### Worked Stateful Family: Fill

The [native Lemmy example](examples/fill-refinement.lemmy) models a heap as
`Nat → T`. `writeBlock(slots, h, v)` changes exactly the listed addresses;
`runBlocks` applies a sequence of these writes. The capability operation for
this abstract machine requires ownership of the addressed cells and ensures
this update while preserving the caller's frame. A machine handler must
establish that contract against its representation.

The generic theorem `run_at` states, for every initial heap and address, that
the final value is `v` if any block contains that address, and is unchanged
otherwise. Its induction generalizes over the heap so it applies after each
write. Structural recursion over the remaining blocks establishes termination.
`scalar_fill` and `batch_fill` derive the same footprint for singleton writes
and one batch; `fuse_writes` equates their final heaps pointwise. Dense and
padded layouts instantiate `scalar_fill` at strides 4 and 16; `fused_four`
instantiates `fuse_writes` for four adjacent cells. Each instance uses one
`apply_spec`, with no new invariant or induction.

These are abstract-address theorems, not certificates for emitted instructions.
A machine realization still needs reusable lemmas for disjoint storage,
alignment, address bounds, encoding, and linear ownership. A vector store can
realize one four-cell batch after proving its packing and memory effects.
Final-heap equivalence permits fusion only when intermediate writes are not
observable under the demand; MMIO, concurrency, or an observed write trace
requires the appropriate stronger relation.

| Proof work | Reuse boundary |
|---|---|
| Stateful traversal and preservation of untouched addresses | Once for `runBlocks` |
| Singleton/batch footprint equality | Once for `fuse_writes` |
| Storage layout and scalar/vector instruction refinement | Once per representation and instruction recipe |
| Concrete arguments and remaining size/alignment/bounds premises | Per instance by theorem application and side-condition proofs |
| Additional security or observation contract | Include in the family certificate, or prove separately when it differs |

### Concrete Machine Family

[emit-fill.lemmy](examples/emit-fill.lemmy) defines the pure `emitFill(name, W, T)`
generator using `FnDecl`, `Block`, and `Instr` from `lemmyi/ast.demand`.
[fill-machine.lemmy](examples/fill-machine.lemmy) gives actual `@fill[i32]` and
`@fill[i64]` definitions, their generic demand, and the generated loop invariant.
Both bodies erase to that exact graph after substituting their resolved symbol,
target pointer width, and `CoreType.I32` or `CoreType.I64`; no optimizer or
unverified translation is part of this code-equality step.

The family theorem is indexed by this graph. For `W ∈ {32, 64}` and
`T ∈ {i32, i64}`, let `s = stride(T)` and let `P` be the demand's entry
ownership, `xs.length = u(n)`, and `u(p) + u(n)*s ≤ 2^W`. Let `Q` be the
returned ownership `p ↦ [T] replicate(u(n), v)`. The certificate's body
component is `wp(emitFill(name, W, T), P, Q)` plus termination. Its one-time
derivation is:

1. At `loop`, use `0 ≤ u(i) ≤ u(n)` and
   `p ↦ [T] (replicate(u(i), v) ++ xs.drop(u(i)))`. Initialization at zero
   is list reduction. The resource has length `u(n)` throughout.
2. On the true branch, `u(i) < u(n)`. Expand the slice's separating conjunction
   (§2.2) at index `u(i)` to obtain exclusive ownership of that cell and the
   other cells as a frame, retaining their common allocation witness.
   Each element owns every retained atomic cell it touches in full; the
   allocation witness alone would not guarantee a writable boundary.
   `elemptr` computes `u(p) + u(i)*s` without wrapping:
   its entire cell ends at most at `u(p) + u(n)*s ≤ 2^W`. Alignment follows
   from the slice's aligned base and `s mod align(T) = 0`.
3. The §2.2 `Writable` rule for that points-to cell authorizes the exact
   `store T v, q`, preserves the frame and live-allocation/view obligations,
   and replaces that cell's value by `v`. Recombine the slice. The list
   identity is `update(replicate(i,v) ++ drop(xs,i), i, v) =
   replicate(i+1,v) ++ drop(xs,i+1)` for `i < xs.length`. Prove it once by
   induction on `i`, reducing the head/tail cases; no property of `T` is used.
4. `u(i)+1 ≤ u(n) ≤ 2^W-1` discharges `add.nuw`. The updated slice is the
   next loop invariant, and `u(n)-u(i)` strictly decreases.
5. On the false branch, the invariant gives `u(i) = u(n)`; `drop(xs,u(n))=[]`
   reduces the resource to `Q`. No writes occur when `n=0`. Every exit returns
   ownership, and the only memory operation is the proved plain store.

This derivation uses the existing slice definition, integer rules, store rule,
and `wp` sequencing/loop rule; it assumes no new storage oracle. It is a native
library theorem obligation, not an axiom justified by the prose. The generated
invariant annotations are substitutions of one template, not separately
invented per-instance invariants.

The complete instance certificate consists of that body theorem, the exact
code match, signature/resource/effect checking, the syntactic absence of traps,
termination, and the demanded `verified_codegen` evidence. The latter remains
the existing requirement for grounded proofs of every selected compiler pass
and target lowering; this example neither supplies nor waives those proofs.

| Remaining obligation | `@fill[i32]` | `@fill[i64]` | Discharge |
|---|---|---|---|
| Family type premise | `T=i32` | `T=i64` | Constructor equality |
| Layout facts | size/stride/align = 4/4/4 | size/stride/align = 8/8/8 | Existing layout definitions |
| Pointer width | `W=32` or `64` | `W=32` or `64` | Target configuration |
| Body identity | `emitFill(symbol,W,I32)` | `emitFill(symbol,W,I64)` | Exact graph comparison, including constants and operands |
| Entry ownership, length, address extent | Demand preconditions | Demand preconditions | Hypotheses of the universally quantified certificate; caller must supply them |
| Loop/store/arithmetic/frame/termination | Same family theorem | Same family theorem | Theorem instantiation, no new invariant or induction |
| ABI, empty effect row, no traps | `ptr,iptr,i32 → ()` | `ptr,iptr,i64 → ()` | Signature and instruction checking |
| Verified code generation | Selected pass/backend certificates | Selected pass/backend certificates | Existing grounded gate, checked on the actual output |

A changed store operand, element type, increment, or edge fails the exact
code match; changing both the emitter and body invalidates the family theorem's
content dependency. The proof-burden claim applies to new instances of this
certified family. It does not count a new instruction recipe or a missing
compiler proof as a discharged side condition.

### Native Acceptance and Current Evidence

The abstract example includes native `needs proved` demands; the concrete
instances demand `safe, total, low_level`. All three files are specification
fixtures awaiting Lemmy's surface proof elaborator and `lemmyk`; current
bootstrap grammar recognition and finite model execution are not proof evidence.
Native acceptance must check the original proofs, reject a changed write that
omits a requested cell, and reject a certificate attached to a different graph.
No external proof artifact substitutes for those checks. The incremental burden
above is a derivation and obligation count, not an end-to-end tool measurement.

Functional refinement alone does not establish additional security properties.
Those properties must occur in `Cert` and be proved for the concrete code.
Specialization imposes no runtime abstraction boundary: fusion, vectorization,
and replacement algorithms remain eligible when they meet the complete demand.
This preserves implementation freedom; it does not promise that a search has
found a globally optimal implementation.
