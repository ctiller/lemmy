# 6. Demand Files, Mutable-Value Shells, and Bundles

Low-level SSA, linear resource threading, and CIC proof terms are optimized for
automated generation and mechanical checking. **Demand files** play the
complementary role: they are the **human review and safety-control surface** of
a Lemmy system.

---

## 6.1 Design Mandate: Human Readability, Easy Safety, and Self-Demands

1. **Simple for humans to read and review:** A demand file states data-structure
   shapes and constraints, required properties of an implementation, and
   implementation sketches in plain, concise notation free of SSA `%` binders,
   raw pointer arithmetic, resource `shift`s, and tactic scripts. A human
   reviewer must be able to read a demand file directly and judge whether the
   system being asked for is the right one.
2. **Demanding generated code safe in two words (`meets safe`):** Any user can
   require end-to-end memory safety, data-race freedom, arithmetic/UB safety,
   programmatic trap freedom (`no_trap`), and mechanically verified machine-code
   generation on any function — including `@main` using standard OS/allocator
   `tcb handler`s — simply by writing `meets safe` (or `meets safe, total` for
   guaranteed termination) on its demand (§6.2).
3. **Separating required properties from implementation sketches — replacing
   separate test suites:** A demand file cleanly separates **what must be true
   of any implementation** (`demand def` / `demand fn` interfaces paired with
   `demand <prop> ∀ …` and `demand <prop> ∃ …` properties, including direct
   calls to `@fn(…)` implementation entrypoints, unbounded quantification `∀ x`,
   and exhaustive finite-domain quantification `∀ pat ∈ cases` over multiline
   `""" … """` inputs) from optional **`def` reference implementation
   sketches**. Separate ad-hoc test directories and shell harnesses are
   unnecessary: acceptance, rejection, differential, and round-trip checks are
   authored directly as `demand` declarations alongside the interface they
   govern, while simultaneously acting as **self-demands** over any `def`
   sketches (`needs proved` by default, or `needs 🎲(samples := 100_000)`).

Example of a complete human-readable demand file:

```text
; 1. Data shapes and constraints
demand type Doc {
  title  : String
  blocks : List[Block]
  ..                                    ; open: implementation may add private fields
  where ¬title.isEmpty ∧ blocks.all(Block.valid)
}

enum Block {
  Heading(level : i8, text : String)    where 1 ≤ level ∧ level ≤ 6
  Para(text : String)
  Code(lang : String, body : String)
}

def Block.valid(b : Block) → Bool {
  match b {
    Heading(_, t) ⇒ ¬t.isEmpty
    Para(t)       ⇒ ¬t.isEmpty
    Code(_, _)    ⇒ true
  }
}

demand bundle BorrowedDoc   models (d : Doc)
demand bundle MaybeOwnedDoc models (res : Option[Doc])

; 2. Demanded operations and properties of the implementation (separated from sketches)
demand def parse_spec(text : Bytes) → Option[Doc]
demand def render_spec(doc : Doc) → Bytes

demand Block.valid(b) ∃ b
demand parse_spec(render_spec(d)) == some(d) ∀ d
demand match parse_spec(bs) { some(_) ⇒ true, none ⇒ true }
  ∀ bs
  needs 🎲(samples := 50_000)

demand fn @parse(text : Bytes as Slice[i8]) → (res : Option[Doc] as MaybeOwnedDoc) / { Alloc, Oom }
  refines parse_spec(text)
  meets   low_level, safe, total

demand fn @render(doc : Doc as BorrowedDoc, mut out : Bytes as Buffer[i8]) → () / { Alloc, Oom }
  ensures out == old(out) ++ render_spec(doc)
  meets   low_level, safe, total

; 3. Reference implementation sketches (may reside in a separate file; checked against all demands above)
def parse_spec(text : Bytes) → Option[Doc] { … }
def render_spec(doc : Doc) → Bytes { … }
```

---

## 6.2 Five Axes of Fine Control and the `meets safe` Gate

A demand file dials implementation freedom and safety independently across five
axes:

1. **Data shape and layout openness:**
   - Abstract (`demand type Handle`): hides all fields and layout.
   - Partially open (`demand type Doc { title : String, .. where ¬title.isEmpty }`):
     requires specific fields and invariants while leaving backing representation
     open. Every concrete `type Name { … }` completion incurs an automatic
     `proved` **inhabitation obligation** (`∃ (x : Name), true`), preventing
     contradictory invariants. Self-demands over an open `demand type` quantify
     universally (`∀ (d : Doc), …`) using its demanded fields and invariants.
   - Closed exact machine layout (`packed type Header { tag : i8, len : i32 }`
     or field `@align(64)`): pins exact byte offsets and alignment.
2. **Parameter and ABI representation:**
   - Unpinned high-level types (`demand fn @cli(args : List[String]) → i32 / { Os, Alloc, Oom }`):
     uses the managed RC+COW shell representation.
   - Pinned representation bundles (`text : Bytes as Slice[i8]`, or open
     `demand bundle BorrowedDoc`): fixes register/pointer signatures and linear
     ownership modes (§6.4).
   - Direct low-level SSA signature (`demand fn @clear_page(%p : ptr) …`, plus
     `export "C" "sym"` when C ABI export is required).
3. **Behavioral specificity:**
   - Relational `requires` / `ensures` contracts (`old(x)` denotes entry value
     of `mut x`);
   - `def` sketch with `choices` capability holes (§6.5);
   - Deterministic `def` sketch (`refines S`), optionally modulo a `trace` fold
     (`under Stdio.Buffered`) or verified over a transparent test handler
     (`with @Fs.InMemory(init)`);
   - Concurrent `place` protocols ([02-provenance-and-places.md](02-provenance-and-places.md) §2.5),
     whose `demand fn`s specify atomic `commits (s ⇒ s')` and `give` / `take`
     transitions over `P.State %p s`, refined by ordinary sealed `fn` code.
4. **Capability row bounds:** Because `/ {}` grants zero ambient authority,
   omitting `Alloc` forbids heap allocation, omitting `Float` forbids
   floating-point effects, and omitting `Sys` forbids system calls. Every
   runtime `tcb handler` reachable from `@main` is listed in the build's TCB
   Audit Manifest ([03-generics-and-effects.md](03-generics-and-effects.md) §3.4).
5. **Implementation, safety, and evidence gates (`meets`):**
   - **`safe`**: shorthand for **`proved, no_trap, verified_codegen`**:
     - `proved`: every obligation reachable from `@f` (memory provenance,
       bounds, alignment, mutability, race-freedom, arithmetic/shift safety, and
       contracts — including `tcb handler` proofs against `lemmyi`'s §1.6
       built-in host primitives, [05-proofs-and-evidence.md](05-proofs-and-evidence.md) §5.1)
       must be **grounded**;
     - `no_trap`: forbids explicit `trap` terminators as well as `⚠️` and `⚠️🎲`
       runtime-check traps anywhere in `@f`'s transitive call graph (allocation
       exhaustion unwinds cleanly via `Oom.oom` or returns `Option`/`Result`,
       leaving physical hardware stack-probe exhaustion `Trapped` in
       [07-targets-and-models.md](07-targets-and-models.md) §7.4 as the sole
       hardware resource boundary);
     - `verified_codegen`: pins compilation and `lower` of `@f` to
       `trust := verified` and `facts := Proved`, refusing code generation
       unless every compiler pass and target backend lowering `@f` has a
       **grounded** equivalence proof against `lemmyi` and the target machine
       model!
   - **`no ⚠️`**: forbids implicit/per-site `⚠️` and `⚠️🎲` check branches while
     still allowing explicit `trap` in low-level fault handlers when `safe` is
     not requested.
   - **`total`**: requires proved termination (`decreases`) on `@f` and all
     transitive callees.
   - **`low_level`**: requires an explicit low-level `fn` implementation.
   - **`🎲(samples := N [, gen := G])`**: minimum property-test evidence floor.

### Demand Syntax, Meeting, and Refining a Demand

