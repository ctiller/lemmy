# 8. Content-Addressed Codebase, Checkout Manifest, and C99 Bootstrap

Lemmy unifies Unison-style content-addressed definition semantics with lossless,
human-readable files in Git via an explicit checkout manifest, and rebuilds
itself from human-authored source through a short, frozen in-tree hillclimb
rooted in **portable C99** — avoiding any single-compiler monoculture and
checking zero generated `.core` blobs into Git.

---

## 8.1 Content-Addressed Objects and Presentation Metadata

Every ingested item produces two separated store records:

1. **Semantic object (content-addressed):** Elaborated, alpha-normalized AST
   with local binder names stripped and outbound global references resolved to
   content hashes. Its hash is the item's **identity hash**; a projection of its
   outward contract is its **interface hash**.
2. **Presentation record (sidecar per checked-out top-level item):** Retains the
   original parameter names, `%ssa` / shell local names, basic-block labels,
   unexpanded surface `form` syntax tree (with span-to-hash resolution map,
   [04-forms.md](04-forms.md) §4.4), and inline note site map (where `#site_k` is
   the `k`-th preorder declaration/statement node `0, 1, …` of the surface tree).
   Anonymous top-level items — property assertions (`demand <prop> …`,
   `kind=demand_prop`) and top-level `Elab Decl` form invocations (`kind=form_use`,
   whose semantic object hashes the unexpanded form head, raw syntax arguments,
   and elaborated child declaration hashes) — carry their own content `hash` and
   `pres` records alongside named namespace bindings. Presentation changes alter
   no semantic identity or interface hash.

