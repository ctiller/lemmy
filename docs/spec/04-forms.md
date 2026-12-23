# 4. Forms: Typed Elaborators and Proof Tactics

A **`form`** is a hygienic, compile-time elaborator (typed fexpr) that receives
parsed syntax trees together with the caller's full lexical, type,
linear-resource, and proof-goal context, and emits checked Lemmy constructs.
Forms keep the trusted core minimal while making low-level SSA concise to read
and making domain-specific proof elaborators and tactics tractable to write.

---

## 4.1 Declarative Syntax Patterns

Before any `form` runs, the reader parses source files into balanced delimiter
trees (`{ … }`, `( … )`, `[ … ]`, `⟨ … ⟩`) under [SPEC.md](../SPEC.md) §2. Each
`form` specifies its call-site grammar directly in its signature:

```text
form_decl    = "form" ident static_params pattern_item* ":" "Elab" elab_out ":=" term
elab_out     = "Unit" | "Expr" | "Term" | "Proof" | "Decl"

pattern_item = str_lit                                 ; exact keyword/punctuation token
             | "(" ident ":" syn_cat ")"               ; single syntax capture
             | "(" pattern_item+ ")" "?"               ; optional clause (Option[…])
             | "(" pattern_item+ ")" ("*" | "+")       ; whitespace/newline repetition (List[…])
             | "(" pattern_item+ ")" ",*"              ; comma-separated 0+ repetition
             | "(" pattern_item+ ")" ",+"              ; comma-separated 1+ repetition
```

Built-in syntax categories (`syn_cat`):

| Category | Captures |
|---|---|
| `Name` | single binding identifier (`%ident` in SSA contexts, `ident` in pure/shell contexts) |
| `Op` | single operator token (`=`, `≠`, `<`, `≤`, `>`, `≥`, `+`, `==`, …) |
| `Expr` | operator/call expression over names, literals, and field/index projections |
| `Type` | machine, pure, refinement, or bundle type syntax |
| `Pat` | constructor, tuple, literal, or wildcard match pattern |
| `Stmt` | single instruction, shell statement, or nested `form` invocation |
| `Block` | `{ stmt* }` braced statement sequence |
| `Binders` | parameter list across `machine`, `ghost`, `lin`, or shell `mut` modes |
| `Sig` | function or capability member signature |
| `Term` | pure-stratum logical/dependent expression |
| `Tree` | arbitrary balanced delimiter tree or arm body (block or expression) |

Examples:

```text
form while (cond : Expr) ("inv" (inv : Binders))? ("decreases" (m : Term))? (body : Block) : Elab Unit
form match (scrut : Expr) "{" ((pat : Pat) "⇒" (arm : Tree))+ "}" : Elab Expr
form calc  "{" (init : Term) ((rel : Op) (rhs : Term) "by" (step_pf : Block))+ "}" : Elab Proof
```

A use site that fails a form's pattern is a parse error at the use site before
`Elab` runs. At the pre-expansion reader grammar (`lemmyi/grammar.demand`),
unexpanded form invocations at declaration level (`derive_codec Doc`), inside
`shell` and `fn` bodies (`while`, `for %i in …`, `defer`), in expressions, and
inside `by { … }` proof blocks (`induction a { … }`, `calc { … }`) parse as a
`path` head followed by operand atoms and/or trailing `{ … }` balanced trees,
which pattern-match against the resolved `form`'s `pattern_item*`. During
`ingest`, tokens remain symbolic inside unexpanded `Tree`s until `Elab` runs;
when `Elab` elaborates each subtree in its chosen `Context`, pattern-bound and
`%local` names bind locally while free `@path` and `path` global references
resolve to content hashes (recording a span-to-hash map on the surface tree so
renames and dependency queries reach inside `form` uses!).

---

## 4.2 The `Elab` Context, Hygiene, and Untrusted Totality

A `form` body is a total pure-stratum function returning `Elab Out`, where
`Out ∈ {Unit, Expr, Term, Proof, Decl}` selects statement/block position
(`Unit`), value/expression position (`Expr`), pure term position (`Term`),
`by { … }` proof/tactic position (`Proof`, whose runtime value is `Unit`,
acting by mutating the `Elab` goal/metavariable state), or top-level
declaration position (`Decl`).