```text
demand_decl   = "demand" ["packed"] "type" ident static_params ["{" field_decl* [".."] ["where" term] "}"]
              | "demand" "enum" ident static_params ["{" variant_decl* [".."] "}"]
              | "demand" "bundle" ident static_params "models" "(" param_list ")"
              | "demand" "def" path static_params "(" [param_list] ")" "→" term ["/" row]
                ["requires" term] ["ensures" term]
              | ["export" [abi_tag] str_lit] fn_attr* "demand" "fn" sym_name static_params
                "(" [demand_params] ")" [fn_ghost_lin] "→" demand_ret ["/" row]
                [fn_clauses] ["refines" term ["under" path] ["with" handler_expr ("," handler_expr)*]]
                ["meets" gate ("," gate)*]
              | "demand" term (("∀" | "∃") quant_binders)* ["where" term]
                ["needs" ("proved" | fuzz_gate)]

quant_binders = quant_binder ("," quant_binder)*
quant_binder  = pat "∈" term | (ident | sym_name | ssa_name) [":" term] | "(" param_list ")"
demand_params = demand_param ("," demand_param)*
demand_param  = ["mut" | "consume"] ident ":" type ["as" type]
              | ssa_name ":" type
demand_ret    = type ["as" type]
              | "(" [demand_param ("," demand_param)*] ")"
              | "ret" "(" [ssa_name ":" type ("," ssa_name ":" type)*] ")" [fn_ghost_lin]
fn_ghost_lin  = ["ghost" "(" param_list ")"] ["lin" ["borrow"] "(" ssa_name ":" term ("," ssa_name ":" term)* ")"]
fn_clauses    = ["mask" term] ["requires" term] ["ensures" term] ["decreases" term]
                ["commits" "(" term ")"] ["give" term] ["take" term]
row           = "_" | "{" [type ("," type)*] ["|" ident] "}"
handler_expr  = sym_name specialization_args ["(" [arg_expr ("," arg_expr)*] ")"]
arg_expr      = ["mut"] expr
fuzz_gate     = "🎲" ["(" fuzz_opt ("," fuzz_opt)* ")"]
fuzz_opt      = ("samples" | "seed" | "gen") ":=" term
gate          = "safe" | "proved" | "no_trap" | "verified_codegen" | "no" "⚠️" | "total" | "low_level" | fuzz_gate
```

