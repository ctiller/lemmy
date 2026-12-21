# 3. Generics, Lexical Effects, and Auditable TCB Handlers

Lemmy layers parametric static polymorphism and lexical effect handlers over
the typed low-level and shell strata. Both compile away completely before Erased
Core IR ([01-core.md](01-core.md)): generics and `block` parameters monomorphize
to concrete definitions, and lexical capabilities specialize or lower to direct
frame-pointer calls and per-`with` depth-tagged cleanup branches.

---

## 3.1 Checked-Once Parametric Generics

Any declaration (`fn`, `shell`, `demand fn`, `handler`, `capability`, `place`,
`resource`, `bundle`, `type`, `enum`, `def`, `theorem`, `form`, `global`) may
declare **static parameters** and **type-class constraints**:

```text
static_params = ("static" static_binder+ | "[" [ident ":"] term "]")*
static_binder = "(" ["ghost"] ident ":" term ("," ["ghost"] ident ":" term)* ")"
class_decl    = "class" ident static_params "{" field_decl* "}"
instance_decl = "instance" [ident ":"] type static_params "{" (ident ":=" term)* "}"
```

Type-class resolution enforces **global coherence**: at most one `instance` may
exist for any `(Class, canonical_static_args)` key in a build (duplicate or
overlapping instances reject compilation).

### Type Universe Kinds (`MType`, `VType`, and `ghost Type u`)

- **`MType`** — low-level machine types ([01-core.md](01-core.md) §1.2),
  exposing computable `T.size`, `T.align`, and `T.stride`.
- **`VType`** — runtime-reified value types (`MType ⊂ VType`, plus high-level
  shell value types `Nat`, `Int`, `Bytes`, `String`, `List[T]`, `Map[K, V]`,
  `Set[T]`, `Option[T]`, `Result[T, E]`, records `type`, and `enum` ADTs). Every
  `T : VType` reduces to a concrete layout and RC destructor descriptor.
- **`ghost (A : Type u)`** — erased logical type parameters used strictly inside
  `ghost` specifications, `Res` predicates, and theorems.

Example:

```text
class Ord static (T : VType) {
  lt     : ⟦T⟧ → ⟦T⟧ → Prop
  strict : StrictWeakOrder[⟦T⟧](lt)
  le_dec : (a : T, b : T) → Bool
  law    : ∀ (a : T, b : T), le_dec(a, b) == true ↔ ¬lt(⟦b⟧, ⟦a⟧)
}

class MachineOrd static (T : MType) {
  lt     : ⟦T⟧ → ⟦T⟧ → Prop
  strict : StrictWeakOrder[⟦T⟧](lt)
  cmp    : Fn[(%a : T, %b : T) → ret(%r : i1) ghost (%h : %r == 1 ↔ lt(%a, %b)) / {}]
}

fn @fill static (T : MType) (%p : ptr, %n : iptr, %v : T)
  ghost (%xs : List[⟦T⟧], %hn : %xs.length == u(%n))
  lin   (%o : %p ↦ [T] %xs)
  → ret() lin (%o' : %p ↦ [T] List.replicate(u(%n), %v)) / {}
{ … }
```

### Definition-Site Checking and Canonical Static Values

A generic declaration is type-checked and proof-checked **once**, symbolically,
over its static parameters and class constraints. Monomorphization evaluates
concrete static arguments (within `2^24` reduction steps) to **canonical static
values**:

| Static parameter sort | Canonical static value (included in specialization key) |
|---|---|
| `MType`, `VType` | concrete structural layout and RC-drop descriptor |
| `Row`, `Nat`, `Int`, `Bool`, `BitVec[N]`, `Symbol` | reduced literal / structural set |
| `type` / `enum` value | constructor applied to canonical static values of its data fields |
| `Fn[S]` or pure function `A → B` | content hash of the closed function definition |
| `Prop`, proof term, or `ghost (A : Type u)` | `erased` (need not reduce; may use axioms; omitted from instance key) |

Constant branches (`%small = const i1 (decide (T.size ≤ 8))` followed by `br`)
fold during monomorphization and prune dead blocks **before** target-subset
validation ([07-targets-and-models.md](07-targets-and-models.md) §7.3;
capability rows check once symbolically at the generic definition site).
Instantiation fails in exactly four cases: (1) a non-`ghost` static or `const`
operand fails to reduce to a canonical static value; (2) specialization depth
exceeds `64`; (3) a monomorphized machine type violates Core IR's §1.2 size or
alignment bounds (`size(T) ≥ 2^31`); or (4) live code after constant folding
violates the target subset.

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
specialized per lexical call site** during monomorphization:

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
ssa_handler = ["opaque" | "tcb"] "handler" sym_name static_params "(" [fn_params] ")" "for" type
              ["/" row] ["inv" "(" term ")"] "{" ssa_method* "}"
ssa_method  = ("fn" | "ctl") ident static_params "(" [fn_params] ")" [fn_ghost_lin]
              "→" ("never" | "ret" "(" [fn_params] ")" [fn_ghost_lin]) ["/" row] "{" fn_block+ "}"
with_stmt   = [ssa_list "="] "with" handler_expr ["lin" "(" ssa_list ")" "as" "lin" "(" ssa_list ")"]
              ["unwind" ident ["(" [ssa_list] ")"] ["lin" "(" ssa_list ")"]]
              ["cleanup" ident ["(" ssa_name ["," ssa_list] ")"] ["lin" "(" ssa_list ")"]] "{" fn_stmt* "}"

mvs_cap     = "capability" path static_params ("=" row | "{" mvs_member* "}")
mvs_member  = ("fn" | "ctl") ident static_params "(" [shell_params] ")" "→" type ["/" row]
              ["requires" term] ["ensures" term]
mvs_handler = ["total"] ["opaque" | "tcb"] "handler" sym_name static_params
              "(" [shell_params] ")" "for" type ["/" row] ["inv" term] "{" mvs_method* "}"
mvs_method  = ("fn" | "ctl") ident static_params "(" [shell_params] ")" "→" type ["/" row] block
```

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
handler's stack frame; open/recursive rows pass `(frame_ptr : ptr, vtable_ptr : ptr)`.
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

To specify, prove, or fuzz a demand over an effectful subsystem (`Fs`, `Stdio`,
`Net`, `Clock`, `Rng`, `Float`), demands and theorems install deterministic
**transparent** handlers ([08-codebase-and-bootstrap.md](08-codebase-and-bootstrap.md) §8.1)
that **inject inputs** and **record outputs** (`with @Fs.InMemory(files0), @Float.Soft { … }`).
Production entry points substitute runtime `tcb handler`s, isolating external
interactions to an auditable boundary.

---

## 3.4 Auditable TCB Handlers (`tcb handler`)

Core IR's `fhw.*`, `fhw.fast.*`, `arch.*`, `thread.*`, `load.io`/`store.io`, and
`extern` calls are **rejected by the type checker** outside `tcb handler`
declarations:

1. **`Float` and `FastMath`:** `FloatShape[T]` holds for `T ∈ {f32, f64, ⟨K × f32⟩, ⟨K × f64⟩}`
   (with `FloatMask[T] = i1` on scalars and `⟨K × i1⟩` on vectors, and
   `FloatLane[T] ∈ {f32, f64}`), and `FloatCvt[Src, Dst]` covers Core IR's
   §1.4.5 float↔float and float↔int conversions:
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
