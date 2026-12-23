# Lemmy — Language and Toolchain Specification

This file and the eight chapters under `docs/spec/` together form the
normative specification of Lemmy:

| Chapter | Governs |
|---|---|
| [01-core.md](spec/01-core.md) | Erased Core IR (types, layout, instructions, atomics, TCB primitives) and `lemmyi`'s operational semantics |
| [02-provenance-and-places.md](spec/02-provenance-and-places.md) | Linear/fractional memory provenance, mutability, sealed resources, enders, view-based weak-memory rules, and `place` protocols |
| [03-generics-and-effects.md](spec/03-generics-and-effects.md) | Generic sketches and contracts, concrete low-level specializations, lexical capabilities and handlers, and auditable TCB handlers |
| [04-forms.md](spec/04-forms.md) | Typed hygienic `form` elaborators, declarative syntax patterns, tactic forms, and elaborator auto-supply |
| [05-proofs-and-evidence.md](spec/05-proofs-and-evidence.md) | Dependent/refinement logic, automation floor, inline and out-of-line proofs, Lean 4 CIC proof artifact (`lemmyk`), and the evidence ladder |
| [06-demands-and-shells.md](spec/06-demands-and-shells.md) | Human-readable demand files, `meets safe`, self-demands, mutable-value shells, RC+COW lowering over `Alloc`, and representation bundles |
| [07-targets-and-models.md](spec/07-targets-and-models.md) | `X86_64`, `Aarch64`, `SpirV`, and `Wgsl` targets, proof-directed backend codegen, GPU subset, `lower`, and tape-validated machine models |
| [08-codebase-and-bootstrap.md](spec/08-codebase-and-bootstrap.md) | Unified content-addressed store, `.lemmy/manifest` Git round-trip (`ingest` ↔ `checkout-all`), anchored prose, and the C99-rooted live hillclimb |

---

## 1. Architecture Summary

Every higher-level construct in Lemmy — mutable-value shells, representation
bundles, `form` elaborators, parametric generics, lexical capability handlers,
and linear provenance/proof terms — lowers and erases into one narrow waist:
**Erased Core IR** ([01-core.md](spec/01-core.md)).