`Elab` provides a purely functional, deterministic interface:

- `context : Elab Context` — inspects SSA `%locals` or shell locals and their
  types, active `ghost` hypotheses, held `lin` resources (`List[SSAName × Res]`),
  invariant mask `ℰ`, high-level `static` parameters or concrete low-level
  specialization arguments, active capability row,
  expected return telescope, and (in `Elab Proof` positions) the active goal
  `Option[GoalId]` (`some(goals[0])` when `goals` is non-empty, else `none`).
- `fresh (hint : Symbol) : Elab SSAName` — mints a hygienic binder with an
  invocation-private scope mark preventing capture or collision.
- `elab_stmt / elab_expr / elab_term` — elaborates a captured syntax subtree
  (`Stmt` / `Expr` / `Term`) in a chosen `Context` into checked IR or
  elaborated CIC `Term`s; `elab_proof (stx : Tree) : Elab List[GoalId]` runs
  tactic syntax directly against the current active `goals` list (single-goal
  tactics act on `goals[0]` and `fail` when `goals` is empty) and returns the
  remaining active `List[GoalId]`.
- `emit_instr / emit_block / resume_at` — appends typed SSA instructions and
  basic blocks.
- `unify / resolve_instance / auto_prove (budget : Nat)` — invokes unification,
  class resolution, and `auto` ([05-proofs-and-evidence.md](05-proofs-and-evidence.md) §5.2).
- `LocalCtx` is an ordered telescope of CIC binders
  `(id : LocalId, name : Symbol, ty : Term)` with distinct unique `LocalId`
  identities (preventing name-shadowing capture) paired with held linear
  resources `lin : List[SSAName × Res]`; `GoalInfo` carries
  `{ local_ctx : LocalCtx, target : Term }`, exposing `ctx` (non-`Prop`
  binders) and `hyps` (`ty : Prop` binders) as derived projections of
  `local_ctx` alongside `lin`. All goal operations (`new_goal`, `goal_info`,
  `assign_goal`, `intro_goal`, `revert_goal`) operate modulo transitive
  instantiation of already-assigned metavariables (applying each occurrence's
  explicit substitution `σ` with capture-avoiding de Bruijn shifting) across
  `local_ctx`, `target`, and `pf`.
- `goals : Elab List[GoalId]`, `goal_info (g : GoalId) : Elab GoalInfo`, and
  `goal_expr (g : GoalId) : Elab Term` — inspect the ordered active open goal
  list, query an open goal's instantiated `GoalInfo`, or obtain the elaborated
  CIC metavariable occurrence `?g[σ]` referencing open goal `g` with identity
  substitution `σ = [id := id, …]` over `g.local_ctx` (both `goal_info` and
  `goal_expr` fail if `g` is closed or unknown).
- `new_goal (lctx : LocalCtx) (target : Term) : Elab GoalId`,
  `assign_goal (g : GoalId) (pf : Term) : Elab Unit`, and
  `set_goals (gs : List[GoalId]) : Elab Unit` — `new_goal` checks (after
  transitively instantiating `lctx` and `target`) that `lctx` has distinct
  `LocalId`s and is well-typed, that `target : Sort u` under `lctx` (supporting
  both `Prop` proof goals and non-`Prop` witness goals), and that every open
  metavariable occurrence `?m[σ]` in `lctx` or `target` maps each binder
  `(id_i, _, ty_i)` of `m.local_ctx` (instantiated) in order to a well-typed
  term of type `σ(ty_i)` in the local context at `?m[σ]`'s occurrence site
  (failing otherwise), then creates a fresh open metavariable goal without
  mutating `goals`; `assign_goal` closes open goal `g` with instantiated `pf` —
  failing if `g` is closed or unknown, if `g` occurs anywhere in instantiated `pf`,
  instantiated `g.local_ctx`, instantiated `g.target`, or transitively in the
  instantiated `local_ctx` (including `lin`) or `target` of any open
  metavariable reachable from instantiated `pf` (occurs-check), if any remaining
  open metavariable occurrence `?m[σ]` in instantiated `pf` fails the same `σ`
  well-typedness check at its occurrence site, or if instantiated `pf` does not
  check against instantiated `g.local_ctx` and `g.target` — and removes `g`
  from `goals`; `set_goals` replaces the active focus list with `gs` (failing
  if any entry is closed, unknown, or duplicated; a proof block still fails
  checking unless every open metavariable reachable from the root proof term is
  assigned before the block ends).
