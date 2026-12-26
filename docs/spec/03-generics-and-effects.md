# 3. Sketch Generics, Low-Level Specializations, and Effects

Generics belong to specifications, sketches, and proof construction. Executable
low-level machinery consists of concrete specializations, connected to those
specifications by checked refinement proofs. Lexical capabilities describe the
abstract machines used by sketches; concrete handlers and their callers lower
to Erased Core IR ([01-core.md](01-core.md)).

---

## 3.1 Generic Contracts and Concrete Implementations

Pure `def`s, `theorem`s, `shell`s, demands, capability declarations and their
members, MVS handlers, types, classes, resources, place protocols, bundles, and
forms may declare **static parameters** and **type-class constraints**:

```text
static_params = ("static" static_binder+ | "[" [ident ":"] term "]")*
static_binder = "(" ["ghost"] ident ":" term ("," ["ghost"] ident ":" term)* ")"
specialization_args = ["[" term ("," term)* "]"]
class_decl    = "class" ident static_params "{" field_decl* "}"
instance_decl = "instance" [ident ":"] type static_params "{" (ident ":=" term)* "}"
```

Type-class resolution enforces **global coherence**: at most one `instance` may
exist for any `(Class, canonical_static_args)` key in a build (duplicate or
overlapping instances reject compilation). Class constraints (`[Eq[T]]`) are
excluded from this key. Evaluate only **closed** subterms (containing no
declaration binders) to canonical ground values before forming the key; do not
unfold open `def` calls or open operators. Heads must be well-sorted first-order patterns of declaration binders,
canonical ground values, and free nominal/built-in constructors (evaluating
closed `Nat.zero`/`Nat.succ` to canonical naturals while rejecting open
`Nat.succ(n)`, dependent `(x : A) → B(x)`, refinement-type arguments, open
refinement constructors `⟨v, pf⟩`, non-head `static` binders, non-class `[…]`
parameters, and extra sort narrowing, level equalities, or refinement
predicates not already enforced by the class and head constructors under §5.5's
non-cumulative universes; see [§8.1](08-codebase-and-bootstrap.md) for the exact
canonical-key, proof-irrelevance, and expected-sort rules). For `R` on two `Nat`s,
`R[2, 2 mod 2]` and `R[2, 0]` have one key;
`instance R[n, n mod 2] static (n : Nat) { }` rejects at elaboration.

### Type Universe Kinds (`MType`, `VType`, and `ghost Type u`)

- **`MType`** — machine types ([01-core.md](01-core.md) §1.2), exposing
  computable `T.size`, `T.align`, and `T.stride` once instantiated.
- **`VType`** — runtime-reified value types (`MType ⊂ VType`, plus high-level
  shell value types `Nat`, `Int`, `Bytes`, `String`, `List[T]`, `Map[K, V]`,
  `Set[T]`, `Option[T]`, `Result[T, E]`, records `type`, and `enum` ADTs). Every
  concrete `T : VType` has a layout and RC destructor descriptor.
- **`ghost (A : Type u)`** — erased logical type parameters used strictly inside
  specifications, `Res` predicates, and theorems.

Generic declarations are checked symbolically at their definition sites.
This establishes the generic contract, sketch, or theorem; it does not promise
an available low-level implementation for every instantiation.

### Abstract Machines as Capabilities

A sketch expresses its required operations as capability methods with
`requires` / `ensures` contracts. Shared mathematical models and laws describe
the relationships between operations; a handler invariant connects those models
to concrete state. For example:

```text
class Ordering static (T : VType) {
  lt     : T → T → Prop
  strict : StrictWeakOrder[T](lt)
}

capability Compare static (T : VType) (order : Ordering[T]) {
  fn less(a : T, b : T) → Bool
    ensures result == true ↔ order.lt(a, b)
}
```