| Aspect | Specification |
|---|---|
| Human review & safety | Demand files ([06-demands-and-shells.md](spec/06-demands-and-shells.md)): simple, readable data shapes, constraints, properties, self-demands, and total `def` implementation sketches; writing `meets safe` demands grounded proofs, zero traps (`no_trap`), and verified compiler passes. |
| High-level shells | Imperative syntax with mutable value semantics (`let`, `var`, `for`, `while`, `mut` in-out parameters, no hidden pointer aliasing); lowers to Core IR via deterministic RC+COW over `Alloc`. |
| Low-level IR & speed | Deterministic SSA with block parameters, explicit layout, unaligned SWAR/SIMD, `*.ovf` carry/overflow ops, `*.exact` shifts/divs, `bitpack`/`bitunpack`, non-zeroed aggregate padding stores, `fhw.fast.*` opt-in fast-math, and proof-directed backend scheduling; no `undef` and no `poison`. |
| Provenance & mutability | At run time `ptr` is a plain address; statically, erased linear/fractional resources (`p ↦ T v`, `p ↦{q} T v`, `block p n A`, sealed resources with explicit enders) enforce provenance and mutability and inform backend alias/range scheduling. |
| Concurrency | View-based operational weak memory (per-location message histories and thread views, no speculative write promises), paired with `@V` / `Objective` / `Subjective` resource rules, namespace-masked invariants, and `place`s whose operations are `demand fn` contracts refined by ordinary sealed `fn` code. |
| Generics & specialization | Generic sketches, contracts, abstract-machine capabilities, and proofs; concrete low-level implementations satisfy instantiated demands through reusable refinement tactics. |
| Effects & TCB | Lexical capabilities (`fn` and `ctl` members, no escaping continuations). Demands and callers prove against deterministic transparent handlers; runtime environment and hardware handlers (`@Float.Hw`, `@Float.FastMath`, `@Alloc.SysMap`, SIMD extensions, `@Sys.Posix`, `@Thread.Posix`) substitute in as an explicit, auditable TCB. |
| Forms | Untrusted, total, hygienic compile-time elaborators over structured syntax patterns with full access to local SSA types, held linear resources, and proof goals. |
| Proofs & evidence | Native Lemmy dependent/refinement syntax and tactic forms elaborate to a standalone DAG-shared Lean 4 CIC kernel artifact checked by `lemmyk`. Evidence tiers: `refuted < unimplemented < sorry < ⚠️ < ⚠️🎲 < 🎲 < proved`. |
| Store & Git | Every object has an identity hash and an interface hash in the local content-addressed codebase store (`lemmyd`, backing `lemmy commit` and `lemmy checkout`). Checkouts carry `.lemmy/manifest` mapping declarations to database hashes, and canonically formatted Git trees round-trip losslessly (`checkout_all(ingest(T)) == T`). |
| Targets & models | `X86_64`, `Aarch64`, `SpirV`, `Wgsl`; first-class `lower`; compiler passes hold equivalence demands (`🎲` under `--trust=mebro`, `proved` under `--trust=verified`) against `lemmyi` and hardware-validated machine models. |
| Bootstrap | Live in-tree forced-knot hillclimb rooted in portable C99 (`lemmy0d` [portable C99 seed demand compiler: `lemmyi/*.demand` → `lemmy0`] → `lemmy0` [`.core` → C99 glued to `lemmyi`'s compiled semantics] → `lemmy1` [frozen `.core` lowering `.lemmy1`] → `lemmy2` [Bootstrap-Lemmy seed lowerer] → self-hosted `lemmyc`, `lemmyi`, `lemmyk`, `lemmyd` verifying `lemmyi/*.demand`), zero checked-in generated `.core` blobs. |

---

## 2. Shared Lexical and Syntactic Foundation

One lexer, balanced-delimiter reader, and formal grammar (`lemmyi/grammar.demand`,
verified for closure and line-continuation invariants by its own self-demands)
governs all Lemmy code files (`.lemmy`, `.demand`, `.lemmy1`, and `.core`).
Where syntax summaries in `docs/spec/` abbreviate a production,
`lemmyi/grammar.demand` is the single normative grammar.

### 2.1 Text, Lines, and Anchored Notes

Source text is UTF-8 with `U+000A` (`LF`) line endings. Spaces (`U+0020`) and
tabs (`U+0009`) separate tokens and carry no indentation meaning.

Statements, instructions, and declaration items terminate at `LF`, except when:

1. the line ends when the innermost unclosed delimiter is `( … )`, `[ … ]`,
   `⟨ … ⟩`, `⌜ … ⌝`, or `⟦ … ⟧` (whereas `{ … }` re-enables `LF` termination
   inside nested blocks and `match` arms, and an `LF` *before* an opening `(`,
   `[`, or `⟦` terminates the preceding item rather than starting a postfix call
   or index across lines);
2. the line ends immediately after a binary operator, `|`, `,`, `→`, `⇒`, `:=`,
   `=`, `/`, `then`, `else`, or `with`; or
3. the next non-empty, non-note line begins with `|` or a clause-continuation
   keyword or token (`:`, `ghost`, `lin`, `→`, `⇒`, `/`, `∀`, `∃`, `mask`,
   `unwind <label>`, `cleanup`, `catch`, `requires`, `ensures`, `decreases`,
   `inv`, `commits`, `give`, `take`, `refines`, `fills`, `under`, `meets`,
   `where`, `needs`, `by`, `handle`, `to`, `then`, `else`, `as`, `sealed`,
   `ends`, `start`, `on`, `close %name`, `write while`, or `read from` —
   excluding dotted instructions `ghost.alloc`, `inv.alloc`, `unwind.resume(…)`,
   and terminator `unwind(…)`). Declaration, statement, and `lower` headers
   ending before a `{ … }` body also permit an `LF` immediately before `{`.

Semicolons never terminate statements.

Outside string literals, `;` begins an **anchored inline note** extending to
`LF` ([08-codebase-and-bootstrap.md](spec/08-codebase-and-bootstrap.md) §8.3):

- `; text` — current anchored note on the preceding declaration or statement
  (or the next declaration when `;` is the first token on its line).
- `;! text` — due anchored note whose target changed since last review. A
  literal note body starting with `!` is written `; \!…`.

There are no unanchored comments. Outside string literals and `;` notes,
`⚓target` (`⚓path#slug`, `⚓@path`, or `⚓path`, where target characters are ASCII
alphanumerics and `_ - . / # @`) is a **first-class prose-code anchor annotation
token** permitted anywhere in the token stream without `;`: it attaches to the
adjacent or enclosing AST node's presentation/anchor table, is validated on
commit, and is stripped before §2.1 line-continuation filtering and syntactic
parsing (`lemmyi/grammar.demand` `strip_anchors`).

### 2.2 Canonical Unicode Notation

Lemmy has one canonical spelling for logical, resource, type, and evidence
constructs:

```text
→   signature / function arrow          ⇒   shift / match / rewrite arm
↔   logical equivalence                 ∀ ∃ universal / existential quantifiers
∧ ∨ ¬   conjunction / disjunction / not == ≠ ≤ ≥   equality / comparisons
∈ ∪ ⊤ ∅ set / mask / row operations     ×   array [N × T] and vector ⟨N × T⟩
↦   exclusive points-to                 ↦{q} fractional points-to (0 < q ≤ 1)
↦ₐ{V} atomic points-to (history H)      ↦□   permanently frozen read-only points-to
∗   separating conjunction (U+2217)     ⟦T⟧  mathematical value denotation of T
⌜P⌝ pure proposition in Res             ▷   step-indexed guard for invariants
⚠️  per-site runtime check              🎲  checked-in property-test evidence
⚓  prose-code anchor
```

`lemmy fmt` normalizes bare `U+26A0` without `U+FE0F` to `⚠️` (`U+26A0 U+FE0F`).
Across all strata (pure, demand, shell, typed SSA, and forms), `==` is equality
(both propositional and decidable boolean equality) and `=` is strictly
declaration, binding, or MVS assignment (`let x = e`, `var x = e`, `x = e`,
`%r = instr`, `global @g = init`), avoiding any ambiguity inside unified
`def`/`shell` blocks.

### 2.3 Disjoint Sigils, Dot Projection, and Namespaces

`.` is a standalone punctuation token (never part of `ident`), separating
qualified module/type paths (`Block.valid`, `@Lock.acquire`), field/method
projections (`%p.f1`, `a.b[0].c`, `title.isEmpty`), and tag symbols (`.O2`, `.x`).

Sigils partition binding classes across every layer without ambiguity:

1. **`%ident` (SSA local binder)** — used in low-level executable and resource
   telescopes for machine values (`%x : i64`), linear resources (`lin %o : R`),
   and SSA ghost bindings (`ghost %h : P`; pure-style `ghost (n : Nat)` without
   `%` is also permitted for ghost type/value parameters). `%` is never an
   operator; integer remainder is spelled `urem` / `srem` in low-level code and
   `rem` / `mod` in shells and specs.
2. **`@path` (executable, shell, handler, or global memory symbol)** — names
   every `fn @f`, `shell @f`, `demand fn @f`, `handler @H`, `tcb handler @H`,
   and `global @g` (where `path = ident ("." ident)*`, e.g., `@parse`,
   `@Lock.acquire`, `@Float.Soft`, `@Fs.InMemory`).
3. **`path` / `ident` (types, pure definitions, forms, labels, fields, and
   shell locals)** — names `type`, `enum`, `def`, `theorem`, `bundle`,
   `capability`, `choices`, `trace`, `place`, `resource`, `form`, basic-block
   labels, struct fields, and local variables inside pure definitions, `form`
   bodies, and high-level shells.
4. **`?ident` (metavariable / proof hole)** — outside `by`/`proof` bodies,
   names an implicitly bound existential witness slot in an instruction's
   `using` clause or resource/signature goal (`Readable R %p T A ?v`, binding
   `%v = ?v` on `load`; any unbound or under-constrained witness rejects
   type-checking). Inside `by` and `proof` bodies
   ([05-proofs-and-evidence.md](spec/05-proofs-and-evidence.md) §5.4), `?_` and
   every `?name` are unconditionally independent non-aborting authoring holes
   that report their goal state and fail checking.
5. **`.ident` (symbol literal)** — names a `Symbol` constant (`.x`, `.O2`).
6. **`name#hex` (hash pin)** — pins `@path#hex` or `path#hex` to a specific
   content-addressed object hash ([08-codebase-and-bootstrap.md](spec/08-codebase-and-bootstrap.md) §8.1).

Grammar common to identifiers and literals (`""` is a valid empty `String`
literal in pure and shell code, and rejected only as a `.core` `[N × i8]` array
initializer where `N ≥ 1`):

```text
letter     = "A".."Z" | "a".."z" | "Α".."Ω" | "α".."ω"
ident      = (letter | "_") (letter | digit | "_" | "'")*
path       = ident ("." ident)*
ssa_name   = "%" ident
sym_name   = "@" path
meta_name  = "?" ident
symbol_lit = "." ident
hash_pin   = "#" hexdigit{8..64}
int_lit    = ["-"] digit ("_" | digit)* | ["-"] "0x" hexdigit ("_" | hexdigit)*
float_lit  = ["-"] digit ("_" | digit)* "." digit ("_" | digit)* [("e"|"E") ["+"|"-"] digit+]
           | "0f32:" hexdigit{8} | "0f64:" hexdigit{16}
str_lit    = '"' (utf8_char_no_quote_bs_lf | "\n" | "\t" | '\"' | "\\" | "\x" hexdigit hexdigit)* '"'
           | '"""' ["\n"] raw_utf8_no_triple_quote '"""'
```

Triple-quoted `""" … """` is a multiline raw string literal: it performs no
backslash escaping, strips one immediate `LF` after the opening `"""` if
present, and produces a single `str_lit` token so embedded newlines never
trigger §2.1 statement termination.

---

## 3. Layering and Erasure Overview

A Lemmy codebase spans four logical strata sharing one store:

1. **Pure and specification stratum** ([05-proofs-and-evidence.md](spec/05-proofs-and-evidence.md)):
   dependent types, `def` (both functional expressions and total MVS
   implementation sketches), `enum`, `type`, `theorem`, and CIC proof terms
   checked by `lemmyk`. Total and erased from machine code.
2. **Demand and shell stratum** ([06-demands-and-shells.md](spec/06-demands-and-shells.md)):
   human-readable interface contracts, `meets safe` gates, self-demands,
   representation `bundle`s, and imperative mutable-value `shell` functions
   lowering to Core IR via deterministic RC+COW over `Alloc`.
3. **Typed low-level stratum** ([02-provenance-and-places.md](spec/02-provenance-and-places.md),
   [03-generics-and-effects.md](spec/03-generics-and-effects.md),
   [04-forms.md](spec/04-forms.md)): `form`-elaborated, concretely specialized,
   capability-typed SSA functions carrying `ghost` propositions and `lin`
   resources (`Res`) over raw pointers and `place`s; generic proofs remain
   available to establish each specialization’s refinement obligations.
4. **Erased Core IR** ([01-core.md](spec/01-core.md)): monomorphic, form-free,
   handler-lowered, ghost-free SSA executed by `lemmyi` and compiled by
   `lemmy0` (generated from `lemmyi/*.demand` by `lemmy0d` in portable C99 → C99)
   and `lemmyc` (with pre-erasure proof metadata → `X86_64`, `Aarch64`, `SpirV`,
   `Wgsl`).

---

## 4. Normative Demand Semantics (`lemmyi/*.demand`)

Wherever semantics can be stated in Lemmy's human-readable demand language
rather than prose, the `.demand` files under `lemmyi/` are the single normative
definition:

- `lemmyi/grammar.demand` — shared token classes, `⚓` annotation stripping,
  §2.1 line-continuation rules, §8.3 GitHub-Flavored Markdown heading
  slugification, and the closed multi-layer formal grammar;
- `lemmyi/ast.demand`, `lemmyi/layout.demand`, `lemmyi/ops.demand`,
  `lemmyi/mem.demand`, `lemmyi/step.demand`, and `lemmyi/lemmyi.demand` — Erased
  Core IR syntax, layout, byte encoding, static well-formedness, arithmetic and
  IEEE-754/`fhw.fast.*`/`arch.*` evaluation, `CoreMem` + `@CoreMem.Rc11` weak
  memory, and operational stepping;
- `lemmyi/check/{grammar,store,layout_ssa,ops_float,rc11_concurrency,c99_refinement}.demand`
  — sharded checked-assumption demand files (one file per domain assumption,
  replacing separate external test suites);
- `lemmyi/store.demand` — `.lemmy/manifest` note-due transitions (`;` ↔ `;!`),
  hash-preserving rename detection, and `written` / `read` / `affected` commit
  conflict classification.

At Stage 0 of the bootstrap
([08-codebase-and-bootstrap.md](spec/08-codebase-and-bootstrap.md) §8.4), the
portable C99 seed demand compiler `lemmy0d` compiles `lemmyi/*.demand` directly
into `lemmy0` (and checks its self-demands via `lemmy0 --check-demands`) to
start the hillclimb; at Stages 3–5, `lemmy2`, `lemmyc`, and `lemmyk` prove
`lemmyi/*.demand`'s self-demands, compile the native self-hosted `lemmyi`
oracle, and cross-check it against `lemmy0` — tying the hillclimb into a forced
knot. Where prose elsewhere in this specification and `lemmyi/*.demand` ever
disagree, `lemmyi/*.demand` governs and the prose is a defect.