- `intro_goal (g : GoalId) (hint : Symbol) : Elab (LocalId × GoalId)` and
  `revert_goal (g : GoalId) (id : LocalId) : Elab GoalId` — move binders
  between an open goal's instantiated target and its ordered `local_ctx`
  (failing if `g` is closed or unknown). `intro_goal` reduces `g`'s instantiated target to
  a `∀`/`→` binder (failing otherwise), mints a fresh `LocalId` and
  non-colliding presentation `name` from `hint`, appends `(id, name, A)` to
  `g`'s `local_ctx`, creates open subgoal `g'` with body `B[x := id]`, closes
  `g` with `fun (name : A) ⇒ ?g'[σ_id, id := bvar 0]` (mapping outer `LocalId`s
  of `g` to themselves and `id` to the lambda's bound variable `bvar 0`), and
  replaces `g` with `g'` in `goals` if present. `revert_goal` computes the
  transitive dependency closure `S` of `id` and all subsequent CIC binders in
  instantiated `local_ctx` depending on any binder in `S`, fails if `id` is
  absent or if any held `lin` resource in `local_ctx` depends on any binder in
  `S`, removes `S` from `local_ctx` and abstracts its binders in reverse order
  into `g`'s target as `g'`, closes `g` by applying `?g'[σ_rem]` (identity
  substitution over the remaining binders of `g'`) to the reverted locals, and
  replaces `g` with `g'` in `goals` if present.
- `try_elab (act : Elab A) : Elab Option[A]` — runs `act` transactionally: if
  `act` terminates with `fail`, rolls back all goal, metavariable, and emitted
  IR state and returns `none`, without resetting the `2^24`-step counter (budget
  exhaustion is uncatchable and aborts elaboration immediately).
- `fail (span : Span) (msg : String)` — aborts elaboration with a diagnostic.

Every `form` runs within a deterministic limit of `2^24` pure reduction steps
per invocation and is **completely untrusted**: its emitted code and proof terms
are checked from scratch by the core type/linearity checker and `lemmyk`.

---

## 4.3 Standard Forms and Elaborator Auto-Supply

### Structured Control and `defer`

- `if`, `while`, `for` (`for %i in %lo .. %hi` attaches
  `ghost (%h : u(%lo) ≤ u(%i) ∧ u(%i) ≤ u(%hi))` to its loop header and threads
  unchanged linear frames across iterations; richer slice-split or cursor loop
  invariants are ordinary library `form`s rather than built into `for`), and
  `match` expand to SSA blocks and `br` / `switch` terminators.
- `defer { cleanup_stmts }` (`ctl_free`, [03-generics-and-effects.md](03-generics-and-effects.md) §3.2)
  emits its linear cleanup code along normal `ret` exits and inside generated
  `cleanup` blocks on every subsequent `ctl`-bearing call or `with` region.

### `eval`: Complete Low-Level Expression Form

`%x = eval expr [by pf | ⚠️ | 🎲 | ⚠️🎲]` flattens arithmetic and comparisons
into SSA instructions (`%` is never an operator):

