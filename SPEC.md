# Lemmy — draft specification, v0

Status: first draft, written from a design interview. Sections marked
**OPEN** are undecided; everything else is a proposal to be argued with.

## 0. Decisions so far

| Question | Decision |
|---|---|
| Who writes it | Agents, directly. Not a compiler target first. |
| Level | Just shy of assembly: SSA, basic blocks, explicit widths, explicit memory. Portable. |
| Types | Lean 4's dependent type theory, exactly. Proofs and specs erase. |
| Memory safety | Raw pointers. Every access presents a proof of provenance. |
| Linearity | Lemmy has linear types natively; they are lowered into whatever Lean form is needed. |
| Effects | Named capabilities, handlers, rows (Effekt). Lexical. No suspension: a handler resumes in place or unwinds. |
| Termination | Partial correctness by default; `total` is opt-in. |
| Concurrency | Shared memory, reasoned about with invariants and ghost state (Iris style). |
| Proof authoring | Explicit terms or tactics; tactics are untrusted and must produce kernel terms. |
| Weak evidence | `⚠️` (check at run time) and `🎲` (fuzz) are accepted in proof positions and reported as weaker than a proof. |
| Spelling | Unicode, one canonical form. Nobody types this by hand. |
| SIMD | Fixed-width vector types and instructions are core. Any width is legal on any target; back ends split or scalarise. |
| Lowering | `lower` turns a function into target bytes at compile time, inside the language. CPU and GPU (SPIR-V, WGSL) targets. |
| C99 | Only `lemmy0` emits C99. `lemmyc` never does. |
| Obligations | A resource type names the functions or effects that may end it. Ending is always an explicit call; nothing is droppable by default. |
| Places | An abstraction over a multi-word region: its layout, the machine operations allowed on it, and the resource transfer each one forces. |
| Generics | Static parameters of any pure-layer type, on any declaration. Always specialised, checked once for all arguments. Interfaces are Lean structures and classes whose fields are function references and laws. |
| Forms | Fexprs: compile-time operations that receive their arguments unevaluated, with the caller's typed context. The elaborator, tactics and all surface sugar are forms in the library. |
| Weak memory | `lemmyi` uses a promising semantics (views, histories, promises). Typing separates objective resources, which any ordering may transfer, from subjective ones, which need release and acquire. |
| Machine models | Each target has an interpreter with a tape. Real implementations are fuzzed and every recorded result must be reproducible by the model on some tape; `lemmyc` is then proved against the model. |
| Demands | A declaration of what must be implemented and what evidence must exist, without supplying either. Readable by design; implementations carry the exactness. Code is checked against demands before they are met. Tools, including the machine fuzzers, may generate them. |
| Sketches | A demand may require a function to refine a sketch: a pure function whose holes are capability operations the implementer's handler fills, and whose world-facing operations are a required trace, compared under a trace handler the demand names. |
| Honk | An independent project. Lemmy shares nothing with it, though some of its parts are worth reusing. |
| Backend | Own code generators. LLVM is the model for the abstraction level, not a dependency. |
| Source of truth | A content-addressed codebase (Unison style), not files. Files are a checked-out view. |
| Compiler | A daemon that owns the codebase. `lemmy checkout` / `lemmy commit` talk to it. |
| Many agents | One shared namespace; commits are atomic and optimistic. A commit conflicts if what it wrote, what it read, or what it affects has moved; a conflicting commit becomes a fork that someone must resolve. |
| Unfinished proofs | The elaborator supplies what it can (§5.5). A proof it cannot find rejects the commit unless the site carries a fuzz token `🎲`; the daemon then fuzzes in the background and files any counterexample as a bug against the branch. |
| Prose | Documents live in the same store as code. `⚓doc.md#section` in code, and `⚓@name` in prose, are checked references. |
| Pure-layer host | To begin with, the daemon drives real Lean 4 worker processes for elaboration and tactics. Scaffolding, not the end state. |
| The spec | `lemmyi`, an interpreter for Lemmy written in Lemmy's pure layer, defines the language. |
| Compiler | `lemmyc`, written in Lemmy, optimising, and always held to equivalence with `lemmyi`: every pass carries the statement, with evidence that is a proof or, for now, `🎲`. Never open, never assumed. |
| Pass trust | `--trust=verified` or `--trust=mebro` selects which of `lemmyc`'s passes a build may use. |
| Order of work | `lemmyi` first, then `lemmyc` on top of it. `lemmyk` and the rest follow. |
| Bootstrap | `lemmy0`, a Rust program that emits C99, makes `lemmyi` runnable. Kept forever as a second opinion: the system can always be rebuilt from nothing. |
| Self-hosting | Everything: compiler, checker, daemon, and a proved Lean kernel checker, all in Lemmy. |

### 0.1 Spelling

Lemmy is spelled in Unicode: `↦`, `∗`, `∃`, `→`, `⇒`, `⌜P⌝`, `▷`, `⚠️`,
`🎲`, alongside Lean's own notation in the pure layer. There is one
canonical spelling and no ASCII alternative; `lemmy checkout` always
renders it, so the daemon is also the formatter. SSA names keep the `%`
sigil and global names `@`.

## 1. The three layers

A Lemmy program is written in three layers that share one set of names.

1. **Pure layer.** Lean 4 declarations: `def`, `theorem`, `inductive`,
   `structure`, `instance`, `axiom`. Total, never compiled. This is where
   specifications, models and lemmas live.
2. **Resource layer.** Linear, erased propositions about machine state:
   ownership of memory, invariants, ghost state. Sort `Res`.
3. **Executable layer.** `fn` declarations: SSA basic blocks over machine
   values. The only layer that produces code.

Every binder in the executable layer has one of three modes:

| Mode | Written | At run time | Structural rules |
|---|---|---|---|
| machine | `%x : i64` | a register or stack slot | copy and drop freely |
| ghost | `ghost %h : P` | erased | copy and drop freely |
| linear | `lin %o : R` | erased | used exactly once on every path |

Declarations may also take **static** parameters, `static (T : MType)`,
which are fixed at compile time and select the code that is emitted
(§5.3). A static parameter is not a binder mode of running code: by the
time anything runs it has been substituted away.

Machine values are always copyable. A "linear handle" is a machine value
paired with a linear resource about it (`%fd : i32`, `lin %o : Open %fd`).
Linearity therefore never constrains code generation; it constrains only
what the checker accepts.

An SSA name is immutable, so a type may mention it directly:
`ghost %h : %i.toNat < %xs.length` is an ordinary Lean proposition with
`%i` and `%xs` free.

## 2. Machine types

```
i1 i8 i16 i32 i64 i128      integers, sign-agnostic; operations name signedness
iptr                        integer of the target's address width
f32 f64                     IEEE 754 binary
ptr                         an address
{T1, T2, ...}               struct, natural alignment, declared field order
packed {T1, ...}            struct, no padding
[N × T]                     array
⟨N × T⟩                     vector of N lanes; T is an integer, float or ptr (§3.2)
fnptr S                     pointer to a function of signature S
never                       no values
```

Each machine type `T` has a pure model `⟦T⟧ : Type` and pure functions
`T.size`, `T.align`, `T.encode : ⟦T⟧ → List Byte`, `T.decode`.
`⟦iN⟧ = BitVec N`. `⟦ptr⟧ = BitVec W` for the target's `W`: **a pointer is
an address and nothing else.** Provenance is not a hidden field of the
pointer; it is the linear resource a program must hold to use it (§4).
`inttoptr` and `ptrtoint` are therefore no-ops that are always allowed.

Layout is specified, not implementation-defined: size, alignment and field
offsets are functions of the type and the target's `W`, and programs may
prove things about them.

There is no `undef` and no `poison`. Every machine value is a definite bit
pattern. Fresh memory holds unspecified but definite bytes.

## 3. Instructions

An operation that is partial takes a proof that it is defined; an
operation with a fast-path assumption takes a proof of the assumption.
Given its proof, no instruction has undefined behaviour. Where the
"proof" is weak evidence (§8.1) and turns out false, see §8.4.

The pure instructions, in full:

```
integer   %r = add | sub | mul %a, %b          wrap
          %r = add.nuw | add.nsw | sub.nuw | sub.nsw | mul.nuw | mul.nsw %a, %b by pf
                                                pf : the exact result fits
          %r = udiv | urem %a, %b by pf         pf : %b ≠ 0
          %r = sdiv | srem %a, %b by pf         pf : %b ≠ 0 ∧ ¬(%a = MIN ∧ %b = -1)
          %r = and | or | xor %a, %b
          %r = not %a
          %r = shl | lshr | ashr %a, %n by pf   pf : %n.toNat < N
          %r = shl.mask | lshr.mask | ashr.mask %a, %n      amount taken mod N
          %r = ctpop | clz | ctz | bswap | bitreverse %a
          %c = icmp eq|ne|ult|ule|ugt|uge|slt|sle|sgt|sge %a, %b
float     %r = fadd | fsub | fmul | fdiv | frem %a, %b
          %r = fneg | fabs | sqrt %a
          %r = fma %a, %b, %c
          %c = fcmp oeq|one|olt|ole|ogt|oge|ord|uno|ueq|une|ult|ule|ugt|uge %a, %b
convert   %r = trunc | zext | sext %a to T
          %r = fptrunc | fpext %a to T
          %r = uitofp | sitofp %a to T
          %r = fptoui | fptosi %a to T by pf     pf : the value is in range
          %r = fptoui.sat | fptosi.sat %a to T
          %r = bitcast %a to T                   same size; not to or from fnptr;
                                                 from a float on a GPU target, by pf (§9.4)
          %r = ptrtoint %p | inttoptr %a
other     %r = select %c, %a, %b
          %q = ptradd %p, %off                   wraps; never needs a proof
          %q = ptradd %p, %i, scale K
          %v = extractvalue %agg, k
          %a = insertvalue %agg, %v, k
          %c = const e                           a static value (§5.3)
```

The list is exhaustive for scalars; §3.2 adds the vector forms. Float
instructions are pure functions of their operands and the target's float
mode (§9.1).

A pure instruction is a transparent definition: after
`%c = icmp ult %a, %b`, the name `%c` unfolds to `BitVec.ult %a %b` in any
later type or proof. No separate fact needs to be bound.

Terminators:

```
jmp blk(args) ghost (proofs) lin (resources)
br %c, blk1(...), blk2(...)          blk1 gains  %c.t : %c = 1
                                     blk2 gains  %c.f : %c = 0
switch %v, default blk, [k1: blk1, ...]
ret(values) ghost (proofs) lin (resources)
unreachable by pf                    pf : False
trap                                 defined: ends the program (§9.1)
become @f(...)                       guaranteed tail call
```

Calls:

```
%r = call @f(args) ...               direct (§5)
%r = call.ind %f(args) using %c ...  indirect; %c : code %f S
%f = addr f as %c                    f : Fn S static; binds %c : code %f S
```

`fnptr S` is an address like any other pointer, and its type is not
evidence. An indirect call presents `code %f S`, a persistent resource
saying that the address holds a function of signature `S`. `addr` is its
only source; no cast or `decode` produces one, so a `fnptr` read back from
memory is callable only if the `code` resource travelled with it.

**There are no implicit checks.** A bounds check is a `br`; the in-range
successor holds the proof and the out-of-range successor does what the
program says (`trap`, an `Abort` operation, an error return).
`⚠️` (§8.1) is a written request for exactly such a branch,
not an exception to this rule.

### 3.1 Blocks

Blocks take parameters instead of phi nodes, in all three modes:

```
loop(%i : i64, %acc : i64)
    ghost (%hi : %i.toNat ≤ %xs.length)
          (%ha : %acc = wsum (%xs.take %i.toNat))
    lin   (%o : %p ↦{%q} [i64] %xs):
```

A loop invariant is the header block's ghost and linear parameter list;
there is no separate `invariant` construct.

Machine and ghost names follow SSA dominance. Linear names also follow
dominance, with the extra rule that every path from the definition to a
function exit consumes the name exactly once. A resource that must survive
a back-edge is passed as a block parameter.

A resource type `R` with an `Affine R` instance may be dropped (`drop %o`);
one with `Persistent R` may be duplicated (`dup %o`). Everything else is
strictly linear, so a leak is a type error. The type itself says how it
may end (§4.5).

### 3.2 Vectors

`⟦⟨N × T⟩⟧ = Vector ⟦T⟧ N`. Vector code is portable: every `N` is legal
on every target, and a back end that lacks the width splits the vector or
scalarises it, with identical results.

```
%r = add %a, %b                      every scalar instruction of §3 applies lane-wise
%r = udiv %a, %b by pf               pf : ∀ i, %b[i] ≠ 0
%m = icmp ult %a, %b                 ⟨N × i1⟩ mask
%r = select %m, %a, %b               lane-wise
%v = splat N, %x
%x = extractelement %v, k
%v1 = insertelement %v, %x, k
%r = shuffle %a, %b, ⟨k0, k1, ...⟩   constant lane selection
%s = reduce.add %v                   also and or xor umin umax smin smax
%s = reduce.fadd.seq %v, %init       left to right
%s = reduce.fadd.tree %v             fixed pairwise order
%r = fma %a, %b, %c                  fused; never formed implicitly
%r = uadd.sat | usub.sat | sadd.sat | ssub.sat | umin | umax | smin | smax | abs
%v = load ⟨N × T⟩, %p using %o by pf
%v = load.mask ⟨N × T⟩, %p, %m, %passthru using %o by pf     pf covers set lanes only
store.mask ⟨N × T⟩ %v, %p, %m using %o as %o1 by pf
%v = gather ⟨N × T⟩, %ptrs, %m, %passthru using %o by pf     pf : ∀ i, %m[i] → Readable ...
scatter ⟨N × T⟩ %v, %ptrs, %m using %o as %o1 by pf          pf also shows set lanes are distinct
```

Floating point is strict IEEE 754. There are no fast-math flags: the
compiler never reassociates, contracts or assumes the absence of NaN. A
program that wants a fused multiply-add or a tree reduction writes one.

**Target features.** An instruction that exists only on some processors
is a member of a capability named for the feature
(`X86.Avx2`, `Aarch64.Sve2`), with its lane-wise meaning given in the pure
layer. A function using it carries the capability in its row. Two things
discharge it: a `lower` whose target is configured with the feature
(§9.3), or run-time detection:

```
  %c = cpu.has X86.Avx2
  br %c, fast, portable
fast:
  %r = call @sum_avx2(...) handle X86.Avx2 by cpu(%c.t) ...
```

## 4. Memory

### 4.1 Resources

`Res` is the sort of linear propositions. Formers:

```
emp                         nothing
R ∗ S                       separating conjunction
∃ x, R                 existential
⌜P⌝                         a pure proposition, P : Prop
p ↦ T v                   exclusive ownership of a T at p holding v
p ↦{q} T v                fractional (read-only when q < 1)
p ↦ T ?                   ∃ v, p ↦ T v
p ↦ₐ T v                  ownership of an atomic location whose newest message holds v (§7.1)
block p n                   the right to free the n-byte allocation at p
code f S                    the address f holds a function of signature S; persistent
inv N R                     shared invariant (§7), persistent
own γ a                     ghost state (§7)
▷ R                         guard for impredicative invariants (§7)
```

`p ↦ T v` is defined as ownership of `T.size` bytes at `p`, aligned to
`T.align`, holding `T.encode v`. Reinterpreting memory at another type is a
lemma about `encode`/`decode`, not a cast.

This is what "proof of provenance" means in Lemmy: to touch an address you
present a linear resource covering it, and the only sources of such
resources are allocation, a caller, or an invariant.

### 4.2 Access

```
%v = load T, %p using %o by pf
        pf : Readable R %p T ?v      where %o : R; %o is borrowed, not consumed
        afterwards %v unfolds to ?v

store T %v, %p using %o as %o' by pf
        pf : Writable R %p T %v R'   consumes %o : R, binds %o' : R'
```