| Object kind | Identity hash covers | Interface hash (what dependents check against) |
|---|---|---|
| Pure `def`, `type`, `enum`, `class`, `instance`, `bundle`, `trace` | Full elaborated definition | Full elaborated definition (transparent) |
| `handler` (default, transparent) | Signature, `inv`, and elaborated member bodies | Full elaborated definition (transparent, so white-box `with @H` and `fills` proofs recheck when `@H`'s body changes) |
| `opaque handler`, `tcb handler` | Signature, `tcb`/`opaque` marker, `inv`, and member bodies | Signature telescope, `tcb`/`opaque` marker, and declared contract laws (body hidden) |
| `demand` (`type`, `bundle`, `def`, `fn`, `place`, `resource`, `∀`, `meets`) | Full demanded contract | Full demanded contract |
| `theorem` / raised statement | Closed CIC proposition | Closed CIC proposition (attached evidence excluded) |
| `capability`, `choices` | Member signatures and laws | Member signatures and laws |
| `fn`, `shell` | Signature, specialization arguments, and elaborated body | Full signature telescope (high-level `static` parameters or concrete specialization arguments, `machine`, `ghost`, `lin`, `mask`, `unwind`, row, `total`, `export`, `refines`) |
| `resource`, `place` / `impl place` | Mutual sealed group (`resource`, `place` + `impl place` + all sealed/refining `fn`s) | Outward declaration (`states`, public `layout`, `guard`s, `ends by`, and `demand fn` `commits`/`give`/`take` signatures) |
| `form` | Full pure-stratum elaborator definition | `none` (expanded at ingest/commit; surface metadata records `form` hash) |
| `global` | Type, `const`/`mut`, `@align`, and initializer / `lower` expr | Type, `const`/`mut`, and `@align` |
| `evidence` (CIC proof artifact or `🎲` record) | Artifact / record bytes | `none` (indexed by `stmt_hash` in append-only evidence log) |
| `document` (Markdown prose) | Exact LF-normalized UTF-8 Markdown bytes | Set of heading section slugs `{ #slug_1, … }` |
| `bug`, `recording` | Immutable datum fields | `none` (append-only store records) |

Concrete specializations retain the generic demand's identity and canonical
arguments in their elaborated objects. In manifest symbols and conflict keys,
`@f[args]` is encoded as `Symbol.ofString("@f[" ++ instance_hash ++ "]")`, where
`instance_hash` is the full lowercase hexadecimal content hash of the canonical
non-ghost argument tuple ([03-generics-and-effects.md](03-generics-and-effects.md)
§3.1); place specializations use the same encoding. Concrete handlers use
ordinary names. Bare names remain unchanged. The exact argument syntax stays in the
presentation tree. Out-of-line specialization proofs use that same encoded
target. Dependencies record both the generic contract symbol and the selected
implementation-instance symbol, so changing either is visible to conflict
classification. Distinct instances therefore coexist without sharing a `Def`
or `Proof` conflict key; duplicate definitions for one key remain conflicts.

### Check Keys and Zero-Recheck Propagation

A definition's **check key** hashes its body with every outbound code reference
replaced by the target's **interface hash**. Rebinding `@g` with an unchanged
interface hash rewrites dependents transitively to `@g`'s new identity hash with
zero re-typechecking or re-proving; rebinding `@g` with a changed interface hash
leaves un-updated dependents pinned to `@g#old_hash` (marked `stale`).

Record one scope per user (`ScopedDecl.scope` and `InstanceDecl.scope`). Scope
placement (and `is_private` on `InstanceDecl`) are store and view metadata
outside `id_hash` and `iface_hash`, so visibility or scope changes do not
re-hash an elaborated body; merge checks track user scope conflicts directly,
and store-level `private` visibility and import-reachability govern `instance`
declarations and `InstanceLookup` resolution (ordinary named `DepEdge`s check
`sym_iface_changed`, leaving ordinary visibility checks to elaboration). Each
`InstanceLookup` records either an explicit instance symbol or an implicit
`(class, canonical static arguments)` (§3.1), including prerequisite lookups,
whether the selected `instance` is named or anonymous. The store takes the
visibility graph from elaboration (one scope and no imports for a flat build).
A scope sees its own instances and public instances in its acyclic transitive
imports, once per declaration, not per path.
`resolve_instance` returns the unique match's **interface hash**, or `none`
without a unique match. A different result (including loss of visibility)
changes the dependency; a move, reorder or rename preserving that result does
not. An explicit instance use must retain a unique visible declaration of
that name. Derive its symbol edge from `lookups`; `deps` holds the other
named references.

`canonical_instance_key` (`lemmyi/store.demand`) takes §3.1's elaborated head
arguments (class constraints like `[Eq[T]]` are excluded from the key).
`Ready` carries declaration binders or canonical ground values, `Construct`
carries only free nominal/built-in constructors, and `Compute` wraps any
non-constructor application with its static evaluator. Only closed subterms
evaluate, and must produce a ground canonical value; open `def` calls and open
operators (such as `const0(n)`, `Id[T]`, `0 + n`, `n mod 2`) remain `Compute`
over a binder and reject in heads (in lookups, any unevaluated non-constructor
application over rigid use-site parameters encodes as a distinct
alpha-canonical opaque rigid tag, never `Number` or a free constructor). `Nat`
values use `Number`, never constructor aliases: `Nat.zero` and `Nat.succ` wrap
in `Compute` rather than `Construct`, so closed `Nat` terms (such as
`Nat.succ(0)`) evaluate to `Number(1)` while open `Nat.succ(n)` rejects in
heads.

Following §5.5's non-cumulative Lean 4 CIC (`MType ⊂ VType ⊂ Type 0 = Sort 1`,
with `Prop = Sort 0` and each `Type k = Sort (k + 1)` pairwise incomparable),
subkinds inside `Sort 1` add **no** outer coercion wrappers: every nominal or
built-in type constructor (`i32`, `Nat`, tuples, `List`, `Option`, non-dependent
`→`) keeps one canonical tag across universes. Under §5.5 proof irrelevance,
every proof argument or value field (`e : P` with `P : Prop`) — in lookups
(including rigid use-site proof parameters) and in heads other than declaration
binders (which remain `Param(i)`) — collapses to one canonical tag
`Con(.Proof, [])`, and a refinement value `⟨v, pf⟩ : { x : T | P }` erases `pf`
to encode as `v`'s canonical key (rejecting open `⟨v, pf⟩` in heads, where
authors bind the refinement parameter directly). Only **non-dependent** function types `A → B`
(`x` not free in `B`) use the `→` tag; dependent function types `(x : A) → B(x)`
and refinement types `{ x : T | P }` reject in instance heads and encode in
lookups as distinct alpha-canonical opaque rigid tags (never `→` or `T`, so
`C[A → B]` never matches `C[(x : Nat) → BitVec[x]]` and `C[Nat]` never matches
`C[{ x : Nat | x > 0 }]`, while `C[X]` matches both). When a sort itself
appears as an argument, CIC-normalize its level expression first: encode `Prop`
(`Sort 0`) as `Con(.Sort, [Number(0)])`, concrete `Type k` (`Sort (k + 1)`) as
`Con(.Sort, [Number(k + 1)])`, bare unconstrained `Sort u` in heads as
`Con(.Sort, [Param(i)])`, and `MType`/`VType` as distinct 0-ary tags
(`Con(.MType, [])`, `Con(.VType, [])`); reject open shifted/computed level
expressions (including open `Type u = Sort (u + 1)`) in heads, and in lookups
encode any non-ground `Sort ℓ` (including use-site `Sort v`, `Type v`, and
`Sort (max v w)`) as `Con(.Sort, [rigid_lvl(ℓ)])` where `rigid_lvl(ℓ)` is a
canonical opaque rigid tag invariant under CIC level equivalence (distinct from
every `Number(k)`, so `Meta[Sort u]` matches `Meta[Type v]` and
`Pair[Sort u, Sort u]` matches `Pair[Sort (max v w), Sort (max w v)]`, while
`Meta[Type 0]` does not match `Meta[Type v]`). A universe-polymorphic parameter
`(T : Type u)` or `(T : Sort u)` does not prepend `u` unless `u` is itself a
static parameter.

Use the non-cumulative sort preorder `MType < VType < Type 0`,
`Type k < Type w < Sort v` (for every concrete `k ≥ 0`), and `Prop < Sort v`,
with `Prop` and distinct concrete `Type k` pairwise incomparable, any two
unconstrained `Type w1, Type w2` equivalent, and any two unconstrained
`Sort v1, Sort v2` equivalent. Compute each head position's expected sort `E`
from the **uninstantiated** class parameter sorts and constructor rules (never
narrowed by instantiations of earlier arguments, e.g., in
`class SameSort static (A : Sort u) (B : Sort u)`, slot 2's `E` stays `Sort u`
even on `SameSort[Nat, Y]`; a dependent class or constructor parameter whose
uninstantiated type is an earlier parameter rather than a sort, such as
`(A : U)` under `(U : Type w)`, has no expected sort `E` in the preorder, so a
bare type-universe binder directly in that slot rejects, while a constructor
applied in that slot still assigns its own declared parameter sorts below with
no parent-`E` narrowing). Elaboration requires that every `static` binder's presence, sort,
level-variable equality, and refinement predicate be already entailed by
well-typedness of the uninstantiated class parameters and head constructors
(introducing no extra constraint that unsorted `resolve_instance` cannot check):
- Every `static` binder of an `instance` (whether a type-universe, value, or
  proof binder (`h : P` with `P : Prop`), `ghost` or non-`ghost`) must appear
  at least once in its canonical head arguments (`InstanceKey.args`), and every
  bracketed `[…]` parameter on an `instance` must be a type-class constraint
  (resolved recursively after head selection, never an arbitrary `Prop`
  assumption).