| `eval` operators | Expands to |
|---|---|
| unary `-a`, `~a`, `!b` | `sub T 0, a`, `not T a`, `xor T b, 1` (`b : i1` or `⟨K × i1⟩`) |
| `a + b`, `a - b`, `a * b` | wrapping `add`, `sub`, `mul` |
| `a /u b`, `a /s b`, `a urem b`, `a srem b` | `udiv`, `sdiv`, `urem`, `srem` (raising divisor/overflow obligation) |
| `a & b`, `a \| b`, `a ^ b` | `and`, `or`, `xor` |
| `a << n`, `a >>u n`, `a >>s n` | `shl`, `lshr`, `ashr` (raising `u(n) < N` obligation) |
| `a <<m n`, `a >>um n`, `a >>sm n` | `shl.mask`, `lshr.mask`, `ashr.mask` |
| `==`, `≠`, `<u`, `≤u`, `>u`, `≥u`, `<s`, `≤s`, `>s`, `≥s` | `icmp` predicates |
| `c ? a : b` | `select` |
| unary `-f a`, binary `+f`, `-f`, `*f`, `/f` | `Float.neg`, `Float.add`, `Float.sub`, `Float.mul`, `Float.div` (requires `Float` in row) |
| `==f`, `≠f`, `<f`, `≤f`, `>f`, `≥f` | `Float.eq` (`oeq`), `Float.ne` (`une`, so `a ≠f b ↔ ¬(a ==f b)`), `Float.lt` (`olt`), `Float.le` (`ole`), `Float.gt` (`ogt`), `Float.ge` (`oge`) (requires `Float` in row) |
| `zext(e, T)`, `sext(e, T)`, `trunc(e, T)`, `bitcast(e, T)` | explicit conversions (no implicit widening/narrowing) |

### What Elaboration Auto-Supplies

1. **Unique `using` resource lookup:** `load` / `store` without `using` selects
   the unique live linear resource matching `Readable` / `Writable` in scope and
   rebinds updated resources along straight-line code (0 or ≥ 2 matches error).
2. **Linear pass-through and `FrameSlot` exit folding:** Unchanged live linear
   resources thread automatically across block edges, and both
   `(%p ↦ T ? ∗ SlotAnchor %frame %p T A)` and
   `(%p ↦ T v ∗ SlotAnchor %frame %p T A)` fold back into
   `FrameSlot %frame %p T A` at `ret`, `become`, and outer `unwind` exits.
3. **Ghost unification and branch hypotheses:** Omitted ghost call arguments unify
   against scope, and dominated `br`/`switch` equalities join local hypotheses.
4. **Side-condition `by auto`:** Unannotated proof obligations run `auto`
   ([05-proofs-and-evidence.md](05-proofs-and-evidence.md) §5.2), failing
   checking immediately if unproved.
5. **Tactic forms:** Steps inside `by { … }` (`simp`, `omega`, `bv_decide`,
   `intro`, `cases`, `induction`, `use`, `have`, `frame`, `calc`, and user
   `Elab Proof` forms) emit kernel CIC proof terms.

---

## 4.4 Forms in the Content-Addressed Store

Each definition elaborated with forms stores both its expanded core object
(fixing its identity and interface hash) and its surface syntax tree with
resolved span-to-hash links plus the hashes of every `form` invoked
([08-codebase-and-bootstrap.md](08-codebase-and-bootstrap.md) §8.1–§8.2).
Updating a `form` leaves existing definitions intact as `stale-form` (rendered
with `form_name#old_hash` pins until re-expanded via `lemmy reexpand`).

---

## 4.5 Specialization and Refinement Tactics

`apply_spec (proof : Term)` is an ordinary `Elab Proof` form for theorem
application. It elaborates the supplied term, instantiates its universally
quantified parameters against the current goal by unification, and returns
unresolved premises as subgoals. Ambiguous parameters require explicit
arguments. It neither searches for a different implementation nor assumes
unproved premises. Each generated proof term is checked by `lemmyk`.

Handler, block, loop, and whole-generator refinement are ordinary library
theorems used through this one form, together with `simp`, `omega`,
`bv_decide`, and `frame`. In particular, applying a theorem about a generator
must match the goal's **actual code**, not merely its name or signature
([05-proofs-and-evidence.md](05-proofs-and-evidence.md) §5.6). A mismatching body
requires a checked equality or a separate refinement proof. Multi-operation
and whole-algorithm lemmas permit fusion and changed control structures.

Declaration forms may inspect concrete types and emit concrete functions plus
theorem applications. Their output is checked against the demand instance and
its ordinary resource, effect, and evidence gates. The generator may be
untrusted; a proved theorem about its output makes routine instances automatic.
This adds no trusted compiler pass and does not waive verified code generation.