A generic sorting sketch can reason under `Compare[T, order]` without choosing
signed, unsigned, or floating-point instructions. Alternatively, a collection
capability may expose indexed reads, comparisons, and swaps against a shared
sequence model, hiding element representation entirely. Each call must meet its
method precondition; the caller may use its postcondition and declared laws.
Handlers must establish those contracts and preserve their invariant on every
permitted exit (§3.2). Method contracts alone imply no additional algebraic laws.

### Low-Level Specialization Boundary

Low-level `fn`s, SSA handlers and their executable methods, and `impl place`
declarations have **no static binders or class constraints**. Functions,
methods, and place implementations identify concrete generic instances with
`specialization_args`; all machine types, layouts,
instruction choices, and capability arguments must be concrete when their
bodies are checked. Ghost parameters, universal contracts, and linear resource
predicates remain available, but erased inputs cannot determine executable
instructions, layouts, or effects.

```text
demand fn @identity static (T : MType) (%x : T) → ret(%r : T) / {}
  ensures %r == %x
  meets safe

fn @identity[i32](%x : i32) → ret(%r : i32) / {}
  ensures %r == %x
{
entry:
  ret(%x)
}
```

`fn @f[args]` implements the instantiated `demand fn @f` at those arguments;
`call @f[args](…)` selects that instance. Arguments follow the demand's
non-ghost static binder order; class evidence is synthesized and ghost
parameters remain in the proof context. A specialization must match the
instantiated ABI and
satisfy all its contracts and gates (§6.2). Bare `fn @f` remains valid for a
non-generic function; a demand with only ghost static parameters also uses
the bare name and keeps those parameters universally quantified in its ghost
telescope. A bracketed `fn` without a corresponding generic demand,
wrong arguments, or competing implementations of the same instance rejects
checking. Separate optimization candidates have separate definition hashes;
a build selects one implementation per instance rather than overlap priority.

The same argument notation selects instances of generic place protocols and
capability methods (`impl place P[i32]`, `fn add[f32](…)` inside an SSA handler).
SSA handlers use ordinary concrete names (`handler @H_i32() for C[i32]`);
there is no second specialization namespace for handlers. Their generic method
instances use the same argument notation as functions. Every method instance
reachable through a handled region must be supplied and checked; missing
instances reject the build. Generic MVS handlers may generate concrete handlers.
Replacing a transparent MVS handler also requires refinement of its modeled
behavior, not just satisfaction of a weaker capability contract.

Forms and lowering may generate specializations, inspect concrete types, and
choose instructions. Every generated body and its evidence are checked; there
is no unchecked template instantiation or low-level reflective `static if`.
Ordinary constant branches fold only after both branches are well-typed and
proved at the demanded evidence tier, and before target-subset validation.
A `/ _` block row is inferred at its lexical use; it is not an open low-level
row parameter. Block parameters retain §3.2's concrete call-site specialization.

### Simplicity Criterion

The required uses are a generic stateful sketch, multiple concrete layouts,
and a fused implementation with reusable evidence (§5.6). Minimize additional
trusted rules and semantic mechanisms needed for those uses: this design adds
none to Core IR or CIC. Existing capability contracts express the abstract
machine; ordinary pure functions generate code; ordinary theorems certify it;
existing forms provide the proof interface. Instance notation only associates
a concrete definition with its demanded contract.

Removing that association requires an equivalent explicit refinement binding;
removing method contracts loses generic reasoning; removing the reusable
code-indexed theorem repeats algorithm proofs or leaves generated code
uncertified. Separate handlers, loop tactics, and block tactics need no new
language rules: a single theorem-application form handles their library lemmas.
No low-level type reflection, unified numeric instruction semantics, overlap
resolution, or handler-specialization syntax is required. This is a criterion
for minimal additional machinery, not a claim about the shortest spelling of
an equivalent interface.

### Instance Identity, Availability, and Evidence