Each `demand` and its implementing definition record their own `decl` row
(`kind=demand` and `kind=def`, each with its own `file`, `ord`, `hash`, and
`pres`; anonymous `demand <prop> [(∀|∃) …] [where G]` assertions record
`kind=demand_prop sym=_` `decl` rows with `file`, `ord`, `hash`, and `pres` plus
a linked `stmt` evidence row, with `needs` defaulting to `proved` when omitted,
binder types inferred from `<prop>` and `G` when unannotated, bounded binders
`pat ∈ xs` quantifying exhaustively over every matching element of `xs`,
quantifiers wrapping outermost-first left-to-right, `where G` desugaring to
`G → <prop>` under `∀` and `G ∧ <prop>` under a trailing `∃`, and `@fn(…)` calls
inside `<prop>` denoting the demanded implementation's observed result) in
`.lemmy/manifest` ([08-codebase-and-bootstrap.md](08-codebase-and-bootstrap.md) §8.2),
so demands and implementations round-trip identically whether co-located or split
across files:

- **Generic demand instances:** A generic `demand fn @f static (…)` describes
  a family of contracts. `fn @f[args]` supplies one concrete instance under
  [03-generics-and-effects.md](03-generics-and-effects.md) §3.1. Calls, evidence,
  and `meets` gates resolve per instance; generic specification correctness
  does not establish implementation availability. A selected explicit instance
  takes precedence over the sketch fallback. Multiple concrete candidates must
  be resolved to one selected definition hash per instance in a build.
- **Executable `def` fallback:** When `demand fn @f` has unpinned or concrete
  bundles, names `refines S`, and no selected `shell @f` or `fn @f` implements
  the requested instance, `@f` runs
  via `S` (lowered as a shell using `Alloc` from `@f`'s row, §6.3; if `S`
  allocates heap values and `@f`'s row lacks `Alloc`, executable fallback is
  unavailable until a non-allocating `fn @f` is supplied). This fallback does
  not satisfy `meets low_level`; its resulting concrete lowering must still
  meet every other demanded gate.
- **Liskov contract refinement:** After substituting the selected static
  arguments, an implementing `fn @f` or `shell @f` matches
  the demanded machine/bundle signature, may declare `ρ_impl ⊆ ρ_demand`, may
  weaken preconditions (`P_demand → P_impl`, `proved`), and may strengthen
  postconditions (`Q_impl → Q_demand`, `proved`).
- **`Oom` and unhandled `ctl` capabilities under `refines S`:** When `demand fn @f`
  declares `/ ρ_demand` containing `Oom` (or another `ctl` capability absent
  from a pure `/ {}` sketch or `trace` `S`), `refines S` requires every normal
  return of `@f` to satisfy `S` (and every event sequence emitted prior to
  unwinding to be a valid prefix of `S` when `S` is a `trace`), while permitting
  `Oom.oom` unwinding at any `Alloc` site; forbidding `Oom` unwinding removes
  `Oom` from `/ ρ_demand`.

---

## 6.3 Pure `def` Implementation Sketches vs. Executable `shell`s (MVS)

Pure `def`s ([05-proofs-and-evidence.md](05-proofs-and-evidence.md) §5.1) and
`shell @f` bodies share one imperative mutable-value-semantics (MVS) surface
syntax — eliminating any separate `sketch` keyword — while differing cleanly in
totality and `Alloc` authority:

- **`def name(…)` (pure definition / implementation sketch):** Always **total**
  and **`no_trap`** (`for` loops iterate finite collections; `while` loops
  require a proved `decreases` measure; `⚠️` and `trap` are forbidden). Whether
  written as a functional expression or an MVS block (`var`, `for`, `while`,
  `mut` parameters, `with @H(mut s)`), a `def` desugars to a pure mathematical
  state-passing function in CIC and requires **no** `Alloc` capability in its
  row (`/ {}` unless parameterized by `choices`, `CoreMem`, or traced world
  capabilities).
- **`[total] shell @name(…)` (executable high-level function):** Names an `@path`
  executable symbol ([SPEC.md](../SPEC.md) §2.3); `total` is opt-in, `⚠️` is
  allowed unless gated by `no ⚠️` / `no_trap` / `safe`, and any `shell`
  constructing or mutating heap-backed values (`List`, `Map`, `Set`, `Bytes`,
  `String`, recursive ADTs, multi-limb `Nat`/`Int`) must list `Alloc` (and `Oom`
  if unhandled on allocation failure) in its `/ { … }` row.

### Syntax

(`def_decl` and `param_list` are defined in
[05-proofs-and-evidence.md](05-proofs-and-evidence.md) §5.1; full formal
productions in `lemmyi/grammar.demand`.)

```text
shell_decl   = ["total"] "shell" sym_name static_params "(" [param_list] ")" "→" type ["/" row]
               ["requires" term] ["ensures" term] ["decreases" term] block
block        = "{" shell_stmt* "}"
bundle_decl  = "bundle" ident static_params "models" "(" param_list ")" "{"
                 "machine" "(" [("var" | "") ssa_name ":" type ("," ["var"] ssa_name ":" type)*] ")"
                 ["ghost" "(" param_list ")"]
                 ["lin" "(" ssa_name ":" term ("," ssa_name ":" term)* ")"]
               "}"
choices_decl = "choices" ident static_params "{" mvs_member* "}"
trace_decl   = "trace" path static_params "for" type "models" "(" param_list ")" "{"
                 ("start" ":=" term)?
                 ("on" ident "(" [param_list] ")" ("→" ident | "collapse" term) "⇒" term)*
               "}"

shell_stmt  = "let" pat [":" type] "=" expr
            | "var" ident [":" type] "=" expr
            | lval ("=" | "+=" | "-=" | "*=") expr
            | if_stmt
            | "while" expr ["inv" term] ["decreases" term] block
            | "for" ident "in" expr ["inv" term] block
            | "match" expr "{" (pat ("|" pat)* "⇒" (block | expr))+ "}"
            | "with" handler_expr ("," handler_expr)* block ["catch" "(" ident ")" "⇒" block]
            | "defer" block
            | "assert" term ["by" proof | "⚠️" | "🎲" | "⚠️🎲"]
            | "return" [expr]
            | "break" | "continue"
            | expr
if_stmt     = "if" expr block ["else" (block | if_stmt)]
lval        = ident ("." ident | "[" expr "]")*
```

- **`for` iterables:** `lo .. hi` half-open integer ranges, `List[T]`, `Bytes`,
  `Set[T]` (ascending order), and `Map[K, V]` (key-ordered `(K, V)` pairs).
- **`with` / `catch`:** catches `unwind(v)` from the installed `@handler`,
  running active `defer` blocks and RC decrements along all unwind edges.
- **Disjoint `mut` root paths:** Every `mut` argument writes `mut` at the call
  site (`@append_block(doc, mut buf)`), and all `mut` arguments (plus any read
  argument sharing a root with a `mut` argument) in one call must have
  **syntactically disjoint root paths** (`@swap_fields(mut s.x, mut s.y)` valid;
  `@f(mut a, mut a)` or `@swap(mut a[i], mut a[j])` rejected).
- **Deterministic RC + COW lowering:** Fixed scalars and 63-bit tagged small
  `Nat`/`Int` (`lsb = 1`) live in registers; heap containers allocate
  `{ rc : i64, len : i64, cap : i64, data… }` via `Alloc`, mutating in place
  when `rc == 1` and cloning via `Alloc.alloc` when `rc > 1`.

---

## 6.4 Representation Bundles

```text
bundle Slice static (T : MType) models (xs : List[⟦T⟧]) {
  machine (%p : ptr, %n : iptr)
  ghost   (q : Frac, %hlen : xs.length == u(%n))
  lin     (%o : %p ↦{q} [T] xs)
}

bundle Buffer static (T : MType) models (xs : List[⟦T⟧]) {
  machine (var %p : ptr, var %len : iptr, var %cap : iptr)
  ghost   (rest : List[⟦T⟧],
           %hl : xs.length == u(%len),
           %hc : u(%len) + rest.length == u(%cap))
  lin     (%o : %p ↦ [T] (xs ++ rest),
           %b : Alloc.Block %p (u(%cap) · stride(T)) (align(T)))
}
```

Where `Alloc.Block %p 0 A` is `⌜%p == null⌝` (supporting empty 0-capacity
buffers), and `var %p, var %len, var %cap` allows growing callees to return
reallocated pointers and capacities:

| Signature position | Machine parameters / results | Ghost & linear expansion |
|---|---|---|
| Borrowed `a : M as B` | `B`'s machine binders as inputs | `a : M`, `B`'s ghost & `lin borrow` binders (returned unchanged on `ret`) |
| Mutable `mut a : M as B` | `B`'s machine binders as inputs; `var` binders returned as outputs | `a : M`, ghost & exclusive `lin` (`q = 1`) inputs; returns `a' : M` and `B`'s `ghost`/`lin` binders at `a'` and updated `var` outputs |
| Consumed `consume a : M as B` | `B`'s machine binders as inputs | `a : M`, `B`'s ghost & `lin` binders consumed; nothing returned |
| Result `→ (r : M as B)` | `B`'s machine binders as outputs | returns `r : M` and `B`'s `ghost` & `lin` binders at `r` |

Low-level-to-low-level calls pass raw bundle registers directly with zero
overhead; shell-to-low-level calls bridge automatically via `B.from_shell` /
`B.to_shell` (zero-copy loan on `Slice[T]`, unique COW buffer loan on `Buffer[T]`).

---

## 6.5 `choices` Holes and Observational `trace` Handlers

```text
choices SortChoices static (T : VType) [Ord[T]] {
  fn cutoff() → Nat
  fn pivot(xs : List[T]) → Nat        requires ¬xs.isEmpty ensures result < xs.length
  fn small(xs : List[T]) → List[T]    ensures Sorted(result) ∧ Perm(result, xs)
}
```

Self-demands quantify universally (`demand (with @h { … }) ∀ (@h : Lawful[SortChoices[T]])`);
an implementing `fn` names `fills SortChoices[T] by @median3_tuned` and proves
refinement against that transparent handler.

For world-facing capabilities (`Stdio`, `Net`), `trace` folds specify
observational equivalence (`on op(args) → ans ⇒ step` preserving external
answers for 1-to-1 traces, or `on op(args) collapse c ⇒ step` collapsing
per-call return values to `c` so buffered implementations may coalesce/split
operations), checked for syntactic totality over all operations called by the
sketch and proved via erased history tokens `C.did t`.