- Every type-universe binder `X : U_X` (including `P : Prop`) must appear at
  least once in a position with an expected sort `E` in the preorder satisfying
  `E ≤ U_X` (ordinary value and proof binders such as `x : T` or `h : P` are
  not type-universe binders).
- Every level-variable equality involving a binder's sort (across two binders'
  sorts, or between a binder's sort and a `Sort u` head term) must already be
  entailed in non-cumulative CIC by the uninstantiated class signature and head
  constructors' declared parameter and result sorts (so
  `WellFounded[EitherSame[A, B]]` with
  `enum EitherSame static (A : Type u) (B : Type u)` accepts because
  `EitherSame` forces `level(A) == level(B)`, and `Pair[Sort u, Sort u]`
  accepts because `u` appears in no binder's sort and `resolve_instance` checks
  both slots via shared `Param(0)`, while `WellFounded[(T1 × T2)]` requires
  distinct `T1 : Type u, T2 : Type v` because tuples do not force `u == v`, and
  for `class Pair static (A : Sort w1) (B : Sort w2)`, `Pair[Sort u, T]` with
  `T : Sort u` or `T : Type u` rejects).
- For non-dependent `A → B` (CIC `Sort (imax u_A u_B)`): the domain `A` always
  expects unconstrained `Sort u_A`; the codomain `B` expects `Prop` when
  `E = Prop`, `Type 0` when `E = Type 0`, unconstrained `Type u_B` when `E` is
  `Type k` (`k ≥ 1`) or `Type w`, and unconstrained `Sort u_B` when `E = Sort w`
  or when there is no parent `E`.
- For built-in single-universe polymorphic containers (`List`, `Option`, `Set`):
  the type argument expects `E` when `E` is predicative (`VType`, `Type k`,
  `Type w`), and unconstrained `Type u` when `E = Sort w` or there is no parent `E`.
- For built-in multi-universe polymorphic containers (tuples `(T1 × … × Tk)`,
  `Result`, `Map`): each component expects `E` when `E ∈ {VType, Type 0}`
  (where `max u_i = 0` forces every `u_i = 0`), and unconstrained `Type u_i`
  when `E` is `Type k` (`k ≥ 1`), `Type w`, `Sort w`, or absent.
- For all other constructors (`[N × T]` and user-defined `type`/`enum`): each
  parameter uses its declared sort, narrowed to `E` only when a parent `E` is
  present and `F[…, T, …] : E` entails `T : E` in non-cumulative CIC (so
  `[N × T]` expects `T : MType` even inside a non-sort dependent slot,
  `enum Box static (T : Type u) { Mk(x : T) } : Type u` expects `E` for
  predicative `E` and `Type u` when `E = Sort w` or absent, and phantom
  parameters such as `type Phantom static (ghost A : Type u) { tag : Nat } : VType`
  keep unconstrained `Type u`).
- A bare binder in a `Sort w` slot therefore requires `Sort u` (rejecting
  `Type u`), and any sub-universe narrowing to a fixed smaller sort (`MType`,
  `VType`, `Prop`, or concrete `Type k`) rejects.

Reject refinement-typed binders unless the binder appears in a
position whose constructor or class parameter declares that refinement type
(with earlier parameters instantiated by the corresponding head arguments;
preserving §5.1 canonical `WellFounded[E[…]]` for `enum`s with refined static
parameters). Tags identify constructors, not spellings or layouts. Only declaration
binders are flexible. Heads overlap if their canonical keys unify syntactically
after freshening their binders apart (conservatively rejecting syntactic
unification even when a cross-slot unifier would be ill-sorted). Lookup
arguments are rigid (use-site parameters are rigid tags); a flexible lookup
returns `none`.

---

## 8.2 Checkout Manifest (`.lemmy/manifest`) and Git Round-Trip Identity

Every checkout (`lemmy checkout <names>… -o dir` or `lemmy checkout --all`)
writes **`.lemmy/manifest`**, mapping every checked-out top-level syntactic item
(`lemmyi/store.demand`) directly to its database hash, presentation hash, file
path, and `0`-based per-file item index `ord` (sorted deterministically by
`(record_kind, file, ord, key)` — supporting both co-located and split-file
demands, implementations, instances, and proofs):

- `kind=demand` (`sym=<name>`): named `demand type`, `demand enum`,
  `demand bundle`, `demand def`, `demand fn`, `place`, `choices`, and `trace`
  (`ConflictKey.Named(Demand, sym)`).
- `kind=def` (`sym=<name>`): named `type`/`struct`, `enum`, `def`, `theorem`,
  `fn`, `shell`, `bundle`, `capability`, `handler`, `class`, `resource`,
  `impl place` (`sym=<PlaceName>`), `form`, `global`, `extern`, and `arch_def`
  (`ConflictKey.Named(Def, sym)`).