`Readable` and `Writable` are pure-layer relations with library instances
for plain points-to, array elements, struct fields and fractional
ownership. They are the rules of plain memory; §4.6 generalises them to
places with other operations and other meanings. An agent that invents a new data structure proves new instances;
it does not extend the language.

### 4.3 Allocation

```
%p = alloca T as %o                  %o : %p ↦ T ?
```

A stack slot lives until its function activation ends. Every exit from the
function (return, tail call, unwind) consumes the slot's full resource, so
a pointer into a dead frame cannot be dereferenced: nobody holds the
resource any more.

There is no built-in heap. An allocator is a capability (§6) whose
`alloc` returns `(p, lin p ↦ [n × i8] ?, lin block p n)` and whose `free`
takes both back. The primitive underneath is the platform's page mapping.

### 4.4 Ghost instructions

```
shift %a, %b ⇒ %c, %d by thm        thm : R_a ∗ R_b ==∗ R_c ∗ R_d
unpack %e as (%x, %o)                opens an existential
pack (w, %o) as %e : ∃ x, R
have %h : P := proof                 ghost let
```

`shift` applies a pure-layer theorem about resources: splitting an array
permission, folding a data-structure predicate, updating ghost state. It
emits no code.

### 4.5 Sealed resources and enders

Lemmy has no modules, so abstraction is declared per resource. A
`resource` declaration gives a resource type a definition, the
definitions allowed to see it, and the operations that may end it:

```
resource Open (%fd : i32) := ...
  sealed to @open, @read, @write
  ends by   @close | @into_raw

fn @close(%fd : i32) lin (%o : Open %fd) → ret(%err : i32) / { Sys }
```

* **Sealed.** Outside the `sealed to` and `ends by` lists the resource is
  opaque: it cannot be unfolded, and no `shift` may take it apart. Any
  code may hold it, pass it on, return it, or place it inside another
  resource.
* **Enders.** Only an ender may consume the resource without producing
  it, or something containing it, again. Holding one is therefore an
  obligation: every path to an exit must reach one of the type's enders or
  hand the resource to someone else.
* **Never implicit.** No ender is ever called for the program. A path
  that exits still holding `%o : Open %fd` is a type error, and the
  diagnostic names the enders that would discharge it.
* **Several enders.** A type may list alternatives (`@commit | @rollback`);
  the program chooses.
* **Ordinary signatures.** An ender is a function like any other: it may
  take further arguments, return values, need capabilities, and fail.
* **An ender may hand something back.** Its linear results may depend on
  its machine results, so it can end the resource on one outcome and
  return it, or a successor, on another:

  ```
  fn @close(%fd : i32) lin (%o : Open %fd)
     → ret(%err : i32)
       lin (%o1 : if %err = 0 then emp else Open %fd)

  fn @shutdown(%fd : i32) lin (%o : Open %fd)
     → ret() lin (%o1 : HalfClosed %fd)
  ```

  After `@close` the caller branches on `%err`; on the failing edge it
  still holds `Open %fd` and still owes an ender. What comes back need
  not be the same type: `HalfClosed %fd` is a continuation of the
  original, with enders of its own. An obligation is discharged only on
  the paths where nothing comes back, so a chain of such types is a
  protocol the checker enforces step by step.
* **Effects as enders.** An ender may be a capability member
  (`ends by Txn.commit | Txn.rollback`). The obligation is then to perform
  one of those operations, and the handler in scope decides what ending
  means.
* **No enders.** A resource that declares none cannot be ended. It lives
  for the rest of the program or is returned to whoever supplied it.
  Nothing is droppable by default; `Affine` (§3.1) must be stated.

The built-in resources follow the same rule. A stack slot's `p ↦ T v` is
ended only by its function's exit (§4.3). An allocator's `block p n` is
ended only by that allocator's `free`. Plain points-to resources obtained
any other way are ended by returning them to where they came from.

In a cleanup block (§5.2) the enders are called explicitly like anywhere
else; the declaration is what lets the checker say exactly which call is
missing.

### 4.6 Places

A **place** is an abstraction over a region of memory: a layout of one or
more words, the set of machine operations that may be performed on them,
and what each operation means. Outside the place's declaration the words
are reachable only through those operations, or, for a guarded field
(§4.8), by an ordinary access that presents its guard.

```
place Lock (%p : ptr) (R : Res) : shared
  layout { state : i32 }
  states (n : Nat) ordered by n
  repr   := inv N (∃ n b, %p.state ↦ₐ i32 b ∗ own γ (auth n)
                          ∗ if b = 0 then R ∗ Held %p else emp)

  op acquire := cmpxchg state, 0, 1, acquire, relaxed
       give emp
       take fun (ok : i1) => if ok then R ∗ Held %p else emp
       by proof

  op release := atomic store state, 0, release
       give R ∗ Held %p
       take emp
       by proof
```

Each `release` advances `n`, the count of hand-overs; that is the order
§7.1 requires of a place with a plain store.

* **Layout.** Named fields at specified offsets, as in a struct. A place
  may span any number of words, and its operations may touch different
  fields; they all act on the one abstract state.
* **Representation.** `repr` says what the place is made of: raw points-to
  resources, ghost state, invariants. It is sealed (§4.5): only the
  place's own operations see it.
* **Operations.** Each `op` here names exactly one machine instruction on
  one field (§4.7 adds operations with bodies), and gives it a meaning as a transfer of resources: what the
  caller must **give**, and what the caller will **take**, as a function
  of the instruction's machine result. The ghost-state change is not a
  separate step the caller might forget. It is part of the operation, and
  there is no way to execute the instruction without it.
* **Soundness is proved once.** Each `op` carries a proof that, starting
  from `repr` and the given resources, the instruction re-establishes
  `repr` and yields the taken ones. For a shared place this is the
  open-one-atomic-instruction rule of §7, done once in the declaration,
  so users of the place never open an invariant.

At a use site the instruction names the operation:

```
  %ok = cmpxchg i32, %p, 0, 1 as Lock.acquire at %l take (%got)
  br %ok, locked, retry
locked:
```

In `locked`, `%got : R ∗ Held %p`.

A place is one of three sorts:

| Sort | The place resource is | Operations |
|---|---|---|
| `exclusive (s : S)` | linear, indexed by an abstract state | any instruction; each `op` also says how `s` changes |
| `shared` | persistent | atomic instructions only, except on guarded fields (§4.8) |
| `device` | either | `load.io` / `store.io` only |

Places generalise everything in §4.2. Plain memory is the built-in
exclusive place whose state is the stored value, where `load` returns it
unchanged and `store` replaces it; `Readable` and `Writable` are its
rules. Other instances an ordinary library can provide:

| Place | What its operations mean |
|---|---|
| read-only data | `load` only |
| atomic counter | `atomicrmw add` takes a ghost receipt for the increment |
| lock | as above |
| queue | a successful `cmpxchg` on `head` takes ownership of the item it claimed; on `tail`, gives one |
| reference count | decrement to zero takes ownership of the object, so the caller can end it |
| write-only device register | `store.io` steps a model of the device |
| read-to-clear status register | `load.io` returns the flags and the next state has them cleared |

**Devices.** A `device` place is not memory. In `lemmyi` each access to it
is an event the environment answers, like a system call (§8.3), and
`lemmyc` never reorders, merges or removes one. That is why the
instructions are distinct: `load` and `store` may be optimised, `load.io`
and `store.io` may not, and the choice survives erasure. The meaning of a
device operation rests on a model of the hardware, which is an assumed
statement and reported as one (§8.2).

### 4.7 Compound operations

A place operation may also be a body of several instructions, with the
same kind of meaning as a single one: a transfer of resources that happens
at one instant. This is what a retry loop needs.

```
place Stack static (T : MType) (%p : ptr) (Item : ⟦T⟧ → Res) : shared
  layout { head : ptr }
  states (n : Nat, xs : List ⟦T⟧) ordered by n
  repr   := inv N (∃ n xs, %p.head ↦ₐ ptr (top xs) ∗ own γ (auth (n, xs))
                           ∗ chain xs ∗ items Item xs)

  op pop() → (%r : ptr) :=
       hold Guard %e
       give emp
       take if %r = null then emp else ∃ x, Detached %r x ∗ Item x
  {
  retry:
    %h   = atomic load ptr, head, acquire
             commit when %h = null, result null
    %nil = icmp eq %h, null
    br %nil, empty, try
  try:
    %n   = load ptr, %h.next using guard
    %ok  = cmpxchg ptr, head, %h, %n, acq_rel, relaxed
             commit when %ok, result %h
    br %ok, won, retry
  empty:
    ret(null)
  won:
    ret(%h)
  }
  by proof
```

In `states`, `n` counts successful updates.

A node's fields are written once, before it is pushed, and never again
while it is reachable. The guard gives read access to any node observed
through it, which is what makes the non-atomic read of `%h.next` free of
races: nobody holds the right to write it. For the same reason the winner
does not get exclusive ownership of the node, which another thread may
still be reading. It gets `Detached %r x`: the right to read the node's
fields, and the obligation to hand it to the reclamation scheme, which is
`Detached`'s only ender (§4.5) and frees the node once no guard can still
reach it. `Item x`, the ownership the stack was keeping for the element,
passes to the winner outright, which is why the successful `cmpxchg` is
`acq_rel` (§7.1).

The load at `retry` is a plain atomic load, inside a compound body or
not, so it concludes only what any such load may: that the stack had
some state no older than this thread last saw. That is why the place
declares an order. The `cmpxchg` is what establishes that `%h` was still
the head.

* **`give` and `take`** are as for a single-instruction operation (§4.6):
  what the caller surrenders, and what it gains as a function of the
  result.
* **`hold`** names resources the body needs throughout and returns
  unchanged. Here a reclamation guard is what makes it safe to read
  `%h.next` after `head` may have moved on: while the guard is held, no
  node observed through it is freed.
* **Commit points.** An atomic instruction in the body may carry
  `commit when c, result r`. If `c` holds when it executes, the
  operation's transfer happens there, at that instruction, while the
  place's invariant is open. An iteration that loses the race does not
  commit; it goes round again.
* **Exactly one commit per completed call.** The obligation to commit is
  itself a linear resource the body receives at entry, exchanges at a
  commit point for the right to return, and carries unspent round a
  back-edge. No new rule is needed: reaching `ret` uncommitted, or
  committing twice, is an ordinary linearity error.
* **Inside the seal.** The body sees the place's fields and
  representation directly. It is checked and proved once, in the
  declaration.

A use site looks like a single-instruction operation, except that it is a
call:

```
  %r = op Stack.pop() at %s hold (%g) take (%got)
```

**Why the instant matters.** An invariant can be opened around one atomic
instruction only (§7), which would seem to bar compound operations from
taking part in a caller's own invariants. Because a compound operation
commits at a single instruction, a caller may attach a `shift` of its own
to that instant:

```
  %r = op Stack.pop() at %s hold (%g)
          commit shift %mine ⇒ %mine1 by thm
          take (%got)
```

The caller's shift runs at the commit point with the caller's invariants
available, so its ghost state and the place's change together. Compound
operations therefore compose exactly as instructions do, and a place built
on other places can offer compound operations of its own.

After erasure a compound operation is ordinary code. Nothing about it is
special to `lemmyi` or `lemmyc`, and like any loop it is only partially
correct unless declared `total` (§5.1): a lock-free retry may spin.

### 4.8 Guarded fields

A place may contain ordinary, non-atomic fields whose right of access is
decided by the state of an atomic one. The declaration says so directly:

```
place Once static (T : MType) (%p : ptr) : shared
  layout { state : i32, value : T }
  states Empty < Filling < Ready
  repr   := inv N (∃ s, %p.state ↦ₐ i32 (code s) ∗ own γ (auth s))

  guard value : write while Filling      using Filler %p
              : read  once  Ready        using Seen %p Ready

  op begin  := cmpxchg state, 0, 1, acquire, relaxed
       take fun ok => if ok then Filler %p else emp
  op finish := atomic store state, 2, release
       give Filler %p     take Seen %p Ready
  op check  := atomic load i32, state, acquire
       take fun v => if v = 2 then Seen %p Ready else emp
```

Use sites are ordinary non-atomic instructions, justified by the ghost
resource and nothing else:

```
store T %v, %p.value using %filler
%x = load T, %p.value using %seen
```

Here `%filler : Filler %p` and `%seen : Seen %p Ready`.

* **What a guard is.** `guard f : write while S using G` says: holding the
  ghost resource `G` is the right to write field `f`, and `G` exists only
  while the atomic state is `S`. `read once S using G` is the same for
  reading, from state `S` onward. The declaration generates the
  `Writable` and `Readable` instances (§4.2) that make the use sites
  check; it is not a new kind of access.
* **What the place must prove**, once, at the declaration:
  1. *Exclusion.* A write guard cannot coexist with another copy of
     itself or with any read guard for the same field. This is a fact
     about the ghost state (`Filler ∗ Filler ⊢ False`,
     `Filler ∗ Seen Ready ⊢ False`), which is why the state order
     matters: `Ready` cannot be reached while a `Filler` is out.
  2. *Stability.* A read guard, once issued, stays valid: no later state
     admits a writer. A field that is written again later needs a guard
     that is consumed (a reader count, an epoch), not a persistent one.
  3. *Synchronisation.* An operation may issue a guard only if, once it
     has run, its thread's view includes the last write to the field
     (§7.1). An acquiring read of a message released after that write
     qualifies, and so does the thread's own write: `finish` issues
     `Seen %p Ready` to the thread that just filled the value. Here
     `finish` is a `release` store and `check` an `acquire` load; with
     `relaxed` in either, a thread could hold the guard without the
     view, and the declaration is rejected.
* **Guards are subjective.** The fact "the state reached `Ready`" is
  objective and may be learned any way at all. The *guard* `Seen %p Ready`
  is more: it says this thread's view includes the write to `value`. It
  can be obtained only by an operation that leaves the thread's view
  covering that write, and handed to another
  thread only by something that synchronises (a spawn, a release/acquire
  hand-off). That distinction is the whole of what weak memory adds.
* **Where the memory is.** The field's points-to never leaves the place.
  Underneath, the invariant owns it in fractions that the guards stand
  for, so nothing outside the place can name the field without a guard.

The lock of §4.6 is the special case with one write guard, `Held`, for
everything it protects. A sequence lock, a reader-writer lock, a
single-producer queue slot and a lazily initialised global are all
written this way: an atomic word, a ghost protocol over its states, and
fields guarded by positions in that protocol.

## 5. Functions

```
fn @sum(%p : ptr, %n : i64)
   ghost (%xs : List (BitVec 64)) (%q : Frac)
         (%hn : %xs.length = %n.toNat)
   lin   (%o : %p ↦{%q} [i64] %xs)
   → ret(%s : i64)
        ghost (%hs : %s = wsum %xs)
        lin   (%o' : %p ↦{%q} [i64] %xs)
   / {}
{
entry:
  jmp loop(0, 0) ghost (by simp) (by simp [wsum]) lin (%o)

loop(%i : i64, %acc : i64)
    ghost (%hi : %i.toNat ≤ %xs.length)
          (%ha : %acc = wsum (%xs.take %i.toNat))
    lin   (%o1 : %p ↦{%q} [i64] %xs):
  %c = icmp ult %i, %n
  br %c, body, done

body:
  %e    = ptradd %p, %i, scale 8
  %x    = load i64, %e using %o1 by (Readable.elem %i (by bv_omega))
  %acc1 = add %acc, %x
  %i1   = add.nuw %i, 1 by (by bv_omega)
  jmp loop(%i1, %acc1)
      ghost (by bv_omega) (by simp [wsum, List.take_succ, *])
      lin (%o1)

done:
  ret(%acc) ghost (by simp [show %i = %n by bv_omega, *] at *; assumption)
            lin (%o1)
}
```

A signature is a dependent telescope: machine parameters, ghost
parameters, linear parameters, then the same three groups for the result,
then the row (§6). `requires` is a ghost parameter whose type is a
proposition; `ensures` is a ghost result. There is no separate contract
language.