Non-ghost static arguments reduce within `2^24` steps to canonical values:
closed type identities with layouts/drop descriptors, literal or structural
values, and content hashes for closed functions. Distinct types or operation
contracts do not become the same instance merely because their layouts match.
Proof terms and ghost types erase from the machine-code key; the instantiated
proposition and all proof dependencies still determine the evidence key.
A proof for one contract cannot discharge another through erasure.

Specialization generation has depth limit `64`; non-reducing executable
arguments, oversized layouts (`size(T) ≥ 2^31`), unavailable instances,
unresolved proof obligations at the required evidence tier, and live code
outside the target subset are build errors. An executable sketch fallback is
available only under §6.2's rules, and cannot satisfy `meets low_level`.

A specialization may fuse operations, vectorize, change private representation,
or replace the sketch's algorithm, provided it proves the demanded relation
and preserves all demanded observations, effects, safety, and security
properties. There is no requirement to preserve abstract-machine call
boundaries. Handler composition is a reusable proof route, not a mandatory
implementation structure. Tactics bridge these proofs as specified in
[04-forms.md](04-forms.md) §4.5 and [05-proofs-and-evidence.md](05-proofs-and-evidence.md) §5.6.

---

## 3.2 Lexical Capabilities, `block` Parameters, and Handlers

```text
capability Abort {
  ctl abort(%msg : ptr, %len : iptr)
    ghost (q : Frac, bs : List[BitVec[8]], %h : bs.length == u(%len))
    lin borrow (%m : %msg ↦{q} [i8] bs) → never
}

capability Oom {
  ctl oom(%bytes : iptr) → never
}

capability Emit static (T : MType) {
  fn emit(%v : T) → ret(%ok : i1)
}
```

- **`fn` members** return normally to their call site (unless a callee inside
  their handler unwinds).
- **`ctl` members** transfer control to their handler, exiting via
  `resume(vals)` or `unwind(vals)` (`become` is forbidden inside handlers and
  `with` bodies).
- **Capability groups** name finite row sets: `capability Os = { Sys, Clock }`.
- **Explicit rows:** Every `fn`, `shell`, and `demand fn` writes its unhandled
  row after `/` (defaulting to `/ {}` when omitted). `/ {}` grants zero ambient
  authority.

### Second-Class `block` Parameters and Unwind Safety

A **second-class `block` parameter** (`block %body : (params) → ret(…) / _`)
cannot be stored in memory, placed in aggregates, or returned, and is **always
specialized per lexical call site** before handler lowering:

- `block ctl_free %body : …` restricts callers to blocks without `ctl`
  unwinding; the enclosing function never acquires a `status` tag or `cleanup`
  requirement across `%body(…)`.
- An unrestricted `block %body : … / _` permits `%body` to invoke caller `ctl`
  capabilities; if the enclosing function holds any non-`Affine` linear resource
  across calling `%body(…)`, it must provide a `cleanup` (or `defer`) block,
  which runs along the `status ≠ 0` edge whenever `%body` specializes with a
  `ctl` capability (and incurs zero `status` tag when specialized at a
  `ctl`-free call site).

### Handlers, Installation, and Outer-Unwind Invariant Recovery

Every handler symbol uses `@path` ([SPEC.md](../SPEC.md) §2.3). Capabilities
and handlers may be authored either at the low-level SSA stratum (over `%ssa`
machine binders and `inv (Res)`) or at the pure `def` / MVS `shell` stratum
(over value types and `mut` handler state parameters,
[06-demands-and-shells.md](06-demands-and-shells.md) §6.3):