- `kind=instance`: `sym=<name>` (`ConflictKey.Named(Instance, sym)`) for named
  `instance name : C[…] { … }`, or `sym=_`
  (`ConflictKey.Anon(file, ord, Instance)`) for anonymous `instance C[…] { … }`.
- `kind=proof` (`sym=<target>`): top-level out-of-line `proof @fn { … }` or
  `proof thm by …` (`ConflictKey.Named(Proof, target)`, disjoint from
  `kind=def` and `kind=demand` on `<target>`).
- `kind=demand_prop` and `kind=form_use` (`sym=_`): anonymous property demands
  (`demand P ∀ …`) and unexpanded top-level `Elab Decl` form uses
  (`ConflictKey.Anon(file, ord, kind)`).

```text
# .lemmy/manifest
decl file=demands/doc.demand ord=0 kind=demand      sym=Doc    hash=54d091bc… pres=12aa…
decl file=demands/doc.demand ord=1 kind=def         sym=Block  hash=a81e44f0… pres=910b…
decl file=demands/doc.demand ord=2 kind=demand_prop sym=_      hash=9c04e11a… pres=30ef…
decl file=demands/doc.demand ord=3 kind=demand      sym=@parse hash=21b7e402… pres=c401…
decl file=src/doc.lemmy      ord=0 kind=form_use    sym=_      hash=6be20411… pres=55d0…
decl file=src/doc.lemmy      ord=1 kind=instance    sym=_      hash=33c09aa1… pres=10f4…
decl file=src/doc.lemmy      ord=2 kind=def         sym=@parse hash=8f31c0a9… pres=77e2…
decl file=src/doc.lemmy      ord=3 kind=proof       sym=@parse hash=d904e211… pres=88a3…
stmt 41f802dd…  evidence=77c108ee…  kind=fuzzed
stmt 9c04e11a…  evidence=3a77b920…  kind=proved
note file=src/doc.lemmy ord=2 site=3 reviewed=8f31c0a9…
anchor docs/arch.md#parsing -> @parse reviewed=8f31c0a9…
```

1. **Exact diffing and skip-unchanged:** `commit` and CLI `ingest` diff parsed
   files directly against `.lemmy/manifest`, skipping re-elaboration on
   unchanged declarations.
2. **Exact rename detection (`lemmyi/store.demand` `detect_renames`):** Pairing
   removed `(kind, sym_old, id_hash)` with added `(kind, sym_new, id_hash)`
   sharing a unique `(kind, id_hash)` lets `commit` rewrite references and
   `anchor` targets automatically.
3. **Uniform evidence storage (`.lemmy/evidence/`):** Every `proved` statement
   (both tactic-generated and `auto`-generated) and every `🎲` statement stores
   its content-addressed artifact under `.lemmy/evidence/<hash>` referenced from
   `.lemmy/manifest`.

### Canonical Formatting and Byte-for-Byte `ingest` ↔ `checkout-all` Identity

- **Code files (`.lemmy`, `.demand`, `.lemmy1`, `.core`):** `lemmy checkout` and
  `lemmy fmt` format declarations in ascending per-file `ord` (`0, 1, …`),
  restoring local names, inline notes, and `⚓` annotations from each binding's
  `pres` record, with `LF` line endings, `⚠️` as `U+26A0 U+FE0F`, 2-space block
  indentation, single spaces around binary operators/colons, and
  `form_name#old_hash` pins on any `stale-form` invocation.
- **Prose documents (`docs/**/*.md`):** Stored as exact LF-normalized UTF-8
  bytes (headings and `⚓` tokens indexed without altering Markdown formatting).

Consequently, for every canonically formatted Git tree `T`:

```text
checkout_all(ingest(T)) == T     ; exact byte-for-byte identity
```

### Atomic Commits, Conflicts, and Forks in `lemmyd`

`lemmyd` is the local content-addressed codebase store daemon backing `lemmy`
CLI commands (`lemmy commit`, `lemmy checkout`, `lemmy status`, `lemmy reexpand`,
`lemmy goals`). In addition to commit/checkout status, two proof-inspection
subcommands form part of the CLI contract:

- `lemmy goals <file>:<line>:<col> [--json]` — reports the open proof goals at
  1-based coordinate `pos = (<line>, snapped_col)` in `<file>`, where
  `snapped_col` is the 1-based UTF-8 byte column `<col>` snapped back to the
  starting byte of its UTF-8 code point if it falls mid-character (an
  out-of-range coordinate or non-proof position returns an empty goal list;
  position comparisons use lexicographical `(line, col)` order over half-open
  source spans `[start, end)`). If `pos` falls inside the half-open span
  (`start ≤ pos < end`) of one or more authoring holes (whether directly
  `by ?_`, nested inside `by And.intro ?a ?b`, or elaborated across multiple
  subgoals inside a tactic block/arm), reports all such hole goals in
  deterministic elaboration order. Otherwise, descends into the innermost enclosing proof scope
  containing `pos` (a `{ … }` proof block, a braced or braceless tactic arm
  body such as an `induction` or `cases` branch, or a single-step `by <proof>`
  body): inside a `{ … }` proof block, reports the open goals immediately
  after the last tactic step with `end ≤ pos` (and before any step with
  `pos < end`); inside a braceless arm or single-step `by <proof>` body,
  reports that body's entry goal. Earlier non-aborting authoring holes do not
  fail the query: exits `0` whenever parsing succeeds and elaboration reaches
  `pos`, and non-zero only on a syntax error or fatal elaboration error
  beforehand. With `--json`, emits a single JSON object
  `{"file": string, "line": int, "col": int, "goals": [{"id": string, "label": string | null, "ctx": [{"name": string, "type": string}], "hyps": [{"name": string, "prop": string}], "lin": [{"name": string, "res": string}], "target": string}]}`,
  where `"col"` is `snapped_col` and `"label"` is `"name"` (without `?`) for a
  labeled `?name` hole and `null` for `?_` or unnamed tactic subgoals.