Callers see a function's signature and never its body. A `call` consumes
the linear arguments and binds the linear results:

```
%s = call @sum(%p, %n) ghost (xs) (q) (h) lin (%o) as ghost (%hs) lin (%o2)
```

Ghost arguments that unification determines may be written `_`.

### 5.1 Totality

Typing gives partial correctness: a well-typed function, on a run where
every statement it rests on holds (§8.2), never performs an undefined
operation, and if it reaches `ret` the result telescope holds. Where all
those statements are proved, that is every run.

`total fn` additionally carries `decreases e` on each loop header and on
the function; every back-edge and recursive call proves the measure
shrinks. `total` is part of a function's interface (§10.1): a total caller
relies on it.

A function's body is never visible to another definition, total or not.
A function may be used in types and evaluated in proofs only through a
pure function named in its own signature: one that `refines` a sketch
with an empty row (§8.6). The sketch, being in the interface, is what
dependents see and what they are rechecked against if it changes. A
function whose results depend on anything but its arguments (an
allocation's address, the contents of fresh memory) cannot be given such
a signature, because the equation would not be provable.

### 5.2 Unwinding and linear resources

Lemmy has no `defer`. A call that may unwind (§6.2) is written with a
cleanup block when the caller holds linear resources across it:

```
%r = call @g(...) cleanup lp lin (%mine)
...
lp() lin (%mine : R):
  ...                                release or hand back %mine
  unwind.resume lin (...)
```

A signature may state its **unwind results**, `unwind(%cause) lin (R)`:
the resources handed to the caller's cleanup block when an unwind passes
through. `%cause` is a machine value identifying the capability member
that unwound, and `R` may depend on it, exactly as an ender's results
depend on its return value (§4.5):

```
unwind(%cause) lin (%o : if %cause = Abort.abort then %buf ↦ [i8] ?
                         else %buf ↦ [i8] bs ∗ Partial %n)
```

One clause therefore covers any number of capabilities, and a cleanup
block that cares branches on `%cause`. Omitted, the clause is `emp`: the
function disposes of everything it holds before propagating. Stack slots
are reclaimed by the unwind itself.

### 5.3 Generics

Any declaration (`fn`, `handler`, `place`, `resource`, `capability`,
`global`) may take static parameters. A static parameter is a value of
any pure-layer type:

```
static (T : MType)              a machine type
static (N : Nat)                a width, a length, a constant
static (f : Fn S)               a function with signature S
static (P : ...)                a place, or a structure of place operations
static (ρ : Row)                a capability row
static (cfg : Config)           any structure at all
static [inst : Ord T]           a class instance, found by resolution when written _
```

```
fn @fill static (T : MType) (%p : ptr, %n : i64, %v : T)
   ghost (%xs : List ⟦T⟧) (%h : %xs.length = %n.toNat)
   lin   (%o : %p ↦ [T] %xs)
   → ret() lin (%o1 : %p ↦ [T] List.replicate %n.toNat %v)
   / {}

  call @fill[i64](%buf, %len, 0) ...
```

**Where a static value may appear.** In any type; as the type operand of
an instruction (`load T`, `⟨N × T⟩`); as an immediate, through
`%c = const e`, which materialises a pure value of a machine type's
model; as a callee (`call f(...)` for `f : Fn S`); as a place operation
(`as P.incr`); in a row; and as an argument to another generic.

**Always specialised.** Generics do not exist at run time. An *instance*
is a definition together with the static values of its static arguments,
and instantiation is part of erasure: `lemmyi` interprets instances and
`lemmyc` compiles them. Run-time polymorphism is written by hand, with
sizes and `fnptr` values passed as ordinary arguments. `addr` turns a
static `Fn S` into a `fnptr S` and the resource needed to call it (§3).

**Checked once.** A generic body is checked symbolically, and its theorem
(§8.3) is quantified over its static parameters. Instantiation cannot fail
to type-check and proves nothing again. It can fail in three other ways,
each reported at the use that caused it: the finiteness limit below, a
target restriction on the instance's live code (§9.4), and a static
argument that does not reduce.

**Statics must compute.** An instance needs the value of each static
argument, and `const e` needs the value of `e`. Lean's theory does not
promise that every closed term reduces to a literal: one that mentions an
`axiom`, or is otherwise stuck, has no value to use. A concrete static
argument or `const` operand that has no **static value** is a commit
error. The static value of a term is defined by its type:

| Type | Static value |
|---|---|
| a machine type's values, `Nat`, `Int`, `MType`, `Row` | the literal it reduces to |
| a structure or other inductive | its constructor, with the static value of each field |
| `Fn S` | the hash of the function referred to |
| a proposition, or a proof | nothing; erased. It need not reduce, and may use any axiom |
| a function | the closed term itself, keyed by its hash, as `Fn S` is. `const (g 7)` then needs `g 7` to have a static value |
| a type other than `MType` | nothing; erased. Machine code depends on a type only through an `MType` |
 Inside a generic, where statics are still symbolic,
nothing is evaluated and nothing can get stuck. Whatever the body relies on must therefore be
stated, as ghost parameters over the statics (`ghost (h : 0 < T.size)`)
or as class constraints. Evidence attaches to the generic's statements,
not to instances; a `🎲` on one samples the static arguments too.

**Selecting code by a static value** needs no special construct:

```
  %small = const (decide (T.size ≤ 8))
  br %small, in_register, by_memory
```

Both successors are checked for every `T`, each holding the proof of its
case. In an instance the condition is a constant, the branch is folded,
and the dead successor is guaranteed absent, so it is not subject to
target restrictions (§9.4) and contributes no capability to the instance.

**Interfaces** are pure-layer structures and classes. `Fn S` is the type
of references to functions of signature `S`, so an interface is a record
of operations and the laws they obey:

```
class Ord (T : MType) where
  lt     : ⟦T⟧ → ⟦T⟧ → Prop
  strict : StrictOrder lt
  cmp    : Fn ((%a : T, %b : T) → ret(%r : i1) ghost (%h : %r = 1 ↔ lt %a %b) / {})

fn @max static (T : MType) [inst : Ord T] (%a : T, %b : T)
   → ret(%m : T) ghost (%h : ¬ inst.lt %m %a ∧ ¬ inst.lt %m %b) / {}
{
entry:
  %c = call inst.cmp(%a, %b) as ghost (%hc)
  ...
}
```

An instance is an ordinary static argument. Two instances of one class
for one type are simply different arguments and give different instances
of the generic, so no global coherence rule is needed.

**Generic places** take statics like anything else
(`place Ring static (T : MType) (N : Nat) (%p : ptr) …`). Code that is
generic *over* places takes a structure whose fields are place operations,
and `as P.incr` selects the instruction when the instance is formed.

**Rows.** A generic that calls a static `f : Fn S` must carry `f`'s
capabilities. It takes the row as a static and writes `/ {Abort} ∪ ρ`.

**Identity.** A generic is hashed once (§10.1). An instance is named by
the generic's hash and the static values of its static arguments; two
uses share an instance exactly when those agree. Proofs are not part of
a static value, so two instances differing only in how a law was proved
are one. Compiled code for an instance
is cached under the build key of §10.4.

**Finiteness.** A program must reach finitely many instances. A generic
that calls itself at ever-changing static arguments is rejected when a
chain of instantiations exceeds 64.

### 5.4 Forms

A **form** is an fexpr: an operation whose arguments arrive unevaluated,
together with the context they were written in, and which decides for
itself what they mean. Forms run at compile time and produce ordinary
Lemmy. They are how elaborators are built, and how code is kept short
without the core language growing.

```
form while (cond : Expr) "inv" (inv : Binders) (body : Block) : Elab Unit := do
  let head ← fresh; let work ← fresh; let done ← fresh
  let here ← context
  emit (jmp head …)
  block head (← params inv here) do
    let c ← elab cond here
    emit (br c, work, done)
  block work do
    elab body (here.with head done)       -- body sees `continue`/`break` targets
    emit (jmp head …)
  resume done
```

```
  while (%i <u %n) inv (ghost %hi : %i.toNat ≤ %xs.length) {
    ...
  }
```

* **Arguments are syntax, not values.** A use site passes parsed but
  unevaluated syntax in one of a fixed set of categories:

  | Category | What it is |
  |---|---|
  | `Expr` | operators and calls nested over SSA names and literals |
  | `Stmt` | one instruction, or one form use |
  | `Block` | a braced list of `Stmt` |
  | `Term` | a pure-layer term, in Lean's own surface syntax |
  | `Name` | an SSA or block name to be bound |
  | `Binders` | a parameter list in any of the modes of §1 |
  | `Sig` | a signature |

  The core language is SSA and has no expressions: `Expr` exists only as
  something forms consume. Parsed is not evaluated. The form still decides
  what each argument means.
* **The signature is the grammar.** A form's parameter list gives the
  categories in order, with literal keywords between them where wanted:

  ```
  form for (i : Name) "in" (lo : Expr) ".." (hi : Expr) (body : Block) : Elab Unit
  ```

  The parser reads a form use by following that signature, so a
  wrongly shaped use is a parse error at the use site, before the form
  runs. Forms cannot define new tokens or new categories.
* **Why not raw tokens.** Because arguments are parsed, every `@global`
  inside one is resolved to a hash when the text is read, like any other
  reference (§10.1). Renames, `lemmy dependents` and structural diffs
  reach inside form uses, and the daemon can render them in the one
  canonical spelling. `%` names are left unresolved for the form to bind.
* **The context comes too.** `context` is the lexical environment of the
  use site: the SSA names in scope and their types, the linear resources
  held, the statics, the enclosing function's signature, and, in a proof
  position, the goal. A form can inspect all of it, so forms are typed
  elaborators, not textual macros.
* **Elaboration is explicit.** `elab code env` elaborates an argument in an
  environment the form chooses, usually the caller's, possibly extended
  with bindings the form introduces. Names the form invents with `fresh`
  can never collide with or capture the caller's, because the only way a
  name reaches an argument is through the environment the form passes.
* **A form is pure-layer code.** The syntax categories, `Context` and the `Elab` monad
  are pure-layer types, and a form is a total function. Expansion
  therefore always terminates, and forms need no evaluator beyond the one
  static arguments already need (§5.3).
* **Forms are untrusted.** What a form emits goes through the checker and
  the kernel like hand-written code. A wrong form produces an error or a
  wrong-but-checked program, never an unsound one. Forms add nothing to
  §8.7.
* **Forms may use forms**, and may be generic like any declaration.

**What is built from forms.** The core language is what `lemmyi` and the
checker need and no more: fully explicit instructions, blocks and
telescopes. Everything else is intended to be a form in the standard
library:

* structured control (`if`, `while`, `for`, `match`);
* nested expressions (`eval`, below);
* threading of linear resources that pass through unchanged;
* filling arguments written `_`, and instance resolution;
* the use-site notations of §4.6, §4.7 and §6.2;
* **tactics**: a tactic is a form used in a proof position, whose context
  includes the goal and whose result is a term (§8).

The elaborator is thus not a separate program. It is the standard forms,
written in Lemmy, running in the daemon.

**Writing a use.** A form is used where an instruction would be, by its
bare name in the opcode position, and may bind results like one:
`%x = eval …`, `while (…) inv (…) { … }`. Form names share the opcode
namespace and are resolved to hashes like every other reference.

**`eval`.** The standard form for arithmetic:

```
  %x = eval 1 + 3 * %y
```

expands to

```
  %t1 = mul 3, %y
  %x  = add 1, %t1
```

* Operators map one-to-one onto pure instructions of §3, with the usual
  precedence. `+ - *` wrap. Operators whose instruction depends on
  signedness say so: `/u /s umod smod <u <s ≤u ≤s >>u >>s`. `& | ^ ~ <<`
  and `== !=` are as expected; `?:` is `select`. Remainder is a word
  because `%` is the SSA sigil.
* Literals and intermediate results take their machine type from the
  other operand or from the destination (`%x : i64 = eval …`). There are
  no implicit conversions; `zext`, `sext` and `trunc` are written as
  calls inside the expression (`zext(%b, i64)`).
* Vectors work lane-wise with the same operators.
* An operator that needs a proof (`/u`, shifts) raises a statement. The
  form first tries standard automation; otherwise the evidence is written
  after the expression and applies to every statement it raised:
  `%q = eval %a /u (%b + 1) by tac`. One left unproved is recorded as
  open, as anywhere else (§8.2); `⚠️` instead checks each at its site.
* Only pure instructions may appear: no loads, no calls with capabilities
  or linear arguments. The no-overflow variants (`add.nuw`) are written
  as instructions, since each needs its own proof.
* Other forms elaborate their `Expr` arguments with `eval`, so the
  condition of a `while` or `if` is written the same way.

**Forms and the store.** A definition's identity is its expanded form
(§10.1); the text with its form uses is kept beside it and is what
`lemmy checkout` renders (`--expanded` shows the result). Changing a form
therefore changes no existing definition. Definitions that used the old
version are listed as stale (§10.2) and pick up the new one when next
committed, or on `lemmy reexpand`.

**Relation to block parameters.** A `block` parameter (§6.1) is the
run-time counterpart: code from outside that runs in the callee, with
access to the caller's frame. A form is the same idea one stage earlier,
with access to the caller's *text and types*.

### 5.5 What the elaborator supplies

The instructions of §3 and §4 are what is *stored*. What is *written* may
leave out everything below. Each omission is filled in at commit by the
standard forms (§5.4), the result is part of the stored definition, and
`lemmy checkout --expanded` shows it. Nothing is searched for again at
build time.

**Resources.**

* *Which resource an access uses.* `%v = load i64, %p` with no `using`
  takes the one resource in scope that covers `%p`; a `store` threads the
  updated resource forward under the same name. If none fits, or more
  than one does, it is an error listing the candidates. The elaborator
  does not split, join or fold resources to make an access check.
* *Pass-through.* A linear resource that is live across a branch and not
  mentioned is carried through the block parameters. A block names only
  what it changes.
* *Ghost arguments at a call* are found by unification against what is in
  scope, as `_` is.
* *Branch facts.* The proofs `br` binds on its edges (§3) are hypotheses
  for everything they dominate, without being named.

**Side conditions.** An instruction that needs a proof and has no `by`
gets `by auto`: a fixed list of procedures run in a fixed order, each
with a step budget rather than a time limit, so that the outcome is the
same on every machine.

1. a hypothesis in scope;
2. arithmetic simplification;
3. linear arithmetic over integers and naturals;
4. a decision procedure for fixed-width bit-vectors;
5. the `Readable`, `Writable` and class instances in scope.

That covers divisors, shift amounts, no-overflow claims and most bounds,
given the right hypotheses. The term found is stored like any other
proof. The list is part of the standard forms, so changing it is a form
change (§5.4).

**Invariants.** A bounds proof in a loop is only as good as the facts on
the loop header, and writing those is where most of the effort would go.
Three sources supply them:

* *Forms.* `for i in lo..hi` puts `lo ≤ i < hi` on its header.
  `for x in slice` needs no index at all. A form states the invariant its
  shape implies.
* *Types that carry facts.* `Idx n` is an index with its bound, `NonZero`
  a divisor with its proof. The fact is established once, where the value
  is made, and `auto` finds it wherever the value is used.
* *Inference.* For a hand-written loop, an analysis proposes ghost block
  parameters: ranges of induction variables, congruences, offsets of a
  pointer within its block. The analysis is untrusted. What it proposes
  is inserted and checked like anything written by hand, and a proposal
  that does not check is dropped.

**When nothing is found.** The commit is rejected. The reply names each
site, with the goal, the hypotheses that were in scope, and the nearest
miss. The author then does one of four things at the site: write the
proof, restate the code so that `auto` succeeds, add `⚠️`, or add a fuzz
token `🎲` (§8.1). There is no silent fallback, and no statement in a
function body is ever left without evidence that someone chose.

## 6. Capabilities

### 6.1 Declarations and rows

```
capability Abort {
  ctl abort(%msg : ptr, %len : i64) lin (%m : %msg ↦{q} [i8] bytes) → never
}

capability Emit (T : MType) {
  fn emit(%v : T) → ret(%ok : i1)
}
```

A `fn` member always returns to its call site. A `ctl` member's handler
chooses between resuming and unwinding. Members carry full dependent
signatures, linear parameters included.

A function's row, after `/`, lists the capabilities it uses and does not
handle. Rows are finite sets; nothing about a row varies at run time. A
generic may take a row as a static parameter (§5.3). Higher-order
code gets effect polymorphism the Effekt way: a *block parameter*
(`block %k : S`) is a second-class function that may not be stored or
returned, and its effects are those of the context that supplied it.

Rows are written in full on every `fn`; nothing is inferred. There is no
ambient authority: a function with row `{}` can compute and touch the
memory it was handed, and nothing else.

### 6.2 Handlers

A handler is a top-level declaration, like a function, closing over
machine parameters and one linear invariant:

```
handler @counter(%sum : ptr) for Emit i64
    inv (∃ n, %sum ↦ i64 n)
{
  fn emit(%v) {
  entry:
    unpack inv as (n, %o)
    %cur = load i64, %sum using %o by Readable.here
    %new = add %cur, %v
    store i64 %new, %sum using %o as %o1 by Writable.here
    pack (_, %o1) as inv
    resume(1)
  }
}
```

A handler is installed for the duration of one call:

```
%r = call @step() handle Emit i64 by @counter(%total) lin (%own)
         as lin (%own2)
         unwind out(...)
```

The call site gives up `%own` as the handler's invariant and gets it back
when the call ends, on either the normal or the unwinding edge. A
"`with` region" is a call; a region that is not already a function is
written as a local function.

Control-member exits:

* `resume(values)`: return to the operation's call site. Invariant must
  hold again.
* `unwind(values)`: transfer to the `unwind` block of the installing call,
  running cleanup blocks of the frames in between (§5.2).
* `become op(...)`: delegate to another operation or function.

No form captures a continuation. Lowering is direct: a capability in a row
becomes a hidden second-class parameter holding code pointers and the
handler's frame pointer; `fn` members and `resume` become ordinary
call and return; `unwind` becomes a non-local exit through cleanup blocks.
A handler statically known at a call site is specialised into the callee.

### 6.3 Platform

`program @main` receives the target's platform capabilities. `Sys`
(raw system calls) and `Foreign` (calling `extern` functions) have no
handlers and are discharged only by the entry point. An `extern`
declaration's signature is an axiom and is reported as one (§8).

## 7. Concurrency

Non-atomic access needs a points-to resource, and those are linear, so
well-typed programs whose statements hold (§8.2) have no data races, by
construction. Sharing goes
through three mechanisms.

**Fractions.** `p ↦{q} T v` splits and rejoins; any fraction reads, only
the whole writes.

**Invariants.** `inv N R` is persistent. It is created by a ghost
instruction that gives up `R` for good, and opened around exactly one
atomic instruction:

```
open %i as %r {
  %old = atomicrmw add i64, %p, 1 using %r as %r1 by pf
  shift %r1, %tok ⇒ %r2, %tok1 by counter_step
} close %r2
```

Namespaces `N` and a mask on the typing judgement prevent opening an
invariant twice. An invariant whose content mentions another invariant is
guarded by `▷`, which one physical step strips.

**Ghost state.** `own γ a` for an element `a` of a user-declared resource
algebra (a pure-layer structure with a validity predicate and composition).
`ghost.alloc` creates a name; `shift` performs frame-preserving updates.

Atomic instructions: `atomic load`, `atomic store`, `atomicrmw`,
`cmpxchg` and `fence`, each naming a memory ordering: `relaxed`,
`acquire`, `release`, `acq_rel` or `seq_cst`. What the orderings mean is
§7.1.

Threads come from a `Thread` capability: `spawn` takes a function and its
linear arguments; `join` returns its linear results. Locks, channels and
reference counts are library code proved against these rules.

### 7.1 Weak memory

Orderings weaker than `seq_cst` mean something, and `lemmyi` says what. Its
model is a **promising semantics**: views and histories, plus promises.
It is not invented here. `lemmyi` follows Promising 2.0 [PS2], and where
this section and that paper disagree on the model, the paper is right
until `lemmyi` exists. §12 lists the work this section rests on and how
much of each has been read.

**Histories.** A location accessed atomically does not hold one value. It
holds a history of *messages*, each a value, a timestamp interval
`(from, to]`, and a view. Intervals of messages to one location never
overlap.

**Views.** Each thread has a view: for every location, the timestamp up to
which it has seen. A load may return any message not older than the
thread's view of that location; which one is an oracle choice (§8.3). A
store adds a message newer than the thread's view of that location, but
not necessarily newest in the history; where it lands is also an oracle
choice.

**Orderings move views.**

| Ordering | Effect |
|---|---|
| `relaxed` | A load advances the thread's view of that one location only. A store's message carries nothing but itself. |
| `release` (store) | The message carries the writer's whole view. |
| `acquire` (load) | The reader's view absorbs the view carried by the message it read. |
| `acq_rel` | Both, on a read-modify-write. |
| `seq_cst` | `acq_rel`, and the access is ordered against a single global view, as a `fence seq_cst` beside it would. |

`atomicrmw` and a successful `cmpxchg` read a message `(f, t]` and write
one whose interval starts at `t`. Since intervals cannot overlap, no
other message can ever be placed between the two, and two updates cannot
both read the same message. The message read need not be the newest.
`cmpxchg` names two orderings, for success and for failure.

**Promises.** A thread may *promise* a store before reaching it: the
message joins the history at once, and other threads may read it. A
store that is `release` or stronger cannot be promised.

**Certification.** After every step, a thread with promises outstanding
must be able to fulfil all of them by running alone. "Alone against the
memory as it stands" is too weak and "against every memory that extends
it" is too strong for a compiler that analyses value ranges; [PS2]
replaces both with one memory, the **capped memory**, determined by the
current one: every gap between adjacent messages is blocked, and each
location gets one extra newest message repeating its newest value. In
`lemmyi` the oracle supplies the certifying run with the promise, and
`step` replays it against the capped memory, which is a finite
computation. A proposal that fails is not a behaviour.

**Reservations.** A thread may reserve the interval immediately after a
message without yet writing to it, which stops any other thread's update
from reading that message. This is the read half of an update done
early. It is what lets a promise be certified across the thread's own
later `atomicrmw`, and it corresponds to a load-exclusive followed later
by a store-exclusive on ARM.

**Non-atomic stores** are never promised in `lemmyi`. [PS2] allows it; in
Lemmy a non-atomic location is reachable only through its exclusive
owner, so no other thread could observe the promise. That argument is
ours and is not from the paper.

Promises are what let a load appear to observe a store that its own
thread makes later. Hardware permits this (ARM, RISC-V), so admitting it
in `lemmyi` is what allows `lemmyc` to compile a relaxed access to a bare
load or store on those machines and to reorder independent accesses,
with nothing added.

**Non-atomic access** is unchanged. A location being accessed
non-atomically has one value; a non-atomic access by a thread whose view
has not caught up with every write to that location is stuck. Typing
rules this out, as it rules out every race (§7).

**An oracle that never promises, never reserves, places every store
newest in its location's history, and always returns the newest
message** yields
exactly the sequentially consistent executions. That is the
default for running a program under `lemmyi`; a `🎲` explores the rest.

#### Objective and subjective resources

Under weak memory a thread that learns a pointer through a relaxed load
has no guarantee of having seen the writes that initialised what it points
to. The typing rule that captures this classifies resources:

* **Objective** resources are true from every thread's view: ghost state
  (`own γ a`), the knowledge that an invariant exists (`inv N R`),
  ownership of an atomic location (`p ↦ₐ T v`), and facts about a place's
  history. They may be given and taken by an atomic operation of any
  ordering.
* **Subjective** resources are true only from a view that has seen enough:
  ownership of ordinary memory, `p ↦ T v`, and anything containing it.
  A thread may give one at a store that is `release` or stronger, and
  may take one only where its view, after the instruction, covers the
  view the resource was recorded at (below): by an acquiring read, or
  because the thread put it there itself.

An invariant is objective; what is inside it need not be. `inv N R` may
hold subjective resources, each recorded with the view of the thread that
put it there, whether by the ghost instruction that created the invariant
or by a later operation. Opening the invariant around an instruction
yields the objective part of `R` to any ordering, and a subjective part
recorded at view `V` only if the thread's view includes `V` once the
instruction has run.

The rule is about views, not about one particular store. A thread's view
comes to include `V` by acquiring any message that carries at least `V`.
A `release` message carries its writer's whole view, including what the
writer itself acquired earlier, so views pass along chains of messages:
the popper of §4.7 may take an item that was released by a push several
operations back.

Three more things move views:

* `spawn` starts the child with the parent's view, and `join` adds the
  child's final view to the parent's. Subjective resources may therefore
  be passed as linear arguments and results of a thread.
* `p ↦ T v` becomes `p ↦ₐ T v` by a ghost instruction. The location's
  history then begins with one message holding `v` and carrying the
  converting thread's view, as a `release` store would.
* `p ↦ₐ T v` becomes `p ↦ T v` again only for a thread that holds all of
  it and whose view includes the newest message, which it shows with the
  receipt of an acquiring read or of its own write.

So the first acquisition of a new lock checks: the creating thread's
view is on the initial message, and the `acquire` `cmpxchg` that reads it
absorbs that view.

A place operation (§4.6, §4.7) names its ordering, and the rule is checked
where the operation is declared: an `op` whose `take` contains a
subjective resource on a `relaxed` load is a type error there, not a
surprise at a use site. `Objective R` is a class, like `Affine` and
`Persistent`.

A shared place that offers a plain `atomic load` must declare an order on
its abstract states, which every write operation advances. Such a load
does not see *the* state; it sees some state no older than the last one
this thread observed, and takes an objective, persistent lower bound
(`seen s`) as its receipt. The same holds for any place with a plain
`atomic store`, because an update may succeed against a message that is
not the newest. Only a place in which every read and every write is an
update needs no order: there each success extends the one chain of
messages, so it has seen the current state.

So, reading the lock of §4.6: `release` is a plain store, so the lock
declares an order (the count of hand-overs, as ghost state);
`acquire` is a `cmpxchg` whose success ordering is `acquire`, and
`release` is a store with ordering `release`, which is
exactly what lets the protected resource `R`, ordinary memory included,
pass from one holder to the next. With `relaxed` in either place the
declaration would not check.

#### Where the proof rules come from

The objective/subjective rules are those of logics built for the view
model *without* promises ([iGPS], [RBrlx]). `lemmyi` has promises, so the
rules need a reason to hold there. There are two cases.

**Programs whose racing accesses all synchronise.** [PS2] proves
(Theorem 6.5, DRF-Promise): if in every state reachable *without
promises* any two accesses by different threads to one location, one of
them a write, are both release/acquire or stronger, then the program has
the same behaviours with promises as without. For such a program the
promise-free model is the whole truth and the rules above apply as they
stand. Typing can establish the hypothesis: it is a property of which
orderings the operations of each shared place use.

[PS2] also proves the matching results for a lock built exactly as in
§4.6, an acquire `cmpxchg` and a release store (Theorems 6.7 and 6.8):
if the program is race-free on everything but its locks, in the
release/acquire model or in the sequentially consistent one, it has only
that model's behaviours.

**Programs with racing relaxed accesses** (a statistics counter, a
published flag) fall outside that theorem. The rule for them stays as
stated: a relaxed operation gives and takes only objective resources.
[SLR] proves a logic of this kind sound for the earlier promising model,
by showing that what holds without promise steps holds with them. Its
exact fragment has not been compared with Lemmy's rules.

**What Lemmy can claim today.** The cited results are mechanised in Coq,
about those papers' languages. Lemmy needs them in the pure layer, about
`lemmyi`. Until they are carried over, each is an *assumed* statement in
the standard library naming its source, reported by every concurrent
program (§8.2). The first case is a port of a known proof; the second is
research.

A place author may always bypass the rules and prove an operation
directly against `lemmyi`.

#### Targets

The machine models (§8.5) are weak too: store buffers for `X86_64`, and
for `Aarch64` the operational model of [PARM], which is itself a
promising model and is proved there equivalent to the architecture's
axiomatic model. `lemmyc`'s equivalence statement is about those, so the
mapping of orderings to instructions (bare `ldr`/`str` for relaxed,
`ldar`/`stlr` for acquire/release on ARM; plain moves and a locked or
fenced store for `seq_cst` on x86) is proved, not tabulated.

The proofs have a precedent to follow. [PS2] (Theorem 6.9) shows every
behaviour of the intermediate model of [IMM] is a behaviour of the
promising model, and [IMM] carries that to x86-TSO, POWER, ARMv7, ARMv8
and RISC-V. One condition matters to a back end: the result needs a
control dependency from the read half of every update to its write half.
`cmpxchg` has one naturally. A fetch-and-add compiled to a
load-exclusive/store-exclusive loop on ARMv8 does not, and under that
theorem the back end must add one; the paper conjectures it is
unnecessary and leaves that open.

## 8. Proofs, evidence and trust

A proof position (`by pf`, a ghost argument) holds a term, or a tactic
block that elaborates to one. Tactics are forms (§5.4) and are not
trusted; what the kernel
checks and the build caches is the term.

Two further forms may stand where a `by …` clause is expected. They are
**weak proof terms**: they satisfy the checker without giving the kernel a
proof of the statement as written.

### 8.1 Weak proof terms

```
%r = udiv %a, %b ⚠️                  check %b ≠ 0 here; trap if not
%i1 = add.nuw %i, 1 🎲               fuzz the no-overflow claim at commit
%r = shl %a, %n ⚠️🎲                 check %n < N here, and fuzz that it holds
```

**`⚠️`, the runtime check,** tests the statement when control reaches it.

* The statement must be *reflectable*: a proposition over machine values
  in scope, built from comparisons, boolean connectives, pure instructions
  and pure-layer functions that unfold to those, so that the daemon can derive an `i1`
  expression `e`, made only of pure instructions of §3, and a kernel
  proof of `e = 1 ↔ P`. Nothing recursive and nothing that allocates can
  be checked this way; such a test is written as a function and called. A statement that
  mentions a ghost value, a quantifier over an unbounded domain, or a
  resource is rejected.
* It is sugar for computing `e`, branching on it, and `trap` on the false
  edge. The proof the instruction needs is the one the true edge binds
  (§3), so `⚠️` raises **no statement**: nothing is stored, shared or
  looked up, and another site with the same proposition is unaffected.
  A program that wants any other failure behaviour writes the `br` itself.
* It is code. Unlike every other proof form, adding or removing it changes
  the body's hash (though not the interface hash, §10.1).
* It is allowed only at proof positions inside a `fn` body.

**`🎲`, the fuzz,** tests the statement before the program runs.

* The statement, closed over its context, is `∀ context, hypotheses → P`.
  A Lean worker samples the context, discards samples that fail the
  hypotheses, and evaluates `P`, using Lean's property-testing machinery;
  the types involved need the instances that requires.
* **`🎲` is a token, and fuzzing happens in the background.** Writing it
  says: accept this for now and go and look for a counterexample. The
  commit does not wait. The statement is recorded as **fuzzing**, with
  the samples drawn so far, and becomes **fuzzed** once the budget is
  spent with none found. The daemon keeps drawing after that when idle.
* **A counterexample is a bug against the branch.** It is filed as an
  object: the statement, the site, the falsifying values, and the
  namespace state it was found in. `lemmy bugs` lists them, and
  `lemmy status` leads with them. The statement becomes **refuted**. A
  build refuses any program that reaches a refuted statement, under
  every setting; `--deny` has no say. The bug closes when the site is
  changed so that the statement is no longer raised, or is raised with
  hypotheses the counterexample fails.
* Too few samples surviving the hypotheses is reported the same way, as
  a bug saying the generator cannot reach the statement.
* No kernel term exists. Like any evidence a fuzz record attaches to the
  statement and changes no hash; a later proof replaces it.
* **Fuzzed evidence is checked in.** The record is an object in the
  codebase (§10.1): the generator's hash, the seed, the sample count, and
  whatever was observed from outside the system. Anyone can re-run it and
  must get the same result, and it travels with `push` and `pull` like any
  definition. "It was fuzzed" is never a bare flag.
* `🎲(samples := n)` and `🎲(gen := g)` set the budget and a custom
  generator.

The two combine as `⚠️🎲`: the check stays in the code, and the
statement that it never fires is raised and fuzzed. That statement is
reported, and no pass may reason from it under any `facts` setting, so
the check is never removed on its strength.

### 8.2 Evidence states

A statement is in one of these states, strongest first:

| State | Meaning | Can it be false at run time? |
|---|---|---|
| **proved** | the kernel accepted a term that uses no axiom beyond the three of Lean's theory (`propext`, `Classical.choice`, `Quot.sound`) | not if its hypotheses hold; see *grounded* (§8.4) |
| **fuzzed** | `🎲` spent its budget and found no counterexample | yes |
| **fuzzing** | `🎲` is still drawing samples | yes |
| **assumed** | `sorry "reason"`; or the kernel accepted a term that uses some other `axiom`, an `extern` signature, or a library statement that is itself assumed | yes |
| **open** | no evidence yet. Only a demanded statement can be open (§8.6); a site in a function body always carries evidence someone chose (§5.5) | yes |
| **refuted** | a counterexample is on file as a bug (§8.1) | it is false |

**Checked** is not a state of a statement. It is a property of a site: a
`⚠️` there supplies the proof by branching, and the program may stop at
it. The daemon reports checked sites per function alongside the
statements.

The states are for reporting and policy only. The daemon reports each
function's transitive statements by state and its checked sites, and a
build names what it refuses: `--deny open,assumed,fuzzed,checked`.

In the kernel theorem for a function (§8.3), *fuzzed*, *assumed* and
*open* statements appear as hypotheses: the theorem says the function is
correct if they hold. A statement that is not proved and is false at run
time is the one way a Lemmy program can go wrong; §8.4 says what compiled
code then owes.

### 8.3 `lemmyi`: the definition of the language

Lemmy's meaning is an interpreter, `lemmyi`, written in Lemmy's pure
layer. Because the pure layer is Lean's theory, `lemmyi` is an ordinary
total function whose own meaning is fixed by the kernel: nothing about it
is circular, and no translator stands between the specification and the
logic.

* `lemmyi` interprets the **erased core**: SSA with machine values,
  memory, capabilities and threads, without ghost or linear content.
  Erasure is a simple, specified function from checked programs.
* It is a step function, `lemmyi.step : Config → Oracle → Event × Config`.
  A configuration holds the code, every thread's frames, view,
  outstanding promises and reservations, and memory: a map from addresses to bytes, with
  a message history for each location accessed atomically (§7.1). Running is iterating `step`; a fuelled
  `run` is derived from it.
* An **event** is silent, a final outcome (`ret`, `trap`), or a request to
  the platform (a `Sys` or `Foreign` call) that the environment answers.
  Programs that talk to the world are therefore still pure functions of
  what the world said.
* The **oracle** supplies every choice the language leaves open: which
  thread steps next, where an allocation lands, what bytes fresh memory
  holds, which message a weak load returns, where a store's message is
  placed in a location's history, which promises and reservations are
  made and which reservations cancelled (§7.1), and where each
  function's code and each `global` is placed (chosen once, before the
  first step). A property of a program is a property over all
  oracles.