```text
ssa_cap     = "capability" path static_params ("=" row | "{" ssa_cap_mem* "}")
ssa_cap_mem = ("fn" | "ctl") ident static_params "(" [fn_params] ")" [fn_ghost_lin]
              "→" ("never" | "ret" "(" [fn_params] ")" [fn_ghost_lin]) ["/" row]
              ["requires" term] ["ensures" term]
ssa_handler = ["opaque" | "tcb"] "handler" sym_name "(" [fn_params] ")" "for" type
              ["/" row] ["inv" "(" term ")"] "{" ssa_method* "}"
ssa_method  = ("fn" | "ctl") ident specialization_args "(" [fn_params] ")" [fn_ghost_lin]
              "→" ("never" | "ret" "(" [fn_params] ")" [fn_ghost_lin]) ["/" row]
              ["requires" term] ["ensures" term] "{" fn_block+ "}"
with_stmt   = [ssa_list "="] "with" handler_expr ["lin" "(" ssa_list ")" "as" "lin" "(" ssa_list ")"]
              ["unwind" ident ["(" [ssa_list] ")"] ["lin" "(" ssa_list ")"]]
              ["cleanup" ident ["(" ssa_name ["," ssa_list] ")"] ["lin" "(" ssa_list ")"]] "{" fn_stmt* "}"

mvs_cap     = "capability" path static_params ("=" row | "{" mvs_member* "}")
mvs_member  = ("fn" | "ctl") ident static_params "(" [shell_params] ")" "→" type ["/" row]
              ["requires" term] ["ensures" term]
mvs_handler = ["total"] ["opaque" | "tcb"] "handler" sym_name static_params
              "(" [shell_params] ")" "for" type ["/" row] ["inv" term] "{" mvs_method* "}"
mvs_method  = ("fn" | "ctl") ident static_params "(" [shell_params] ")" "→" type ["/" row]
              ["requires" term] ["ensures" term] block
```

Every handler method is checked against its capability declaration: it may
weaken preconditions and strengthen postconditions, but cannot assume stronger
inputs or grant itself additional ambient authority. Omitted implementation
contracts inherit the declared contracts. SSA input/output ghost and linear
telescopes and `ctl` exit rules are part of the contract. MVS `mut` models use
`old` for entry state. For a stateful machine, entry establishes the shared
invariant and each normal or unwinding exit preserves it or transfers the
resources required by its exit contract. Abstract laws used by the sketch must
be supplied as checked evidence when instantiating its machine.

A handler's optional `/ row` (defaulting to `/ {}`, narrowed per method if a
method writes its own `/ row`) declares the outer ambient capabilities its
methods may invoke or unwind toward. In a low-level `ssa_handler` declaring
`inv (I)`, every method implicitly receives `lin (%inv : I)` on entry and must
re-establish `%inv : I` before `ret` / `resume` (or pass out `unwind` resources
on `unwind(vals)`). In a pure `def` or `total handler`, `with @H(mut s) { … }`
denotes pure state-passing over `s` in CIC (requiring no `Alloc` capability in
logic), while in an executable `shell` it lowers `mut s` to the handler's
lexical stack frame. Low-level SSA handler example:

```text
handler @counter(%sum : ptr) for Emit[i64]
  inv (∃ (n : BitVec[64]), %sum ↦ i64 n)
{
  fn emit(%v : i64) → ret(%ok : i1) {
  entry:
    unpack %inv as (n, %o)
    %cur = load i64, %sum using %o
    %nxt = add %cur, %v
    store i64 %nxt, %sum using %o as %o1
    pack (%nxt, %o1) as %inv
    ret(1)
  }
}
```

Installing a handler over a lexical region (where the target `unwind` and
`cleanup` basic blocks bind their incoming payload / `%status : i32` tag and
recovered linear resources in their block headers):

```text
  %r = with @counter(%total) lin (%own) as lin (%own_after)
         unwind  local_uw(%vals) lin (%own_unwound)
         cleanup outer_lp(%status) lin (%own_passthrough)
       {
         call @work()
       }
  jmp done(%r) lin (%own_after)

outer_lp(%status : i32) lin (%own_passthrough : ∃ (n : BitVec[64]), %total ↦ i64 n):
  call @dispose_total(%total) lin (%own_passthrough)
  unwind.resume(%status)
```

**Three exit edges of `with @H` and linear soundness:**