- `lemmy status --evidence` — reports the transitive evidence state of targets
  and lists every blocking `refuted`, `unimplemented`, `sorry`, `⚠️`, `⚠️🎲`,
  or `🎲` leaf.

`lemmy commit` passes the base, head and candidate `CommitView`s to
`classify_merge_conflicts` (`lemmyi/store.demand`). The four-argument
`classify_commit_conflicts` is a simpler direct-only helper for declaration
lists sharing one symbol-edge list: it compares `base_decls` directly against
`head_decls` and `cand_decls` (rather than constructing merged declarations, so
it differs from `classify_merge_conflicts` on identical two-sided interface
edits and divergent targets) and does not check instance coherence.
Each view identifies a complete, individually valid revision and lists every
declaration with its manifest key, `(file, ord)` and scope, direct imports
`(importer, imported)` and elaborated dependencies. Anonymous keys must agree
with their row's location.

`track_instance` assigns origins for a diff against its parent. The store
records an injective ancestry map for edits and moves (`Continue` with the
parent origin), separate from checkout and lookup keys. For external edits
without a record, retain only unchanged rows (all `InstanceDecl` fields except
origin); treat an unrecorded move as deletion and fresh addition. An identical
replacement in place is unchanged unless explicitly marked `Fresh`. Reject
unknown parents or non-injective ancestry. The store supplies a never-used
ID for each proposed addition (`row.origin`); `track_instance` also rejects
collisions with the parent. Independent additions get distinct origins even
for identical content.

Combine instance rows and imports by removing either side's deletions and
taking the union of additions. An instance user owns its edges by origin:
project surviving users to their resulting manifest keys before combining
edges by the same rule, and check identity, scope, and edge `written`
conflicts for ordinary declarations and surviving continuing instances on
those projected keys (so moving or renaming a continuing instance does not
conflict with a concurrent edge-only edit on it or with moving into a
commonly deleted slot). For any non-surviving base instance deleted on one
side, report `written` on its base key if the other side kept that origin
with modified edges or placed a fresh (non-base-origin) replacement at the
same manifest key differing in `decl`, `scope`, `is_private`, `head`, or edge
set (an unrecorded move of an unchanged row stays deletion plus fresh
addition). An identical in-place fresh replacement is not a write conflict against deletion, and still
owns its edges as a new user: deleting its predecessor cannot erase its edges.

For ordinary declarations merge location and scope separately from each
other and the body. For a continuing instance the **whole row** takes
precedence: even a scope-only change conflicts with a concurrent body edit,
regardless of visibility. Remove divergent origins before resolution, and
exclude key-clashing surviving instances (already reported in `written`) when
projecting users so `read` and `affected` do not depend on instance list order.
Edges are not row fields: recheck surviving edges, including edge-only additions
from the other revision, in the resulting scope.
Targets retain their original bindings: for named edges, compare the symbol's
`Demand`, `Def` and named `Instance` interfaces between the user's revision and
the resulting merged declarations (excluding ordinary targets with divergent
`DeclObj` identity/interface, divergent instance origins, and key-clashing
surviving instances).
For both explicit and implicit instance uses, also compare the user's actual
resolution with resolution in the resulting scope and import graph whenever the
user has a non-divergent resulting scope (divergent user scopes are already
reported in `written` and skipped by lookup rechecking, keeping `read` and
`affected` branch-order invariant).

- `written`: divergent identity or scope edits to one manifest key, including
  addition or deletion. If both sides edit the body or its targets, differing
  target sets also conflict. Divergent edits of one instance origin (including
  move vs deletion) leave it unresolved; report its base key. Identical moves
  agree. Divergent ordinary locations (including move vs deletion) conflict.
  Report all surviving items sharing a key or `(file, ord)` across **all**
  kinds; do not silently renumber competing slots.
- `read`: candidate keys with new or changed identity, scope or edge set
  whose surviving candidate dependencies changed.
- `affected`: head keys whose surviving head dependencies changed and whose
  body the candidate did not replace or remove.
- `overlaps`: competing instance declarations, with **both source locations**.
  Enforce §3.1 coherence across the whole merged build, even without a caller:
  compare every added or changed head declaration with every added or changed
  candidate declaration of a different origin, regardless of visibility.
  A single move leaves no competing declaration at its old location.
- `blocked`: reject invalid views before merging. First check for repeated
  origins in one view or shared origins missing from the base (`BadAncestry`),
  then anonymous key/row mismatches (`BadLocation`). For valid views report
  `ImportCycle` if combining the import edits creates a cycle, else `none`.

Only after a clean merge, close gaps left by deletions in ascending `ord`
order within each file, carrying anonymous keys, user edges and note slots
with their rows. This changes neither origins nor resolution. For example,
deleting the only row at 0 while the other branch appends at 1 leaves the
appended row at 0, not a conflict at 0.