* The **configuration** fixes what is known before the run: the target's
  parameters (§9.1) and the set of features the processor has. `cpu.has`
  (§3.2) reads that set; it is not a choice and not an event.
* A step that would be undefined (a load outside mapped memory, a division
  by zero) makes the configuration **stuck**. Typing rules stuck out on
  every run where the statements the program rests on hold (§8.2).
* A **behaviour** is either a finite trace of events with an outcome, or
  an infinite trace of events. The outcomes are: *returned* with a
  value, *trapped*, *unwound* out of the entry with a cause, *diverged*
  (runs forever after its last event), and *stuck*. A program that emits
  events forever has its infinite trace as its behaviour. The same
  definition applies to a machine model (§8.5), where an instruction the
  model does not cover is stuck.

There is no separate specification of typing. The static rules of §1–§7
are justified, not postulated:

1. A separation logic (weakest preconditions, invariants, ghost state) is
   defined over `lemmyi.step`, with an adequacy theorem proved once: a
   program with a proved triple never gets stuck, and its results satisfy
   its postcondition.
2. For each `fn`, the checker produces a theorem that the erased body
   satisfies the triple its signature denotes. Ghost binders become
   universally quantified variables and hypotheses; linear binders become
   conjuncts under `∗`; `Persistent` resources go in the persistent
   context.

