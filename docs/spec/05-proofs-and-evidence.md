# 5. Proofs, Evidence Ladder, and the CIC Kernel

Lemmy weaves formal verification directly through low-level SSA, high-level
shells, and demand files without external prover subprocesses. Surface
specifications, refinement types, separation-logic steps, and `form` tactics
elaborate into a standalone, DAG-shared **Calculus of Inductive Constructions
(Lean 4 CIC)** proof artifact checked by an embedded kernel checker (`lemmyk`).

---

## 5.1 The Pure Stratum and Surface Proof Syntax

Pure declarations carry no capability row, emit no runtime code unless called
inside an executable `shell`, and must be total:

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
- **Termination:** Recursive pure `def`s and `theorem` proofs check via
  structural decrease or a well-founded `decreases m` clause.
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
   `Nat`, `Int`, list/slice lengths (`0 ≤ xs.length`), and bit-vector range
   bounds (`0 ≤ u(%x) < 2^N`, `-2^(N-1) ≤ s(%x) < 2^(N-1)`).
4. **Certified bit-blasting (`bv_decide`):** SAT/reflection proof certificates
   over concrete-width `BitVec[N]` arithmetic, `.ovf`/`.exact` conditions,
   `bitpack`/`bitunpack`, bitwise ops, shifts, and `icmp`.
5. **Resource class synthesis (`frame`):** type-class search over `Readable`,
   `Writable`, `Objective`, `Affine`, and `Persistent` with separating-conjunction
   framing.

Every `auto` derivation emits a full CIC kernel proof artifact stored in
`.lemmy/evidence/` ([08-codebase-and-bootstrap.md](08-codebase-and-bootstrap.md) §8.2)
and checked by `lemmyk`. Unclosed goals reject checking immediately.

---

## 5.3 Statements, Inline Proofs, and Out-of-Line Proofs

Each proof obligation at a site (excluding `⚠️`, §5.4) closes universally over
its free typed context to form `∀ ctx, hyps → Goal`, identified by the content
hash of its elaborated CIC proposition (**statement hash**). Function bodies
store statement hashes rather than proof terms, so inline proofs (`by term`,
`by { … }`) and out-of-line proofs (`proof @fn_name { … }`, `proof thm by { … }`,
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

### 3. `⚠️🎲` and 4. `sorry("reason")`

`⚠️🎲` keeps the runtime `⚠️` branch in executable code (never elided on the
strength of `🎲` under any `--facts` setting) while raising and fuzzing the
statement that it never fires. `sorry("reason")` assumes the statement with a
mandatory non-empty prose reason.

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

## 5.5 Separation-Logic Adequacy Demand and `lemmyk`

The standard proof library declares a weakest-precondition logic (`wp`) over
`lemmyi.step` ([01-core.md](01-core.md) §1.5) together with a required root
specification demand (`demand wp_adequacy(f, args) ∀ f, args`), requiring
`lemmyk`-verified proof that any `.core` function satisfying its signature's
`wp` triple (relativized to hypotheses for any non-`proved` statements at their
sites) never enters `Stuck` and satisfies its postcondition telescope on `ret`.
All verified definitions and proofs serialize to a self-contained, DAG-shared
Lean 4 CIC kernel format (`Level`, `Expr`, `ConstantInfo`) checked by `lemmyk`.