On any conflict retain both revisions as buildable **forks** (head first),
not an invalid union. The owner chooses which declaration to keep via
`lemmy checkout --fork F` and `lemmy commit --resolves F`.

---

## 8.3 Anchored Prose and Invertible Inline Notes

Markdown headings map to GitHub-Flavored Markdown `#slug`s via
`heading_slug_bytes` (`lemmyi/grammar.demand`): lowercase ASCII letters, keep
alphanumerics and `_`, strip punctuation other than spaces and hyphens (`.`,
`:`, `` ` ``, etc.), collapse whitespace/hyphen runs to `-`, and strip edge `-`
(duplicate sibling slugs in one document reject checking; e.g.,
``## 1.5 `lemmyi`: Operational State…`` → `#15-lemmyi-operational-state…`).
First-class `⚓path.md#slug` and `⚓@sym` / `⚓Name` tokens ([SPEC.md](../SPEC.md)
§2.1) are checked on commit, rewritten on rename, and excluded from code
conflict sets.

Inline notes use bijective escaping (`; <text>` with literal leading `!` escaped
`; \!<text>` when `Current`; `;! <text>` when `Due`) governed by `edit_decl_note`
(`lemmyi/store.demand`): changing a declaration's hash without editing its note
or acknowledging (`lemmy docs ack`) marks the note `Due` (`;!`), and editing or
acknowledging restores `Current` (`;`).

---

## 8.4 Live In-Tree C99 Forced-Knot Hillclimb Bootstrap

Lemmy has **zero single-compiler dependency**, checks **no** generated `.core`
snapshots into Git, and ties its bootstrap into a **forced knot** through
`lemmyi/*.demand` ([SPEC.md](../SPEC.md) §4). The seed demand bootstrap compiler
`lemmy0d` (`bootstrap/lemmy0d.c`) is written in **portable ISO C99** and
compiles `lemmyi/*.demand` directly into `lemmy0` (`.core` → C99 glued to
`lemmyi`'s compiled validation, layout, arithmetic, float, memory, and atomic
functions). Any independent C99 compiler (`tcc`, `cproc`, `chibicc`, `CompCert`,
`pcc`, `gcc`, `clang`) can build Stage 0, enabling Diverse Double-Compiling
verification that Stage 5 produces identical `lemmyc₃` bytes regardless of which
C99 compiler built Stage 0:

```text
Stage 0a  cc -std=c99  compile bootstrap/lemmy0d.c (portable C99 seed demand compiler)       → lemmy0d
Stage 0b  lemmy0d + cc compile lemmyi/*.demand + bootstrap/lemmy0_driver.c                   → lemmy0
Stage 1   lemmy0 + cc  compile bootstrap/lemmy1.core (~2-3k LOC hand-written .core)          → lemmy1
Stage 2   lemmy1       lowers  bootstrap/lemmy2/*.lemmy1 → .core, compiled by lemmy0 + cc    → lemmy2
Stage 3   lemmy2       verifies all .lemmy/evidence/* CIC artifacts (including lemmyi's
                       needs proved self-demands) & lowers Bootstrap-Lemmy + lemmyi/*.demand → .core → lemmyc₁, lemmyk₁
Stage 4   lemmyc₁      re-expands forms, re-runs auto proof search on lemmyi/*.demand and lemmyc
                       from source, and natively compiles lemmyc₂ + lemmyi₂
Stage 5   lemmyc₂      natively compiles lemmyc₃ + lemmyi₃
                       (forced-knot gate: lemmyc₂ == lemmyc₃ byte-for-byte, lemmyk₂ verifies all
                        proofs, and lemmyi₃ satisfies every demand in lemmyi/check/*.demand alongside lemmy0)
```

- **Why the forced knot prevents drift:** `lemmy0` does not exist until
  `lemmy0d` compiles `lemmyi/*.demand` at Stage 0b, so `lemmy0` cannot diverge
  from `lemmyi`'s demanded semantics; conversely, `lemmy0d` cannot silently
  miscompile `lemmyi/*.demand`, because Stages 3–5 independently type-check
  `lemmyi/*.demand`, prove its `demand … ∀ …` self-demands and compiler pass
  obligations in `lemmyk`, and differentially cross-check natively compiled
  `lemmyi₃` against `lemmy0`!

### 1. `lemmy0d` and Generated `lemmy0` (`bootstrap/lemmy0d.c`, `bootstrap/lemmy0d_rt.h`, `bootstrap/lemmy0_driver.c`)

`lemmy0d` compiles the pure/executable-demand subset used by `lemmyi/*.demand`
(`type`, `enum` with `where` invariants, checked-once `static` generics with
`[Eq[T]]`, `capability`, `total handler`, pure and MVS `def` bodies with
`let`/`var`/`for`/`if`/`match`/`with` and capturing `fun` closures, `demand def`,
`demand fn … refines …` executed via §6.2 executable-`def` fallback, and
`lemmy0 --check-demands` executing `lemmyi/check/*.demand` — both pure
`needs proved` property demands sampled at Stage 0 before Stage 3's `lemmyk`
and `needs 🎲` executable replay fixtures and `@run_host` / `@run_c99`
smoke tests in `lemmyi/check/c99_refinement.demand`) into strictly conforming
ISO C99 (`<stdint.h>`, `<stddef.h>`, `<string.h>`, `<stdlib.h>`, `<stdio.h>` —
**no** GNU `__int128` and **no** C11 `<stdatomic.h>` required), linked with
`bootstrap/lemmy0_driver.c` to form **`lemmy0`**:

- `lemmy0` parses `.core` ([01-core.md](01-core.md)) into `lemmyi`'s compiled
  `CoreProgram` representation and validates well-formedness (§1.3) by calling
  `lemmyi`'s compiled `check_program` directly, then operates in two modes:
  1. **Compiled `.core → C99` mode** (used in Stages 1–3 for native C99 speed):
     emits portable C99 per basic block lowering registers, pointers, and stack
     frames directly to C99 variables and memory while sharing `lemmyi`'s
     compiled layout and arithmetic/float helpers; and
  2. **Reference oracle interpreter mode (`lemmy0 --rc11` / `lemmy0 --host`)**:
     executes `lemmyi`'s compiled `init_core` and `step_core` directly under
     `@CoreMem.Rc11` (full RC11 weak-memory and byte-level race checking) or
     `@CoreMem.HostC99`.
- `i8..i64`, `iptr`, `ptr` map to `uint8_t..uint64_t` / `uintptr_t`; `i128` maps
  to a two-limb `struct { uint64_t lo, hi; }` helper in `lemmy0d_rt.h`, which
  also provides value-semantic `Nat`, `Int`, `Rat`, `List`, `Set`, `Map`, and
  `Option` runtime helpers for `lemmyi`'s compiled definitions.
- Single-threaded `.core → C99` outputs (used by bootstrap stages `lemmy1`,
  `lemmy2`, `lemmyc`, `lemmyk`) compile as pure ISO C99 with zero `pthreads`
  dependency (refusing `thread.spawn` at runtime unless `-DLEM_PTHREADS` is
  enabled); compiling `lemmy0 -o` output with `-DLEM_PTHREADS -lpthread`
  enables POSIX `pthread_create`/`pthread_join` serialized under a global
  `pthread_mutex_t` (a sound sequentially consistent oracle execution under
  [01-core.md](01-core.md) §1.5), complementing `lemmy0 --rc11` and
  `lemmy0 --host`.

#### Single-thread differential checking

Sample `I = ReplayInput { tcfg, prog, args, responses }` under `replay_input_ok`
(`check_program`, 32- or 64-bit pointers, no `thread.spawn` or `thread.join`,
byte-vector arguments). For every sample the regular test harness must run both
`@observe_host(I)` under `@CoreMem.HostC99` and `@observe_c99(I)` in the
compiled C99 program. Each returns `(List[Event] × Status)` from that execution,
not from the reference. Test-only adapters supply the environment, track single-thread atomic-cell
spans (`partial_atomic_overwrite` on partial plain writes and `data_race` on
mismatched-width overlapping atomics, retiring cells on full plain overwrites),
and capture observations; production code pays no instrumentation cost. Neither stdout
smoke tests nor agreement between fixed probes establishes determinism.
Retain cases with multiple outcomes. Preserve all 15 generated program families
at both widths. Also exercise byte-vector CLI inputs (including embedded NUL
and apostrophe), address-dependent outcomes, failed mapping and short and
failed writes to distinct non-stdout descriptors. Reuse of compiled code
requires identical program, target and build inputs; every invocation still
executes afresh on each runner. Never cache an observation.

Each run starts at response zero. Reserve one `ReplayResponse` at `load.io`
or dispatch to a C extern or built-in `read`, `write`, `open`, `close`,
`clock_ns` or `map`, before checking the operation's preconditions. A
`call.ind` failing address or signature validation (`bad_fnptr`) never
dispatches. Nothing else advances the stream: `map` is silent; `store.io`
and `exit` produce events without taking responses. Ignore environment fields
on the witness tape. Use only the reply fields for this operation (§1.5–1.6):
`sys_ret` fits the signed result width (read/write counts are clipped as in
`step`), bytes are octets, clocks are nondecreasing `u64`, and MMIO and foreign
results have the declared types and arity. Foreign writes undergo Core's
ordered checks, including `Stuck` on invalid access. A valid `map` must return
null iff `map_fail`; placement on success is internal. Ignore unused replies.

For **each** observation independently, require a `ReplayTape` that
`replay_witness` verifies from `init_config` through `step` on `I`: one startup
choice and one per step through the first terminal state. Vary internal choices
only, including addresses, padding, NaN payload, independent permitted input
and output flushing, and any choices admitted by the target's `arch_def`
semantics. Match **all** non-`Silent` events in order, field for field, and
exact terminal status (including code or reason). Neither `Stuck` nor `Trapped`
is a wildcard. This finite-run test does not discharge §7.4.

Capture failures (missing or invalid responses, unsupported operations,
unfinished execution, or compile/harness failure) abort immediately as
inconclusive. Once both captures succeed, validate them and their consumed
responses and run bounded witness search for both before gating. Only a
contradiction for **all** legal tapes refutes the property (§5.4 `Bug`):
`replay_search` currently recognizes a `SysWrite` byte count unequal to
`max(0, ret_code)`. Across those two search results, refutation on either
runner precedes witness-search exhaustion on the other; fail as inconclusive
only when neither capture is refuted. Otherwise return the first verified
witness in a deterministic, versioned candidate order for `(I, observation)`.
Fix the bounds in advance: try the first `attempts` tapes, charging even those
skipped for exceeding `steps` transitions. The regular differential demand
uses 64 attempts and 50,000 steps per attempt. Candidate generation is
subject to the same bounds. Wall time is not a search bound.

Exhaustion without a match (when neither runner is refuted), an unverified
`Matched` witness passed to `@replay_gate`, missing or invalid responses in a
runner, unsupported operations, harness failure or unfinished execution
**fail CI as inconclusive** outside the Boolean property (aborting out-of-band
without returning a Boolean): no pass, redraw, refutation or evidence. Save
each failure's statement/site, seed and draw, exact `I`, runner and versions,
observation (or partial capture and error), search inputs, bounds and result
separately from §5.5 evidence. Replay the saved search without a new draw or
rerunning the program under test. The regular gate must exercise exhaustion
with no candidates, replay its saved failure, independently change each
runner's captured descriptor and write count, and combine a refuted capture on
one runner with an inconclusive capture on the other (exiting as refuted). A
descriptor miss without a witness is inconclusive; an impossible byte count is
refuted.

### 2. Rung-1 Surface (`.lemmy1`) and `lemmy1` (`bootstrap/lemmy1.core`, frozen forever)

`.lemmy1` extends `.core` ([01-core.md](01-core.md)) with **only** five local
syntactic constructs, lowered directly to `.core` by `lemmy1`:

- **DAG file inclusion:** `include "rel/path.lemmy1"` (each path included once).
- **Named `struct` and tagged `enum`:**
  - `struct Name { f0 : T0, … }` lowers to `{T0, …}` with `.fk` → `fieldptr …, k`.
  - `enum Name { V0(T0, …), V1, … }` (non-generic, finite) lowers to
    `{ i32, [M × i64] }` where field `0` is the `0`-based variant tag `i32` and
    field `1` has `M = max(1, ⌈max_variant_payload_bytes / 8⌉)` 8-byte words
    holding the variant payload (`encode_zero` / `alloca` + `fieldptr` / `load` / `store`).
- **Local bindings and mutable stack slots:** `let %x : T = expr` (SSA value)
  and `slot %p : T = init_expr` (`alloca T` + `store`, mutated via `%p.f = expr`
  or `*%p = expr`).
- **Structured control:** `if expr { stmt* } [else { stmt* }]`,
  `while expr { stmt* }` (with `break` / `continue`),
  `match expr { V_k(%x0, …) ⇒ { stmt* } … }`, and `return (expr, …)`.
- **Nested expressions:** arithmetic/comparison operators of
  [04-forms.md](04-forms.md) §4.3 (`+`, `-`, `*`, `/u`, `/s`, `urem`, `srem`,
  `&`, `|`, `^`, `~`, `!`, `<<`, `>>u`, `>>s`, `==`, `≠`, `<u`, `≤u`, `>u`,
  `≥u`, `<s`, `≤s`, `>s`, `≥s`), struct/enum constructors, and `@f(expr, …)`
  calls flattened left-to-right into fresh `%t_k` SSA instructions, alongside
  any raw `.core` instruction.

### 3. `Bootstrap-Lemmy` and `lemmy2` (`bootstrap/lemmy2/*.lemmy1`)

`Bootstrap-Lemmy` is the mechanically enforced subset of full Lemmy in which
`lemmyc`, `lemmyi`, `lemmyk`, and `lemmyd` are authored:

- **Included:** pure `def` / `type` / `enum` / `theorem`, all `demand`
  declarations (`meets safe` included), checked-once high-level `static`
  generics and `class`es, lexical `capability` / `handler` / `tcb handler` / `with` / `cleanup`,
  MVS `shell` over `Alloc`, concrete low-level `fn` specializations with `ghost`/`lin`
  binders and `place`/`resource`, inline and out-of-line proofs backed by stored
  `.lemmy/evidence/*` CIC artifacts, and the **six built-in forms** (`if`,
  `while`, `for`, `match`, `eval`, `defer`) implemented directly in `lemmy2`.
- **Excluded from the compiler's own source files:** user-defined `form`
  declarations (`form … := …`, so `lemmy2` requires no pure-stratum `Elab`
  interpreter to compile `lemmyc`, while `lemmyc₁` itself implements the full
  general `form` engine!).
- **Stage 3 → Stage 4 cross-check:** `lemmy2` computes every obligation's closed
  `stmt_hash` and checks its `.lemmy/evidence/*` CIC artifact with its embedded
  `lean-kernel` checker; Stage 4's `lemmyc₁` then re-runs `form` expansion and
  `auto` proof search from source text to verify that every stored artifact is
  reproduced from source.

### 4. Time Is Reported, Not Gated

No check fails on CPU time. The programs wrapped by the harness in
`bootstrap/check/` each have a CPU budget and a wall-clock timeout;
nothing else the gates run is budgeted or timed, except in the
harness's self-check (`lemmyi/check/bootstrap_budgets.demand`),
where a supervising parent measures each probe's elapsed time,
which the demands bound, and kills any probe still running after
300 ms. `make check` ends by listing every run that went over
its budget, with its CPU time. The timeout stops a hung run and,
outside that self-check, is the only time limit that fails a check.
A note in `lemmyi/check/` that describes cost says why a workload
exists; it demands nothing. Implementers keep the gates fast (the
working target is 20 ms per budgeted run), and review weighs gate time
against `main` ([review.md](../rules/review.md)).