A program is well typed when (2) exists and the kernel accepts it. The
checker is a proof-producing front end, and a wrong checker cannot make a
bad program acceptable. Lean's theory is not extended.

Where this prose and `lemmyi` disagree, `lemmyi` is right and the prose is
a defect.

### 8.4 `lemmyc`: the compiler

`lemmyc` is written in Lemmy's executable layer and compiles the erased
core to each target of §9. A back end is nothing special: it is a Lemmy
function from the erased core to bytes, together with a machine model,
whose type is the statement below. Anyone can commit one, `lower … to`
accepts any definition of that type, and `trust` (§9.3) decides whether a
build will use it. The erased core is the interface, and it is stable by
construction, being what `lemmyi` is defined over.

`lemmyc` has a second source language: the pure layer. Forms (§5.4) and
static arguments (§5.3) are pure-layer code that runs on every commit, and
the daemon that runs them is itself to be a Lemmy program, so pure-layer
functions must be compiled to native code, not reduced by the kernel.
`lemmyc` therefore compiles pure-layer definitions to the erased core,
with the statement that the compiled function computes what the definition
denotes. This is the same job `lemmy0` does crudely for `lemmyi` (§9.6).
Kernel reduction remains the meaning; compilation is how it is made fast. Its correctness is not a separate artefact; it
is `lemmyc`'s type. Each target has a machine model in the pure layer
(§8.5), and `lemmyc`'s entry returns, as a
ghost result, a proof that

> every behaviour of the emitted bytes on the target's machine model is a
> behaviour `lemmyi` allows for the source program,

with two stated exceptions.

*Stack.* The emitted code may `trap` on exhausting its stack.

*False statements.* A program may rest on statements that are fuzzed,
assumed or open (§8.2). Each has a **site**: the program point where the
weak evidence is written, be it the `by` of an instruction, a `have`, or
a ghost argument at a call. A statement is false on a run when control
reaches its site with values that falsify it. From there `lemmyi` may get
stuck, at that instruction or at a later one whose proof used the false
fact. This is the one form of undefined behaviour Lemmy has. It exists
only where a build was allowed to proceed without proof, it is reported,
and `--deny` removes it. What compiled code owes on such a run depends on
`facts` (§9.3):

* `facts := Proved`: the emitted code's behaviour agrees with `lemmyi`'s
  up to the step at which the run first reaches the site of a false
  statement. From that step on, nothing is owed. A pass may reason from
  a proved statement only at points where its hypotheses are in scope,
  and those all lie after the sites that introduced them, so nothing
  earlier is disturbed.
* `facts := Any`: nothing is owed about the run at all, because a pass may
  have used the statement to transform code that executes earlier.

A term that leans on an `axiom` outside Lean's three makes the statement
it proves *assumed*, not proved, and that statement's own position is the
site: an axiom is false, if at all, wherever it is used. An `extern`'s
signature has its site at each call.

A statement is **grounded** when it is proved and so is every statement
its proof could have used: every hypothesis in scope at its site, and,
for a function's ghost parameters, what every caller supplies. Grounded
is what "cannot be false at run time" means; *proved* alone is relative
to its hypotheses. The daemon reports both.

On runs where no such statement is false, which is every run of a program
whose statements are all proved, the theorem holds without qualification.

Every pass states its part of this theorem from the day it is written.
What may vary is the evidence:

* A released `lemmyc` is built with `--deny open,assumed` over its own
  definitions. No equivalence statement in it is missing or waved through.
* `🎲` is allowed. Fuzzing an equivalence statement is differential
  testing against the definition: sample programs and inputs, run the
  pass's output on the machine model and the source under `lemmyi`, and
  compare. This is what lets `lemmyc` be started as soon as `lemmyi`
  runs, before the proof libraries it will eventually need exist.
* The daemon reports how many of `lemmyc`'s statements are fuzzed rather
  than proved, per pass. That number is the measure of how far `lemmyc`
  is from done, and replacing a `🎲` with a proof changes no hash (§10.1).
* Each build chooses which passes it will accept, with `trust` (§9.3):
  `verified` takes only passes whose statements are all proved; `mebro`
  also takes passes resting on `🎲`.

A pass may be proved once for all inputs or may validate each output and
fall back when validation fails; either way its signature carries the
statement.

### 8.5 Machine models

Each target of §9 has a machine model: an interpreter for that machine,
written in the pure layer in the same style as `lemmyi`. It is a step
function over a machine configuration, taking a tape that supplies every
choice the machine leaves open (interleaving, store-buffer flushes,
unspecified flag or register contents, which of several permitted results
a GPU returns). `X86_64` and `Aarch64` models interpret machine code;
`SpirV` and `Wgsl` models interpret modules. Each CPU model includes the
machine's weak memory: store buffers for `X86_64`, and for `Aarch64` the
promising model of [PARM] (§7.1).

A model is used in two directions, and they are kept apart.

**Validation: the real machine is within the model.** A model is only
worth proving against if real implementations do nothing it does not
allow. That cannot be proved; it is tested, permanently:

1. A fuzzer generates programs for the machine, in its own instruction
   set or module format, with inputs.
2. Each is run on real implementations: physical processors, and for the
   GPU targets real drivers on real devices. The observed results are
   recorded.
3. For each recording, the claim is: *there exists a tape on which the
   model, given the same program and inputs, produces the recorded
   result*.

Each recording is checked in as data: the program, the input, the
implementation, and what was observed. For a given model the daemon
raises, without anyone writing it, one statement per recording, exactly
the claim above (§8.6 shows its form). A search finds the tape. The search is untrusted; checking a
found tape is a computation, so a recording with its tape is a *proved*
statement.
A recording for which no tape exists refutes the model, and is an error
to be fixed in the model, never in the recording.

The general claim, that every behaviour of a given implementation has a
tape, is a statement in the store with `🎲` evidence that never becomes a
proof. Its evidence is checked in like any other (§8.1), and here that
means the corpus itself: every generated program, the result each
implementation gave, which implementation that was, and the tape that
reproduces it. Each such triple can be re-checked by anyone by running the
model, without access to the hardware. Because the statements are raised
per model, rebinding a model raises all of them again against the new
definition: the old tapes prove nothing about it, and its count of met
statements starts at zero. A build names the hash of the model its
validation figures refer to, and `lemmyc`'s theorem is about that same
hash.

**Refinement: the compiler stays within `lemmyi`.** Against the same
model, `lemmyc` is proved to emit only code all of whose behaviours, on
every tape, `lemmyi` allows for the source (§8.4). That is a proof and
involves no testing.

Together: what a real machine does is within the model (tested), and what
the model does with compiled code is within `lemmyi` (proved).

Three consequences:

* **A loose model is safe; a tight one is not.** If the model allows more
  than hardware does, validation still passes and the compiler proof is
  merely harder. If it allows less, validation is what catches it. The
  fuzzer is therefore aimed at the corners where models tend to be too
  tight: flags, weak-memory interleavings, float rounding, unspecified
  values.
* **What is not modelled cannot be emitted.** An instruction or construct
  the model does not cover makes the model stuck. Stuck is a behaviour
  (§8.3), and one `lemmyi` never allows a program whose statements hold,
  so the inclusion of §8.4 itself rules it out, as it rules out compiled
  code that runs forever where the source returns. The model need only cover what
  `lemmyc` emits, and the fuzzer need only cover what the model covers.
* **Validation is per implementation.** A model validated on one
  processor or driver says nothing about another. A build can name the
  implementations it requires validation against.

### 8.6 Demands

A **demand** says what must exist and how well it must be supported,
without supplying it. Demands are how a piece of work is specified before
it is done.

**Demands are for reading; implementations are for exactness.** A demand
file should be something a person can scan and judge: plain signatures,
shapes written as ordinary code, one line per evidence requirement.
Everything exact and verbose (proofs, resource threading, orderings,
handlers) belongs to the implementation that meets it. Nothing is lost by
this: each readable construct below expands, deterministically, to the
precise interface that callers are checked against.

```
demand def  valid : Doc → Prop

sketch parse_spec  : Bytes → Option Doc
sketch render_spec : Doc → Bytes

demand fn @parse  (text : Slice i8) → (doc : MaybeOwned Doc)  / { Alloc }
   refines parse_spec
demand fn @render (doc : Borrowed Doc, out : Buffer i8) → (out : Buffer i8)
   refines fun d old => old ++ render_spec d

demand theorem roundtrip : valid d → parse_spec (render_spec d) = some d
   needs proved

demand theorem parse_total : (parse_spec bs).isSome ∨ malformed bs
   needs 🎲(samples := 100000)

demand def  malformed : Bytes → Prop
demand @parse meets proved, total, no ⚠️
```

A `sketch` with no body is a `demand def`: someone must supply the pure
function. `Bytes` is `List ⟦i8⟧`; machine integers have no signedness
(§2). `MaybeOwned Doc` is a bundle modelling `Option Doc`.

Three things keep a demand this short:

* **Bundles.** A bundle names a group of binders and what they model:

  ```
  bundle Slice (T : MType) models (xs : List ⟦T⟧)
     := (%p : ptr, %n : i64) ghost (q : Frac) ghost (%h : xs.length = %n.toNat)
        lin (%o : %p ↦{q} [T] xs)

  bundle SliceMut (T : MType) models (xs : List ⟦T⟧)
     := (%p : ptr, %n : i64) ghost (%h : xs.length = %n.toNat)
        lin (%o : %p ↦ [T] xs)
  ```

  Every name in a bundle's body is a parameter of the bundle, a `models`
  name, or one of its own binders; nothing is free. A bundle expands by
  position:

  | Where | Expansion |
  |---|---|
  | parameter `a : B` | the bundle's machine, ghost and linear binders as parameters, with the modelled value as one more ghost parameter |
  | result `r : B` | the same binders as results, the modelled value a ghost result |
  | same name as parameter and result | the parameter expansion; then, as results, a new modelled value and every binder whose type mentions the modelled value or a `var` binder, restated at the new values. Other binders are the parameter's own, unchanged |

  A machine binder that an in-place update may change is marked `var` in
  the bundle (`Buffer`'s length is; `SliceMut`'s pointer and length are
  not). So `@sort`'s result carries `xs'`, the proof
  `xs'.length = %n.toNat` and the points-to at `xs'`, with `%p` and `%n`
  unchanged, and the caller again holds a `SliceMut`.

  `text : Slice i8` in a signature stands for those binders, and `text`
  in a theorem or a `refines` clause stands for the modelled value.
  Reading takes a `Slice` at any fraction and gives it back; a function
  that writes in place takes a `SliceMut`. Bundles are written once,
  precisely, by whoever defines the representation.
* **Theorems over models.** A demanded theorem is a pure-layer statement.
  It cannot apply a `fn`, which has no meaning as a pure function (§5.1).
  It speaks of a function through the sketch that function `refines`,
  with free variables universally quantified.
* **Sketches**, below, for saying how something should be computed
  without writing it.

| Demand | Asks for | Met when |
|---|---|---|
| `demand def` | a pure definition of that type | one is bound to the name |
| `demand fn`, `demand handler` | an implementation of that signature | a body with exactly that interface (§10.1) is bound to the name |
| `demand place`, `demand resource` | the declaration with its operations' `give`/`take`, without `repr`, bodies or proofs | a full declaration matching it is bound |
| `demand theorem … needs E` | evidence for the statement | its evidence state is at least `E` (§8.2), and a fuzz record meets any budget `E` names |
| `choices` in a demand file | the machine-level capability it models | a capability with that model is bound |
| `demand @f meets …` | a standard of evidence for a definition | every statement `@f` depends on, transitively, is at least that state; `total` and `no ⚠️` likewise |

* **A demand is an interface.** Code may refer to a demanded name before
  anything meets it, and is checked against the demand alone. That is the
  rule callers already live by (§5); a demand is a signature whose body
  has not arrived. Whole layers can be written and proved top-down.
* **Unmet demands are reported, not hidden.** `lemmy status` lists them.
  `lemmy build` refuses a program that reaches an unmet `def`, `fn`,
  `handler`, `place`, `resource` or capability demand, and applies
  `--deny` to evidence demands.
* **Meeting a demand is an ordinary commit.** An implementation binds a
  definition to the demanded name; a proof or fuzz record attaches to the
  demanded statement. Neither changes the demand.
* **Evidence demands set a floor, not a ceiling.** `needs 🎲` is met by a
  fuzz record or by a proof. `needs proved` is met only by a proof. A
  budget is spelled as in §8.1 and is a minimum:
  `needs 🎲(samples := n)` is met by a record showing at least `n`
  samples that survived the hypotheses, drawn by the default generator
  or, if the demand says `gen := g`, by `g`. A record from any other
  generator does not count.
* **A demand and what meets it share a name.** A name maps to a pair:
  the demand, if any, and the definition, if any (§10.2). A reference
  resolves to the definition when there is one and to the demand
  otherwise. A `demand fn`'s interface hash is by definition that of a
  `fn` with the same signature, so when an implementation arrives every
  dependent is rewritten to it with nothing rechecked. A later commit
  that changes the definition's interface away from the demand's leaves
  the demand unmet and is reported as that.

  A demanded *pure* name (`demand def`, a bodyless `sketch`) is
  different, because a pure definition's interface is all of it. A
  demand's own statements and signatures refer to such a name by name,
  not by hash, so `roundtrip` is one demand before and after
  `parse_spec` is defined. When the definition arrives, dependents are
  re-pointed at it and rechecked, and evidence gathered against the
  bodyless name does not carry over. Bodyless sketches are counted with
  `demand def` everywhere demands are listed.
* **Changing a demand is an interface change** (§10.3); meeting one is
  not. Who must approve a changed demand is each codebase's policy, not
  the language's.

#### Sketches and `refines`

A demand can fix the *shape* of a function and leave the rest to the
implementer. The shape is a **sketch**: a pure function written against a
capability. The capability's operations are the holes, and the handler the
implementation runs under is what fills them.

```
choices SortChoices (T) {
  cutoff : Nat
  pivot  : List T → Nat       where xs ≠ [] → pivot xs < xs.length
  small  : List T → List T    where Sorted (small xs) ∧ Perm (small xs) xs
}

sketch sort_shape : List T → List T / { SortChoices T }
   := fun xs =>
        if xs.length ≤ cutoff then small xs
        else let p := xs[pivot xs]
             sort_shape (xs.filter (· < p)) ++ xs.filter (· = p)
               ++ sort_shape (xs.filter (p < ·))

demand fn @sort (a : SliceMut T) → (a : SliceMut T)
   refines sort_shape
   meets proved, total
```

* **`choices`** declares a capability by its model: the pure signature of
  each operation and the law it obeys. The machine-level member
  signatures are the implementer's to write, as a capability whose model
  this is.
* **Demand handlers.** Every capability in a sketch's row is answered by
  a **demand handler**: a pure state machine, with a state type, a start
  state, and for each operation a pure function from the arguments and
  the state to the answer and the next state.

  ```
  model Rng.Xorshift : ⟦i64⟧
     := start 0x9E3779B97F4A7C15
        on next => fun s => let s' := xorshift s; (s', s')

  model SortChoices.MedianOfThree (T) : Unit
     := on cutoff   => fun s => (16, s)
        on pivot xs => fun s => (median3 xs, s)
        on small xs => fun s => (insertion_sort xs, s)
  ```

  The state is a pure-layer value and the steps are pure-layer functions,
  so a sketch under its handlers can be evaluated, by `lemmyi`, by a
  `🎲`, or in a proof. Nothing is added to the pure layer: a sketch is an
  ordinary total function in state-passing form, and `pivot xs` inside it
  is the handler's `pivot` step.
* **How pure code calls an operation.** A sketch's row is shorthand for
  taking a demand handler for each capability as a parameter. Members
  must be `fn` members with no linear parameters, or `ctl` members that
  end the script (below).
* **A machine handler refines a demand handler** when its `inv` resource
  (§6.2) relates its machine state to a model state, and each member,
  run from related states, returns the model's answer and leaves related
  states. That is the handler's meaning with the machine detail removed.
* **`refines S`** in a signature means: there is one demand handler for
  each capability in the sketch's row such that on every call, from the
  handlers' current states, the modelled results equal `S` applied to the
  modelled arguments, and the states advance as `S` advances them. Bundles
  supply both sides; `refines S at inputs ⇒ outputs` names them
  explicitly when the correspondence is not positional. Where the sketch returns a predicate rather
  than a value, the outputs must satisfy it; that is how a sketch leaves a
  result partly open.
* **The implementation names the handler** and proves the equation:

  ```
  fn @sort … fills SortChoices T by @tuned
  ```

  It may actually call the operations, in which case the handler is
  specialised into the body and costs nothing (§6.2), or it may use the
  handler only as the witness and compute the same results another way.
  Refinement is about results, not structure: an in-place, unrolled,
  vectorised body refines the sketch as well as a literal transcription.
* **Constraints on holes are member contracts.** Nothing new is needed to
  say what a filling must satisfy; the capability already says it.
* **Callers see the sketch, not the handler.** To a caller the model is
  one opaque value per function, `@sort.model`, known only to obey the
  contracts. It is the same value at every call, so two calls on equal
  inputs give equal results, and it cannot be unfolded. A `🎲` over a
  statement that mentions it does not look inside either: it draws the
  model from a generator of lawful models that the `choices` declaration
  supplies, and is rejected if there is none. Fuzzed evidence therefore
  never depends on which handler a body happened to name. What it can use are theorems about the
  sketch that hold for every model, which the demand file can demand:

  ```
  demand theorem sort_shape_sorts : ∀ model xs, Sorted (sort_shape model xs) ∧ Perm … needs proved
  ```

  The choice of handler is part of the body, not the interface (§10.1):
  retuning `cutoff` or replacing the pivot rule changes no dependent's
  check, because no proof a dependent holds could have depended on which
  model it was. Old and new versions of the function are different
  definitions with different models, never identified.
* **A filling is fixed for the function.** The handler named by `fills`
  takes only static arguments and the function's own parameters, so its
  model is one pure function of those. A handler with state has its
  state in the signature, as a ghost resource the caller threads
  (`SortChoices.at s`), exactly as a trace is (below).
* **A sketch with an empty row has no holes** and pins the function
  completely. Such a function's results are a stated pure function of its
  arguments, which is what makes it usable in types and proofs.

#### Traces

A sketch also says what must be *done*. When its row names a capability
that acts on the world, the operations the sketch performs, in order, are
the trace an implementation is required to produce.

```
sketch hello : Unit → i32 / { Stdio }
   := fun () => write_out "hello, world\n"; 0

demand fn @main () → (status : i32) / { Stdio }
   refines hello under Stdio.BufferedTrace
   meets proved, total, no ⚠️
```

A capability in a sketch's row plays one of two parts, and its
declaration says which:

| | `choices` | traced capability |
|---|---|---|
| Who answers its operations | a handler the implementer picks | whoever runs the program |
| In the sketch's meaning | a demand handler: a pure state machine | events, in order, folded by a trace handler |
| What `refines` requires | some one model makes the results agree | the implementation's trace matches under the trace handler the demand names |

* **Meaning.** A sketch over traced capabilities denotes, for each
  argument, a script: perform this operation, take the answer, continue.
  Answers come from outside, so the script is a function of them. It is
  still pure-layer data; nothing runs.
* **Trace handlers.** What counts as "the same trace" is not fixed by the
  language or by the capability. It is a named **trace handler**: a pure
  fold over a capability's events into an observation.

  ```
  trace Stdio.ExactTrace    : List Stdio.Event
     := start [] ; on e => fun t => t ++ [e]

  trace Stdio.BufferedTrace : (out : Bytes) × (err : Bytes)
     := start ("", "")
        on write_out bs => fun (o, e) => (o ++ bs, e)
        on write_err bs => fun (o, e) => (o, e ++ bs)
        on flush_out    => id
  ```

  A capability may have any number of them, and anyone may write another.
  A trace handler is a demand handler whose answers come from outside:
  its steps take the operation and the state and give only the next
  state. The two are one mechanism.
* **A trace handler says which answers survive it.** Under `ExactTrace`
  each operation's answer is the capability's own. Under `BufferedTrace`
  `write_out` answers `Unit`: an implementation that merges writes has
  no per-write answer to give. A sketch is typed against the answers of
  the handler its demand names, so a sketch that uses the result of
  `write_out` cannot be demanded under `BufferedTrace`; that is a type
  error when the demand is committed.
* **The demand names the one it means.** `refines S under H` requires
  that, given the same answers `H` preserves, the implementation's events
  and the sketch's fold to the same observation under `H`, from every
  starting observation, and that the results agree. Under `ExactTrace`
  the implementation must perform the sketch's operations one for one.
  Under `BufferedTrace` it may write once what the sketch writes in three
  pieces, or the reverse. The freedom an implementer has is thus chosen,
  visibly, by whoever writes the demand, per demand.
* **A demand must be total under the handlers it names.** A demand names
  a trace handler for each traced capability, and may pin a hole's
  handler with `under`. Every operation its sketch mentions must have a
  case in the handler named for that capability; "mentions" is
  syntactic, not a question of what some argument reaches. A demand that
  fails this is ill-formed and is rejected when committed. There is
  consequently no default trace handler: one is always named. Holes the
  demand leaves to the implementer are checked the same way where the
  implementer names the handler, at `fills`.
* **How it is proved.** A traced capability carries a ghost resource
  `C.did t`, the list of events so far. Each operation consumes `C.did t`
  and returns it extended by one event, so the list cannot be forged or
  skipped. `refines S under H` expands to a signature that takes
  `C.did t` and returns `C.did (t ++ es)` with a proof that `es` and `S`'s
  events fold alike under `H`. No new proof rule is involved; it is
  ordinary resource threading, hidden by the readable form.
* **Leaving by `ctl`.** A sketch may perform a `ctl` operation. Its script
  ends there, and the implementation must unwind with the same cause
  after the same trace.
* **Both kinds together.** A row may mix them
  (`/ { SortChoices T, Log }`): every capability in the row is handled.
  The implementer picks the handler for the choices; the demand names the
  trace handler for the rest (`under Log.ExactTrace`).

**Demands may be generated.** A tool can write demands as readily as an
author can. The machine fuzzers of §8.5 go one step further: they check
in recordings as data, and the statements follow from the model:

```
theorem X86_64.validates rec_000417 :
   ∃ tape, X86_64.run rec_000417.prog rec_000417.input tape = rec_000417.observed
```

Recording needs the hardware; proving a statement needs only a search for
the tape, which anyone can run later. A model's validation state is the
count of these statements and how many are proved, for that model's hash.

A recording for which no tape can exist is the model's refutation.

### 8.7 The kernel, and what is trusted

The end state has no foreign code in it. `lemmyk` is a checker for Lean's
type theory, written in Lemmy and proved against a pure-layer
formalisation of that theory's typing judgement. The checker for the
executable and resource layers, the store and the daemon are Lemmy
programs too, compiled by `lemmyc`.

What must then be believed:

* that `lemmyi` says what Lemmy should mean;
* that real machines stay within their models, on the strength of the
  recorded validation (§8.5);
* Lean's type theory itself;
* each statement a build reports as assumed, fuzzed or open.

What need not be believed, because something checks it: the checker, the
elaborator, tactics, the separation logic, `lemmyc`, `lemmyk`.

Self-checking is not left to stand alone. Because the logic is exactly
Lean's, every proof in the store can also be exported and re-checked by an
independent kernel, and `lemmy0` (§9.6) gives an independent way to run
everything. Both stay in service permanently.

## 9. Targets and lowering

Erasure removes ghost and linear binders, proofs and ghost instructions.
What remains is the erased core, in which every instruction is defined
whenever the statements the program rests on hold (§8.4), and which
`lemmyc` compiles. Lowered code is proved to agree with `lemmyi` on its
target's machine model (§8.4).

### 9.1 Targets

| Target | Output | Entry and ABI |
|---|---|---|
| `X86_64` | ELF object | `export "C"` functions, SysV ABI |
| `Aarch64` | ELF object | `export "C"` functions, AAPCS64 |
| `SpirV` | SPIR-V 1.3+ module | `"main"`; stage from the entry's signature (§9.5) |
| `Wgsl` | UTF-8 WGSL text | `"main"`; as `SpirV`, 32-bit only |

A target fixes the address width `W`, which machine types exist natively,
which platform capabilities it supplies (§6.3), which feature capabilities
it discharges (§3.2), what subset of the language it accepts (§9.4), and
its **float mode**: whether subnormals are flushed, whether `fma` is
exact, and its NaN rule. On a CPU target the NaN rule is a function from
an operation and its operands, in order, to the NaN returned, so float
instructions are pure (§3) and `lemmyc` may not commute operands or pick
an encoding where that would change the result. On a GPU target there is
one NaN value (§9.4). The CPU rules themselves are not yet written down;
they are to come from the machine fuzzer (§8.5), not from memory. `W` and the float mode are parameters of `lemmyi`, so a program's
meaning on a target is `lemmyi` at that target's parameters, and the
equivalence theorem (§8.4) is stated there.

C99 is not a target. `lemmyc` emits machine code and shader
modules itself and never goes through a C compiler. The one exception is
outside it: `lemmy0` emits C99 to make `lemmyi` runnable (§9.6). C99 is never reachable from `lower`.

On CPU targets:

* The calling convention for `fn` is Lemmy's own and unspecified across
  versions; `extern "C"` and `export "C"` follow the platform C ABI.
* Stack overflow is a defined `trap`, by guard pages and probes. Proving a
  stack bound is a property a function may opt into later.

### 9.2 `lower`

Lowering is available from the command line (`lemmy build`, §10.4) and
inside the language, as a constant initialiser:

```
global @saxpy_spv = lower @saxpy
    handle Gpu.Workgroup by @wg64
    to SpirV { int64 := false }
