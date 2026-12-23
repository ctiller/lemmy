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

Against `.lemmy/manifest`, `lemmy commit` classifies conflict sets via
`classify_commit_conflicts` (`lemmyi/store.demand`) over both named declarations
(`ConflictKey.Named(kind, sym)`) and file-ordered anonymous items
(`ConflictKey.Anon(file, ord, kind)` for anonymous `instance`, `demand_prop`,
and `form_use`): `written`
(same key edited differently in `head` and candidate), `read` (edited key whose
used symbol's interface changed in `head`), and `affected` (untouched `head` key
whose used symbol's interface changed in the commit), saving valid conflicting
commits as buildable **`fork`**s (`lemmy checkout --fork F`,
`lemmy commit --resolves F`).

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
and `needs 🎲` differential Stage-0 harness demands over `@run_host` /
`@run_c99` in `lemmyi/check/c99_refinement.demand`) into strictly conforming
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