1. **Normal completion (`%status = 0`):** `@H` is no longer active; its current
   invariant resource `Inv(@H)` returns to the caller as `%own_after`.
2. **Self-unwind (`%status = my_id`):** `@H`'s own `ctl` member executed
   `unwind(vals)`, producing `%own_unwound` and jumping to `local_uw(%vals)`.
3. **Pass-through outer unwind (`%status ≠ 0 ∧ %status ≠ my_id`):** Code inside
   the `with` body (or inside one of `@H`'s members after `@H`'s member ran its
   own internal `cleanup` restoring `Inv(@H)`) unwound toward an **outer**
   enclosing `with`. At the `with @H` boundary, `@H`'s intact invariant
   `Inv(@H)` is extracted as `%own_passthrough`: if `Inv(@H)` is `Affine` and
   no other non-`Affine` linear resources are live, `cleanup` may be omitted
   (dropping `Inv(@H)`); otherwise `cleanup outer_lp` is mandatory, disposes
   `%own_passthrough` (and any other live caller resources), and executes
   `unwind.resume(%status)`!
4. **No `become` across `with` or `cleanup`:** Tail-call `become` is statically
   forbidden inside a `with` body or `cleanup` block because the enclosing frame
   owns live handler frames and post-region invariant recovery.
5. **`cleanup` blocks are `ctl_free`:** `cleanup` and `defer`
   ([04-forms.md](04-forms.md) §4.3) bodies may invoke only `/ {}` and `fn`-only
   capabilities; `ctl` calls inside `cleanup` are compile errors.

### Lowering Capabilities to `.core`

Known lexical handlers specialize directly to `@fn` calls closing over the
handler's stack frame; recursive or unresolved handler environments pass
`(frame_ptr : ptr, vtable_ptr : ptr)` with concrete method signatures.
Functions whose specialized row includes any `ctl`-bearing capability receive an
extra lowered parameter `unwind_depth : i32` (`0` at `main` and `thread.spawn`
roots); each `ctl`-catching `with` frame sets `my_id = unwind_depth + 1 > 0`,
passes `my_id` to inner calls, and allocates an `alloca` payload slot so
`unwind(vals)` writes `vals` and returns `status = my_id`. Functions without
`ctl` capabilities in their specialized row carry neither `unwind_depth` nor a
`status` return; consequently, `become @g(…)` requires caller and specialized
`@g` to agree on whether their specialized rows contain any `ctl` capability (so
their lowered `.core` return tuples match), and tail-calling a `ctl`-free `@g`
from a `ctl`-bearing function uses `call` followed by `ret`.

---

## 3.3 Substituting Proofs of Functionality via Handlers

To execute or fuzz a demand, or prove it under a chosen model of an effectful
subsystem (`Fs`, `Stdio`,
`Net`, `Clock`, `Rng`, `Float`), demands and theorems install deterministic
**transparent** handlers ([08-codebase-and-bootstrap.md](08-codebase-and-bootstrap.md) §8.1)
that **inject inputs** and **record outputs** (`with @Fs.InMemory(files0), @Float.Soft { … }`).
Production entry points substitute runtime `tcb handler`s, isolating external
interactions to an auditable boundary. Generic sketch theorems may instead
quantify over any abstract machine satisfying explicit method contracts,
invariants, and laws. Such conditional theorems are pure propositions; using
them for a concrete implementation requires discharging those assumptions.
This does not permit unresolved effects in an executable `needs proved` demand.

---

## 3.4 Auditable TCB Handlers (`tcb handler`)

Core IR's `fhw.*`, `fhw.fast.*`, `arch.*`, `thread.*`, `load.io`/`store.io`, and
`extern` calls are **rejected by the type checker** outside `tcb handler`
declarations:

1. **`Float` and `FastMath`:** `FloatShape[T]` holds for `T ∈ {f32, f64, ⟨K × f32⟩, ⟨K × f64⟩}`
   (with `FloatMask[T] = i1` on scalars and `⟨K × i1⟩` on vectors, and
   `FloatLane[T] ∈ {f32, f64}`), and `FloatCvt[Src, Dst]` covers Core IR's
   §1.4.5 float↔float and float↔int conversions:
   These are generic **interface** methods; SSA handlers supply concrete
   method specializations (§3.1), not generic instruction bodies.
   ```text
   capability Float {
     fn neg         static (T : MType) [FloatShape[T]] (%a : T) → ret(%r : T)
     fn abs         static (T : MType) [FloatShape[T]] (%a : T) → ret(%r : T)
     fn sqrt        static (T : MType) [FloatShape[T]] (%a : T) → ret(%r : T)
     fn add         static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%r : T)
     fn sub         static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%r : T)
     fn mul         static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%r : T)
     fn div         static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%r : T)
     fn rem         static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%r : T)
     fn min         static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%r : T)
     fn max         static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%r : T)
     fn fma         static (T : MType) [FloatShape[T]] (%a : T, %b : T, %c : T) → ret(%r : T)
     fn eq          static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%m : FloatMask[T])
     fn ne          static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%m : FloatMask[T])
     fn lt          static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%m : FloatMask[T])
     fn le          static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%m : FloatMask[T])
     fn gt          static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%m : FloatMask[T])
     fn ge          static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%m : FloatMask[T])
     fn ord         static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%m : FloatMask[T])
     fn uno         static (T : MType) [FloatShape[T]] (%a : T, %b : T) → ret(%m : FloatMask[T])
     fn reduce_seq  static (T : MType) [FloatShape[T]] (%acc : FloatLane[T], %v : T) → ret(%r : FloatLane[T])
     fn reduce_tree static (T : MType) [FloatShape[T]] (%v : T) → ret(%r : FloatLane[T])
     fn cvt         static (Src : MType) (Dst : MType) [FloatCvt[Src, Dst]] (%x : Src) → ret(%r : Dst)
   }
   ```
   - `@Float.Soft` is a pure, transparent, non-TCB handler implemented in
     integer bit-vectors (bit-exact IEEE 754-2019 round-to-nearest-even with
     canonical quiet NaNs `0x7FC00000` / `0x7FF8000000000000`).
   - `tcb handler @Float.Hw` wraps strict single-operation Core IR `fhw.*`
     ([01-core.md](01-core.md) §1.4.5(1), never reassociated or contracted).
   - `tcb handler @Float.FastMath` wraps Core IR `fhw.fast.*`
     ([01-core.md](01-core.md) §1.4.5(2)), explicitly authorizing `lemmyc` FMA
     contraction, tree-reduction reassociation, and hardware SFU approximations
     under `fhw.fast.*`'s arbitrary-`Val(F)` oracle semantics (making no
     bit-exact float rounding guarantee while preserving memory, bounds, and
     `no_trap` safety)!
2. **`Alloc`:** Low-level dynamic allocations and shell RC+COW containers
   ([06-demands-and-shells.md](06-demands-and-shells.md) §6.3) obtain memory
   through `Alloc` (`alloc` returning nullable `ptr` or invoking `Oom.oom` when
   paired with `Oom`, never requiring `trap`). Tests use non-TCB arenas; hosts
   install `tcb handler @Alloc.SysMap` wrapping `"map"` / `"unmap"`.
3. **Target SIMD features (`X86_64.Avx2`, `Aarch64.DotProd`, …):** Discharged at
   `lower` via `features` or dynamically after `%ok = cpu.has Feature` via
   `with @cpu(%ok_true) { … }`.
4. **`Sys`, `Foreign`, and `Thread`:** Discharged by host `tcb handler`s
   (`@Sys.Posix`, `@Thread.Posix`) at `main`.

`lemmy status` and `lemmy build` emit the **TCB Audit Manifest** naming every
`tcb handler` and `extern` transitively reachable from the target entry.