```

* The value is a static byte slice: a `ptr`, an `i64` length, and a
  persistent read-only resource over bytes that are **opaque**. No
  statement may depend on what the bytes are, so proofs never reason about
  emitted code.
* Every capability in the lowered function's row must be bound, by the
  target's defaults or by a `handle … by` naming a handler with no run-time
  arguments. Anything unbound is an error.
* The global's identity (§10.1) is the hash of the expression: function
  hash, handlers, target, options. The bytes are a cached build product
  (§10.4), so upgrading the compiler changes no hash.
* For a given build key (§10.4) the bytes are identical on every host.
  Two hosts with the same compiler and different evidence may hold
  different keys, so a build reports the key it used, and a program's
  record names the key of each `lower`ed global it embeds.
* A dependency cycle through a `lower` (a function lowering something that
  reaches itself) is an error.

This is how a CPU program carries its shaders, and how a build tool written
in Lemmy produces object files.

### 9.3 Options

Every target takes:

| Option | Values | Meaning |
|---|---|---|
| `opt` | `O0` `O1` `O2` | how hard to optimise |
| `facts` | `Proved` `Any` | which statements a pass may reason from. `Proved`: proved statements, and what a `⚠️` branch establishes. `Any`: fuzzed, assumed and open statements too. The difference is what is owed on a run where one of those is false (§8.4). |
| `trust` | `verified` `mebro` | which of `lemmyc`'s passes may run. `verified`: only passes whose equivalence statements are all proved. `mebro`: also passes whose statements are fuzzed (§8.4). |
| `features` | set | feature capabilities the target may assume (§3.2) |

`facts` is about the evidence in the program being compiled; `trust` is
about the evidence in the compiler. On the command line they are
`--facts=` and `--trust=`. The default is `--trust=verified`. Under it an
optional pass that is not yet proved is skipped, and if a pass the target
cannot do without (instruction selection, say) is not yet proved, the
build fails and names it; nothing is silently downgraded. The reply to
every build lists the passes that ran and the trust each needed.

`opt` and `facts` never change which programs are accepted, only how they
are compiled and what was relied on. The others select: `trust` may refuse
a build for want of a proved pass, `features` decides which feature
capabilities are discharged, and target options such as `int64` widen or
narrow the accepted subset (§9.4). Passes run before erasure where they
can use proofs: a linear points-to resource is a no-alias fact with
evidence behind it.

`SpirV` adds `int64` and `float64`; CPU targets add stack sizes.

### 9.4 The GPU subset

A function lowered to `SpirV` or `Wgsl`, and everything it reaches, must
satisfy the following. Violations of the structural rules are type errors
located in the function. The evidence rule is a build refusal, like
`--deny`: it depends on the state of evidence, which typing never does.

* **No trap.** `trap` and `⚠️` are rejected; a shader cannot stop.
* **Everything is grounded.** A shader cannot stop and has no checks to
  fall back on, so `lower` refuses a function unless every statement in
  it and in everything it reaches is *grounded* (§8.4): proved, with
  nothing unproved beneath it. The entry's own ghost parameters are
  not `lower`'s to judge: `lower` checks everything else, and `dispatch`
  (§9.5), on the CPU, requires each ghost argument and the proof that
  the buffers split to be grounded, or checked there with `⚠️`.
* **No recursion, no `fnptr`, no `extern`.** The call graph is acyclic and
  fully inlined. `Sys`, `Foreign`, `Thread` and allocator capabilities are
  unavailable.
* **Structured pointers.** GPU targets have no address arithmetic, so each
  `ptr` must resolve statically to one base (a bound buffer or an `alloca`)
  plus a computed offset. `ptrtoint`, `inttoptr`, storing a `ptr` in
  memory, and a block parameter that merges pointers with different bases
  are rejected. Offsets become array indices.
* **No bounds clamping.** Because every access is grounded, the back end
  emits none of the robustness checks a GPU compiler would otherwise add.
* **Scalars.** `i1`, `i32`, `f32` are native. `i8` and `i16` are emulated
  in 32 bits. `i64` and `f64` need the `SpirV` options; `i128` is rejected.
* **NaN payloads are out of reach.** GPU targets do not fix which NaN an
  operation returns. Float types and instructions are the same as
  everywhere, and `lemmyi` returns the canonical NaN, but for a GPU
  target the theorem of §8.4 is stated up to NaN payload: values, memory
  and events are compared with all NaNs of a type identified. The subset
  keeps a program from telling them apart. A `bitcast` from a float
  takes `by pf`, a proof that the value is not NaN (on these targets
  only). And a location keeps the type it was bound or allocated with:
  a `shift` that restates a points-to at another type is rejected. What
  the host reads back from a buffer arrives as the answer to a `Gpu`
  event (§8.3), which is some value the shader's contract allows, up to
  payload.
* **Vectors.** `⟨2..4 × T⟩` map to native vector types; other widths are
  split.
* **Control flow** must be reducible, so that it can be emitted as
  structured loops and selections.

### 9.5 Shader entries and buffers

The `Gpu` library declares the capabilities a shader entry may use. A
handler binds each to a descriptor:

```
Gpu.Storage T         read-write buffer      @storage(set, binding)
Gpu.ReadStorage T     read-only buffer       @read_storage(set, binding)
Gpu.Uniform T         uniform block          @uniform(set, binding)
Gpu.PushConst T       push constants         SpirV only
Gpu.Workgroup         workgroup size         @workgroup(x, y, z)
```

The stage follows from the entry's signature: taking an invocation id
makes it a compute shader; returning a position makes it a vertex shader;
otherwise it is a fragment shader. Inter-stage values are `f32`/`i32`
scalars or vectors of up to four lanes, assigned locations in order.

Invocations of one dispatch run in parallel over the same buffers, so an
entry cannot simply own them. Its signature says what one invocation
owns, as a resource indexed by the invocation id:

```
fn @saxpy(%id : ⟨3 × i32⟩)
   lin (%o : Slot %id) → ret() lin (%o1 : Slot' %id)
   / { Gpu.ReadStorage f32, Gpu.Storage f32, Gpu.Workgroup }
```

The host-side `dispatch` consumes ownership of the whole buffers and
requires a proof that it splits into one `Slot id` per invocation; it
returns the recombined `Slot'` resources when the dispatch completes. Data
races between invocations are thus ruled out by the same rule as between
threads (§7).

The same function is ordinary Lemmy. With host handlers for the `Gpu`
capabilities it runs on the CPU, one invocation per call, which is how
lowered shaders are tested against the semantics.

#### Binding times

A value reaches a shader at one of three times, and each has its own
mechanism.

| When | What | How it is written |
|---|---|---|
| at `lower` | constants baked into the module | `static` parameters (§5.3) |
| per dispatch | buffers, uniforms, push constants, workgroup size | capabilities, bound by handlers at `lower`, supplied by the host at `dispatch` |
| per invocation | ids, vertex inputs, inter-stage values | the entry's machine parameters and results |

#### Uniforms

A uniform is a value the host sets for a whole dispatch and every
invocation reads. It is a capability with one member:

```
capability Gpu.Uniform static (T : MType) (tag : Tag) {
  fn get() ghost (u : ⟦T⟧) → ret(%p : ptr) lin (%r : Gpu.Frozen %p T u) / {}
}
```

* **`Gpu.Frozen p T v`** is read-only ownership that cannot be given
  back or made writable. It is `Persistent` (§4.5), so it may be used any
  number of times and dropped, and it is `Readable`. Every invocation can
  hold one for the same block; nothing can hold a `Writable` for it.
* **The value is one ghost value for the dispatch.** `u` is the same in
  every invocation, so an entry may state requirements on it, and those
  are what make the rest provable:

  ```
  fn @blur(%id : ⟨3 × i32⟩)
     ghost (u : ⟦Params⟧) ghost (h : u.width.toNat * u.height.toNat ≤ len)
     lin (%o : Slot %id) → ret() lin (%o1 : Slot' %id)
     / { Gpu.Uniform Params .params, Gpu.ReadStorage f32, Gpu.Storage f32 }
  ```

  Inside, an index computed from `u.width` is in bounds by `h`, with no
  check. At `dispatch` the host passes the actual `Params` value, and `h`
  becomes an obligation about that value, to be grounded or checked
  there (§9.4). A uniform is thus how a fact the host knows becomes a
  proof every invocation can use.
* **Binding.** At `lower`, a handler gives the block its place in the
  module:

  ```
  lower @blur handle Gpu.Uniform Params .params by @uniform(0, 0),
                     Gpu.ReadStorage f32      by @read_storage(0, 1),
                     Gpu.Storage f32          by @storage(0, 2)
         to SpirV { … }
  ```

  Two bindings with the same `(set, binding)` are an error. The `tag`
  tells apart two uniforms of one type.
* **Push constants** are a second way to supply the same thing:
  `Gpu.PushConst T` has the same member, is bound by `@push_const` with
  no set or binding, may appear once per module, is at most 128 bytes,
  and exists on `SpirV` only. A shader does not know or care which of
  the two a `get` is; that is the binding's choice.
* **Layout is `T`'s own.** The host writes `T.encode v` (§2) and the
  shader reads fields at `T`'s offsets; there is one layout, so the two
  sides cannot disagree. `SpirV` takes the offsets as given. `Wgsl`
  computes layout from the type by its own rules, so the back end
  declares the block in a form whose computed layout is `T`'s, and where
  no such form exists declares it as words and unpacks them. A uniform
  type is built from `i32`, `f32` (and the 64-bit types where the target
  options allow), vectors, fixed arrays and structs of these, holds no
  `ptr`, and is at most 65 536 bytes.
* **On the CPU** the host handler `Gpu.HostUniform T (%v)` answers `get`
  with the address of an ordinary value, which is how an entry is run
  and tested without a GPU.

Read-only storage buffers follow the same pattern with a run-time
length: `Gpu.ReadStorage T` yields `Gpu.Frozen` over `[T]` with its
length as a ghost value the entry may constrain.

### 9.6 Bootstrap

The system can always be rebuilt from nothing but a Rust compiler, a C
compiler and an export of the codebase.

**`lemmy0`** is a small Rust program that reads the exported definitions
`lemmyi` is made of and prints C99. It does one job: make `lemmyi`
runnable. It checks no types and no proofs, optimises nothing, and handles
only one fragment of the pure layer, the **bootstrap fragment**. It is
deliberately too simple to be interesting.

**The bound is on what survives erasure, not on what is written.** Types,
proofs, universe levels, type-class resolution and implicit arguments are
all gone before `lemmy0` sees anything, so `lemmyi` may use dependent
types, structures, classes and monads freely; that is what keeps it short
and easy to reason about. What `lemmy0` reads is an untyped functional
language, the same shape Lean's own compiler reduces to ([Beans]):

| In the fragment | Why |
|---|---|
| constructors and `match` on them | data |
| functions, closures, partial application | without them there are no monads and no `map`, and `lemmyi` gets longer and stranger |
| `let`, and recursion exactly as written | `lemmy0` does not check termination; the kernel already did |
| fixed-width integers, byte arrays, arrays | primitives with direct C99 equivalents |
| `Nat` as a 64-bit value that traps on overflow | a trap is a refusal, never a wrong answer; no big-number library in `lemmy0` |
| reference counting, nothing cleverer | one page of runtime |

| Outside it | Why |
|---|---|
| `axiom`, `noncomputable`, classical choice | nothing to run |
| quotients that compute, well-founded recursion through its recursor | each needs real machinery; write the recursion directly |
| floating point | `lemmyi` models floats as bit patterns with its own arithmetic, so that its results do not depend on the C compiler |
| threads, I/O beyond reading input and writing output | `lemmyi` is a pure step function; the driver around it is a few lines of C |

The test for moving the line: a feature goes in if it removes more from
`lemmyi` than it adds to `lemmy0`. The budget is that `lemmy0` stays
readable in one sitting, about three thousand lines of Rust.

Three things must stay inside the bootstrap fragment, and the daemon
checks that they do:

* `lemmyi`;
* erasure and instantiation (§5.3), which are pure-layer functions and
  ship with `lemmyi`, so that `lemmyc`'s source can be erased during a
  rebuild by code `lemmy0` compiled;
* every pure-layer term `lemmyc` uses as a static argument, since erasing
  `lemmyc` means evaluating them.

The export a rebuild starts from is the stored objects (§10.1). Each
pure definition is stored in three parts:

* its recursive equations as written, with every binder marked as
  *data*, *type* or *proof*;
* the kernel's form of the same definition, with its proof terms;
* the hashes of the forms that elaborated it.

`lemmy0` reads the first: it drops binders marked type or proof and
compiles the rest, checking nothing. That is erasure driven by marks
somebody else computed, which is why `lemmy0` can stay small. The export
holds no erased code and no machine code.

The marks and the equations are products of *elaboration* by an earlier
daemon, and the rebuilt system checks them, having trusted them once:

* `lemmyk` re-checks every kernel form, that each mark agrees with the
  binder's sort, and that the equations follow from the kernel form;
* the rebuilt daemon re-expands the surface text kept beside each
  object, using the forms that object recorded (which are in the store,
  being content-addressed), and must reproduce the object exactly.

A difference in either fails the bootstrap as a mismatch in stage 3
does.

```
stage 0   lemmy0 + cc              →  lemmyi, runnable
stage 1   lemmyi  runs  lemmyc  on lemmyc's own source   →  lemmyc₁
stage 2   lemmyc₁ compiles lemmyc  →  lemmyc₂
stage 3   lemmyc₂ compiles lemmyc  →  lemmyc₃ ;  lemmyc₂ and lemmyc₃ are identical bytes
```

Then `lemmyc` compiles `lemmyk`, the checker and the daemon, and `lemmyk`
re-checks every proof in the export, including `lemmyc`'s own. A
from-nothing rebuild therefore re-establishes the proofs as well as the
binaries.

`lemmy0` is never retired. It stays as a second opinion: any program can
be run under `lemmy0`-built `lemmyi` and compared with what `lemmyc`
produced, and the from-nothing rebuild runs routinely. Nothing `lemmy0`
emits is a deliverable.

**Scaffolding.** Until the Lemmy versions exist, the daemon, store and
checker are written in Rust, Lean 4 workers elaborate the pure layer and
run tactics, and Lean's kernel checks proofs. Each is replaced by its
Lemmy counterpart; none is part of the end state. Lean may remain as an
optional, untrusted source of proof search and as one of the independent
kernels of §8.7.

## 10. The codebase and the daemon

The source of truth is not a directory of files. It is a content-addressed
store of definitions, owned by a long-running daemon, `lemmyd`. Files exist
only as a view an agent checks out, edits and commits back.

### 10.1 Objects

Every definition is stored in elaborated form: names resolved to hashes,
implicit arguments filled in, local names normalised away. Its hash is its
identity. The surface text, local names and anchors (§10.5) are kept beside it so
that a checkout gives back what was written.

| Object | Identity | Interface: what dependents are checked against |
|---|---|---|
| pure `def`, `inductive`, `structure`, `class`, `instance`, `sketch`, `bundle`, demand handler | the whole definition | the whole definition; they are transparent |
| `axiom` | the proposition | the proposition; reported as *assumed* (§8.2) |
| `extern` | the signature and symbol | the same; it has no body, and its signature is reported as *assumed* (§6.3) |
| `theorem`, statement | the proposition | the proposition; evidence is attached, never part of identity |
| `capability`, `choices` | its members' signatures | the same |
| `fn`, `handler`, `program` | signature and body | the signature and the row |
| `resource`, `place` | the whole declaration, hashed as one group with the definitions in its `sealed to` and `ends by` lists | everything but `repr`, operation bodies and proofs |
| `form` | the whole definition | none: users are expanded at commit and afterwards refer to the expansion, not the form (§5.4) |
| `global` | type and initialiser | the type |
| demand | what it demands | the same (§8.6) |
| evidence | its content (a proof term, or a fuzz record with its corpus, §8.1) | none: nothing depends on evidence. It is attached to a statement and looked up by it |

Every object has an identity hash and an **interface hash**. For most
they coincide; they differ exactly where something is hidden from
dependents.

A function's interface is everything a caller can rely on or must supply:
machine parameters and results, static parameters, ghost parameters and
results (which is where `requires` and `ensures` live, §5), linear
parameters and results, unwind results, the row, `total`, and any sketch
it `refines`. A change to a precondition or a postcondition is therefore
an interface change, and conflicts as one (§10.3). Only a change invisible
to every caller leaves the interface hash alone.

Each `by` position in a `fn` body is closed over its context and becomes a
statement. A body therefore contains code and references to statements; it
never contains proofs. Two consequences:

* Replacing a tactic script, or supplying a proof for an open obligation,
  changes no definition's hash.
* The same statement arising in two places is proved once. (A `⚠️` raises
  no statement, §8.1, so nothing about a checked site is shared.)

Mutually recursive definitions are hashed as a group, and a group is
rebound as a whole. A sealed resource or a place forms a group with the
definitions it is sealed to, since each names the other. A definition
sealed to two resources joins their groups into one. A capability member
named in `ends by` (§4.5) is not in the group: it is a signature, and it
may consume the resource without seeing inside. A handler for that
member sees inside only if the resource's `sealed to` list names it, and
is then in the group like any other sealed definition. A commit that
changes its `repr` therefore supplies the whole group again, re-proved
against the new representation; a commit that changes `repr` and leaves a
sealed definition behind is rejected. Dependents outside the group see
the group's outward interface, which a `repr` change leaves alone, and
are rewritten to the new group together.

Identity is fixed when a definition is committed. If the elaborator later
changes (a form is updated, or during scaffolding the Lean version moves),
the same text may elaborate differently, but nothing already stored is
affected: that is the stale-and-re-expand rule of §5.4, not a separate
problem. Each object records the hashes of the forms, or the Lean version,
that elaborated it, so an elaboration can be reproduced.

A definition's **check key** is its hash computed with every reference to
another object replaced by the interface hash that definition sees. Typing results and
obligation lists are cached under the check key. Since callers never see a
body (§5), changing a callee's body without changing its signature leaves
every dependent's check key alone: dependents get new identities, and
nothing is rechecked.

### 10.2 Names and history

A namespace maps each name to a definition's hash, a demand's hash, or
both (§8.6). Names are metadata: renaming touches no definition, and two
names may point at one hash. Each namespace state records when it was
made and by which daemon.

A namespace state is itself an object, and history is a Merkle DAG of
namespace states. The store is Lemmy's own; daemons exchange objects and
namespace states with `lemmy push` and `lemmy pull`. Git is not involved.

Nothing is ever broken by an update. When a name is rebound:

* if the interface hash its dependents see is unchanged, they are
  rewritten to the new hash automatically, transitively;
* if it changed, dependents keep pointing at the old definition, which
  still exists and still works. The daemon lists them as **stale** until
  someone commits versions that use the new one.

### 10.3 Checkout and commit

```
lemmy checkout <name|namespace>... [-o dir]
lemmy commit [dir]
```

`checkout` renders the requested definitions as text files, with a
manifest recording the hash each name had. Names the files mention but do
not contain resolve against the namespace; where a name alone is
ambiguous the renderer writes `name#hash`.

`commit` parses the files and diffs them, definition by definition,
against the manifest. The result is a set of added, changed and removed
names. Then, as one atomic step:

1. **Elaboration and typing**, against the namespace as it was at
   checkout. Everything that changed is elaborated and checked. An error
   rejects the whole commit with diagnostics.
2. **Proofs.** Each new statement is looked up; if it has evidence already
   it is done. Otherwise its tactic script or `🎲` runs, under a time
   budget. A tactic failure does not reject the commit: the statement is
   recorded as **open** (§8.2). A fuzzing counterexample does reject it:
   the statement is known false.
3. **Conflict check** against the namespace as it is now (below).
4. With no conflict, **rebinding and propagation** (§10.2). With one, the
   commit becomes a **fork**.

The reply lists new hashes, open statements, stale dependents, and any
fork created.

Proofs can also be supplied on their own:
`lemmy prove <statement-hash> <file>` attaches evidence to a statement
without touching any definition.

#### Conflicts

A commit has three sets of names, and conflicts through any of them:

| Set | Names in it | Conflicts when, since checkout |
|---|---|---|
| **written** | those the commit rebinds | the name was rebound by someone else |
| **read** | those the commit's new definitions refer to | the interface the commit's definitions see (§10.1) changed |
| **affected** | dependents of a name whose interface, as they see it, the commit changes | a dependent was rebound by someone else |

Because interfaces are defined for every kind of object, so are these
sets. Changing a pure `def` affects every dependent, since all of it is
interface. Changing a `resource`'s `repr` rebinds its group (§10.1) and
affects nobody outside it. Adding a member to a `capability` affects
every function with it in a row.

The read and affected sets are the two halves of one situation. Given
`@foo` calling `@bar`, one agent changes `@foo` while another changes
`@bar`'s signature. Whichever commits second conflicts: the `@foo` author
through its read set, the `@bar` author through its affected set, because
the callers it saw at checkout are no longer the callers that exist.

What does **not** conflict: a callee whose body changed and whose
interface did not. Callers are checked against signatures only (§5), so
the new caller is correct against the new callee without anyone looking,
and propagation joins them. Changes to unrelated names never conflict.

#### Forks

A conflicting commit is not rejected and not lost. It is stored as a
fork: a namespace state whose parent is the state it was checked out
from, carrying the whole commit and a list of its conflicts. The shared
namespace is untouched. A fork is checked and self-consistent, and can be
built and run.

```
lemmy forks                      open forks and their conflicts
lemmy checkout --fork F          the conflicting definitions, both versions, against the current namespace
lemmy commit --resolves F        land the fork with the conflicts settled
lemmy fork [name]                start one deliberately
lemmy abandon F
```

* **Someone has to do the work.** A fork stays open until a commit
  resolves it. Either party may: the committer is told in the reply, and
  the authors of the other side see it in `lemmy status` and in the reply
  to their next command.
* **Resolution is a commit**, with the same rules. It lands everything in
  the fork, adjusted where the conflicts were. If the namespace has moved
  again in a conflicting way, the fork stays open with an updated list.
* **Nothing lands in part.** The non-conflicting definitions of a forked
  commit wait with the rest; a commit is one change.
* **Deliberate forks** are the same object. A change too large to land in
  one step, such as a signature change with hundreds of dependents, is
  made in a fork and lands when its conflicts, if any, are resolved.

### 10.4 The daemon

`lemmyd` owns the store, serves the command-line client over a local
socket, and keeps elaboration state warm. Besides `checkout` and `commit`
it answers:

```
lemmy status                     bugs, unmet demands, open and assumed statements, stale dependents, open forks
lemmy bugs                       counterexamples found by fuzzing, by site
lemmy docs                       documents, sections, and anchors that are due
lemmy find <type-or-pattern>     search by name or by signature
lemmy deps|dependents <name>
lemmy build <name> [--deny open,assumed] [--target T] [--trust verified|mebro]
lemmy run <name> [args]
lemmy log | lemmy revert <state>
lemmy burndown [namespace] [--since T]
```

**Burndown.** `lemmy burndown` reports, over the history of a namespace,
how many demands (§8.6) stood in each state at each point:

| Demand kind | States counted |
|---|---|
| `def`, `fn`, `handler`, `place`, `resource`, capability | unimplemented, implemented |
| `theorem … needs E` | open, assumed, fuzzed, proved; and whether `E` is met |
| `@f meets …` | met, unmet, with the count of statements short of the standard |

Checked sites are counted alongside. The report joins two histories:

* **Namespace history** (§10.2) says which demands and definitions a
  namespace held at each of its states.
* **The evidence log.** Evidence belongs to statements, not to
  namespaces (§8.1), so its history is the store's: an append-only log
  of each attachment, with the statement, the resulting state, the time,
  and the daemon it was made on. `pull` merges logs; each entry keeps
  its original time and origin and gains the time it arrived here.

A demand's state at time *t* is the best evidence that had *arrived in
this store* by *t*, by this daemon's clock, wherever it was proved. Past
points of the report therefore never change, and another daemon's clock
is never compared with this one's. `revert`
moves the namespace back and removes no evidence, so a reverted
namespace reports what is true now of the demands it then held. The
same data answers "what is left" for any subtree of names, which is the
unit work is handed out in.

To begin with (§9.6), the pure layer is elaborated, and tactics run, in
Lean 4 worker processes the daemon supervises. Workers are
untrusted in the same sense tactics are: what is stored is the kernel term
they return. Because evidence is cached by statement hash, Lean is
consulted only for statements the store has never seen. Lean libraries
(Std, Mathlib, iris-lean) are imported into the store once, as objects.

Compiled code is cached under one **build key**, used everywhere code is
produced (`build`, `lower`, instances):

* the definition or instance being compiled, before erasure;
* the state of each statement a pass was allowed to reason from;
* the passes that ran, which under `trust := verified` depends on which
  of the compiler's own statements are proved (§9.3);
* any handler specialised into it (§6.2);
* the target and every option (§9.3);
* the hash of `lemmyc`.

`build` compiles only what has no entry under its key. Anything that
could change the bytes is in the key, so a cached entry is never wrong,
only unused.

### 10.5 Prose

Documents are objects in the store, beside the code they describe. A
document is Markdown; its sections are addressed by heading. It is
checked out, committed, forked and pushed exactly as code is.

**Anchors** are references between prose and code, and they are syntax:

```
⚓design/parser.md#error-recovery
fn @parse_recover(…) …
```

```
## Error recovery

The parser resynchronises at the next statement boundary (⚓@parse_recover),
and gives up after ⚓max_errors.
```

* In code, `⚓path#section` stands before a declaration, or after an
  instruction, and names a section of a document. In prose, `⚓@name` or
  `⚓name` names a definition or a demand.
* **Anchors are checked.** One that names nothing is a commit error, in
  either direction. Renaming a definition or a heading rewrites the
  anchors that point at it, as a rename rewrites any reference (§10.2).
* **Anchors are not part of a definition's identity.** They are stored
  beside it, like its local names. Adding one changes no hash and
  rechecks nothing.
* **Anchors record what was read.** Each remembers the hash of what it
  pointed at when it was last committed. When the target changes, the
  anchor is *due*: the section says something about code that has since
  changed, or the code cites prose that has. `lemmy docs` lists due
  anchors; committing either side, even unchanged, marks it read. This is
  the same stale rule dependents obey, applied to prose.
* **Both directions are queries.** `lemmy deps` and `lemmy dependents`
  follow anchors, so "what explains this function" and "what code does
  this paragraph govern" have answers.

**Comments are a rendering of anchors.** The store holds code, documents
and anchors, and nothing else. A checked-out file shows short prose
inline, where a comment would be:

```
  %n = load ptr, %h.next        ; safe: the guard keeps the node alive
```

* **Writing one.** A `;` to the end of the line in a checked-out file is
  a note on the instruction or declaration it follows. At commit it
  becomes a section of that definition's *notes document*, created if
  need be, with an anchor from the site. Nothing else is done with the
  text.
* **Reading one.** `lemmy checkout` renders an anchor inline as `; text`
  when its section is a single short paragraph, and as `⚓path#section`
  otherwise. `--anchors` shows every anchor as an anchor.
* **It is still an anchor.** A note falls due when the code it sits on
  changes, is listed by `lemmy docs`, can be pointed at from elsewhere,
  and can grow into a full section, at which point the rendering shows
  the anchor instead. A due note is rendered `;! text`.
* **It is still not code.** Notes change no hash and recheck nothing.

So a quick remark costs one line, as it should, and it cannot rot
unnoticed.

A demand file (§8.6) is where anchors earn the most: each demand cites
the section that motivates it, and the section lists what was demanded
because of it.

### 10.6 Globals and entry

`global @g : T = const` declares static storage; ownership of every
mutable global is handed to `program @main` as a linear parameter, so
there is no ambient mutable state.

## 11. Open questions

**Design questions**

1. **Weak memory proofs.** §7.1 names the published theorems its rules
   rest on. Open: porting DRF-Promise and the lock theorems from Coq to
   the pure layer over `lemmyi`; whether Lemmy's rule for racing relaxed
   accesses is inside what [SLR] proves, and whether that result
   survives the move from the first promising model to the second;
   non-atomic accesses, which [PS2] does not separate from relaxed ones
   and later work does ([LDRF], not yet read); what stronger rules
   `seq_cst` earns beyond `acq_rel`; and what orderings GPU atomics have.
2. **Fork etiquette.** Whether an open fork should block or warn further
   commits to the names it conflicts on, and when an unresolved fork is
   abandoned automatically.
3. **Garbage and access.** When unreferenced objects are collected, and
   whether any names are protected from commit.
4. **Pure values at run time.** Now that `lemmyc` compiles the pure layer
   (§8.4): how its data types are laid out and reclaimed (reference
   counts, regions), and what bounds a form's running time.
5. **The bootstrap fragment.** §9.6 draws the line and gives the export's
   three parts. Open: the concrete format, and whether 64-bit `Nat` is
   enough for `lemmyc` compiling itself.
6. **Fuzzing `lemmyc`.** The store is a corpus of well-typed functions, so
   an equivalence `🎲` can draw programs from it. What remains is building
   inputs that satisfy a sampled function's preconditions, memory
   included.
7. **Model coverage.** How much of each machine the models cover first,
   and which real processors, drivers and devices the validation corpus
   must include before a target is called supported. For WGSL, whether the
   model is of WGSL itself or of what browsers translate it to.
8. **Scalable vectors.** SVE and RVV lane counts are known only at run
   time, which static widths (§5.3) cannot express. Fixed-width instances
   chosen by `cpu.has` cover the need without them; whether that is
   enough.

**Work to be done, not decisions**

9. **Core surface.** How small the fixed core syntax can be made with
   forms carrying the rest, and which of Lean's tactics must be rewritten
   as forms before the Lean workers can go.
10. **Enough categories.** Whether the fixed list in §5.4 covers what the
    standard forms need (match arms and patterns are the likely gap).
11. **Reclamation.** Which scheme (epochs, hazard pointers) the standard
    library provides for §4.7's `Guard`.
12. **More object formats.** Windows (COFF) and macOS (Mach-O).
13. **Refining a demand.** Whether an implementation may meet a demand
    with a weaker precondition or stronger postcondition, or must match
    the interface exactly as §8.6 says.
14. **Certifying runs in `lemmyi`.** `step` replays an oracle-supplied
    run against the capped memory on every step of a thread that has
    promises outstanding (§7.1). Whether that keeps `lemmyi` usable as an
    interpreter, or whether certification is better stated as a relation
    beside `step`.


## 12. Prior work

What the design rests on, and how much of each has actually been read.
Nothing here is a dependency; these are results to port or follow.

| Key | Work | Used for | Read? |
|---|---|---|---|
| [PS2] | Lee, Cho, Podkopaev, Chakraborty, Hur, Lahav, Vafeiadis. *Promising 2.0: Global Optimizations in Relaxed Memory Concurrency.* PLDI 2020. doi:10.1145/3385412.3386010 | `lemmyi`'s memory model; certification; reservations; DRF-Promise; compilation to hardware | the model sections and the theorem statements; not the proofs or the Coq |
| [PS1] | Kang, Hur, Lahav, Vafeiadis, Dreyer. *A Promising Semantics for Relaxed-Memory Concurrency.* POPL 2017. doi:10.1145/3009837.3009850 | the original model | only as recounted in [PS2] |
| [SLR] | Svendsen, Pichon-Pharabod, Doko, Lahav, Vafeiadis. *A Separation Logic for a Promising Semantics.* ESOP 2018. doi:10.1007/978-3-319-89884-1_13 | rules for racing relaxed accesses | abstract only |
| [LDRF] | Cho, Lee, Hur, Lahav. *Modular Data-Race-Freedom Guarantees in the Promising Semantics.* PLDI 2021 | guarantees per location; non-atomic accesses | not read |
| [IMM] | Podkopaev, Lahav, Vafeiadis. *Bridging the Gap between Programming Languages and Hardware Weak Memory Models.* POPL 2019. doi:10.1145/3290382 | mapping orderings to instructions | abstract only |
| [PARM] | Pulte, Pichon-Pharabod, Kang, Lee, Hur. *Promising-ARM/RISC-V: A Simpler and Faster Operational Concurrency Model.* PLDI 2019. doi:10.1145/3314221.3314624 | the `Aarch64` machine model | abstract only |
| [iGPS] | Kaiser, Dang, Dreyer, Lahav, Vafeiadis. *Strong Logic for Weak Memory: Reasoning About Release-Acquire Consistency in Iris.* ECOOP 2017. doi:10.4230/LIPIcs.ECOOP.2017.17 | separation logic over views | abstract only |
| [RBrlx] | Dang, Jourdan, Kaiser, Dreyer. *RustBelt Meets Relaxed Memory.* POPL 2020. doi:10.1145/3371102 | objective and subjective resources; reclamation under weak memory | abstract only |
| [Beans] | Ullrich, de Moura. *Counting Immutable Beans: Reference Counting Optimized for Purely Functional Programming.* IFL 2019 | the shape of the bootstrap fragment | cited from memory; to be checked |
