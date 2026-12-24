# 1. Erased Core IR and `lemmyi`

Erased Core IR (`.core`) is Lemmy's narrow waist. It contains no static
generics, no `form` uses, no capability rows or handlers, no managed container
types, no `ghost` or `lin` binders, and no proofs. Every higher layer lowers
and erases to `.core`. Both `lemmy0` (compiled from `lemmyi/*.demand` by
`lemmy0d` in portable C99: `.core` → C99,
[08-codebase-and-bootstrap.md](08-codebase-and-bootstrap.md) §8.4) and `lemmyc`
([07-targets-and-models.md](07-targets-and-models.md) §7.1, lowering pre-erasure
proof facts alongside `.core` to target code) target this exact operational
model, and `lemmyi` (§1.5) defines its meaning.

---

## 1.1 Syntax

`.core` uses the lexical rules of [SPEC.md](../SPEC.md) §2. Every instruction
and terminator occupies one logical line; declaration braces and block headers
stand on lines of their own.

```text
program    = decl*
decl       = global | function | extern | arch_def
global     = "global" sym_name ":" type ("const" | "mut") [align_attr] "=" global_init
align_attr = "@align(" int_lit ")"
fn_attr    = "@inline(always)" | "@inline(never)"
blk_attr   = "@cold"
abi_tag    = "\"C\""
function   = ["export" [abi_tag] str_lit] fn_attr* "fn" sym_name "(" params ")" "→" "(" [types] ")" "{" block+ "}"
extern     = "extern" [abi_tag] str_lit "fn" sym_name "(" params ")" "→" "(" [types] ")"
arch_def   = "arch_def" path "(" params ")" "→" type "{" arch_expr "}"
params     = [param ("," param)*]
param      = ssa_name ":" type
types      = type ("," type)*
block      = ident ["(" params ")"] [blk_attr] ":" instr* term

const_init  = "zero" | "null" | "true" | "false" | int_lit | float_lit | str_lit
            | "{" const_init ("," const_init)* "}"
            | "[" const_init ("," const_init)* "]"
            | "⟨" const_init ("," const_init)* "⟩"
global_init = const_init | sym_name
            | "{" global_init ("," global_init)* "}"
            | "[" global_init ("," global_init)* "]"
            | "⟨" global_init ("," global_init)* "⟩"
```

- `export str_lit` / `extern str_lit` without `"C"` names an entry point
  (`export "main"`) or built-in host environment primitive (§1.6, `extern "read"`).
  Adding `"C"` (`export "C" "sym"`, `extern "C" "sym"`) binds external symbol
  `"sym"` under the target's C calling convention
  ([07-targets-and-models.md](07-targets-and-models.md) §7.1).
- `@inline(always)`, `@inline(never)`, and `@cold` are non-semantic codegen
  directives ignored by `lemmyi`.
- A `str_lit` initializer in `.core` has type `[N × i8]` for its `N ≥ 1` bytes.
  A `sym_name` initializer has type `ptr` for a `global` and `fnptr S` for a
  `fn` or `extern` of erased signature `S`. Declarations may appear in any order.

---

## 1.2 Types, Layout, and Byte Encoding

A target fixes the address width `W ∈ {32, 64}` (`W = 64` on `X86_64` and
`Aarch64`; `W = 32` on `Wgsl`; `W ∈ {32, 64}` on `SpirV`). Byte order is
little-endian on every target. `iptr` aliases `i64` when `W = 64` and `i32`
when `W = 32`.

```text
scalar     = "i1" | "i8" | "i16" | "i32" | "i64" | "i128" | "iptr"
           | "f32" | "f64"
           | "ptr"
           | "fnptr" ["\"C\""] "(" [types] ")" "→" "(" [types] ")"

vec_elem   = "i1" | "i8" | "i16" | "i32" | "i64" | "i128" | "iptr" | "f32" | "f64" | "ptr"

type       = scalar
           | "⟨" int_lit "×" vec_elem "⟩"
           | "{" field_type ("," field_type)* "}"
           | "packed" "{" type ("," type)* "}"
           | "[" int_lit "×" type "]"
field_type = type [align_attr]
```

There are no empty structs, zero-length arrays, or zero-lane vectors:
`1 ≤ N ≤ 1024` for `⟨N × E⟩` and `1 ≤ N` for `[N × T]`. Every type satisfies
`1 ≤ size(T) < 2^31`, and `@align(A)` specifies a power of two `1 ≤ A ≤ 4096`
with `A ≥ natural_align`.

### Values and Layout

There is no `undef` and no `poison`. Every register and memory value is an
element of `Val(T)`:

| Type `T` | `Val(T)` | `size(T)` (bytes) | `align(T)` (bytes) |
|---|---|---|---|
| `i1` | `{0, 1}` (`BitVec[1]`) | `1` | `1` |
| `i8` `i16` `i32` `i64` `i128` | `BitVec[N]` | `1, 2, 4, 8, 16` | `1, 2, 4, 8, 16` |
| `f32` `f64` | `32`- or `64`-bit IEEE 754 bit pattern | `4, 8` | `4, 8` |
| `ptr` | `BitVec[W]` | `W / 8` | `W / 8` |
| `fnptr S` | `BitVec[W]` | `W / 8` | `W / 8` |
| `⟨N × E⟩` | `N`-tuple of `Val(E)` | `N · size(E)` | `min(max(16, align(E)), next_pow2(N) · align(E))` |
| `{T0 [@align(A0)], …}` | tuple `(v0, …, vm)` | `round_up(end_last, align)` | `max_j max(align(Tj), Aj)` |
| `packed {T0, …}` | tuple `(v0, …, vm)` | `∑_j size(Tj)` | `1` |
| `[N × E]` | `N`-tuple of `Val(E)` | `N · stride(E)` | `align(E)` |

Where `stride(E) = round_up(size(E), align(E))`; non-packed field `0` sits at
`offset(0) = 0` and field `j > 0` at `offset(j) = round_up(offset(j-1) + size(T_{j-1}), max(align(Tj), Aj))`
(`Aj = 1` when omitted), `end_last = offset(m) + size(Tm)`; packed field `j`
sits at `∑_{i<j} size(Ti)`; array element `k` sits at `k · stride(E)`; and
vector lane `k` sits at `k · size(E)`.

**Pointers and function pointers.** `Val(ptr) = BitVec[W]`; `ptrtoint` and
`inttoptr` are bit-identities. Each declared `fn` and `extern` receives a
distinct non-zero `W`-bit symbol address at startup (§1.5); `call.ind S %f`
requires `%f` to equal the startup address of a function whose erased signature
(including `"C"` if present) is `S`, else `Stuck("bad_fnptr")`.

### Encoding, Padding Bytes, and Decoding

For `a : BitVec[N]`, `u(a) ∈ [0, 2^N)`, `s(a) ∈ [-2^(N-1), 2^(N-1))`, and
`wrap_N(z)` satisfies `u(wrap_N(z)) = z mod 2^N`.

`encode_pad(T, v, pad)` produces `size(T)` bytes (`[0x00]`/`[0x01]` for `i1`;
little-endian bytes for `N ≥ 8` scalars/pointers; contiguous lanes for vectors;
field/element encodings at their offsets with non-field padding gaps filled from
`pad`). `encode_zero(T, v)` fills all padding gaps with `0x00` (used for
`global` initializers and `bitcast`). Aggregate `store` uses oracle-chosen `pad`
bytes (§1.5) so backends never emit dead padding-zeroing instructions.
`decode(T, bs)` ignores padding gaps and sets `decode(i1, [b]) = b & 1`.

---

## 1.3 Well-Formedness

A `.core` file fails checking if any rule below is violated:

1. **Uniqueness and entry export:** Unique `@sym` names and unique `export`
   external symbol names (`export_sym`) per program, with exactly one non-`"C"`
   `export "main"` (§1.6); unique block labels and single-assignment `%name`s
   per `fn`.
2. **Entry and dominance:** First block has no parameters; every `%x` use in a
   reachable block is strictly dominated by its definition from entry block `0`,
   and any unreachable block may reference only function parameters and locals
   defined earlier in that same block.
3. **Types, arities, and literals:** Every `.core` instruction and terminator
   names its explicit operand/result types as shown in §1.4 (while typed Lemmy
   and `form` elaborators infer omitted types from `%name` operands before
   erasure). Integer literals satisfy `int_lit ∈ {0, 1}` (or `true`/`false`) for
   `i1` and `-2^(N-1) ≤ int_lit < 2^N` for `N ≥ 8`.
4. **Type bounds:** `1 ≤ size(T) < 2^31` and power-of-two `@align` attributes.
5. **Switch cases:** Distinct integer literals of the scrutinee's scalar type.
6. **Atomics:** Only on `i8`, `i16`, `i32`, `i64`, `iptr`, `ptr` (plus `i128`
   when `W = 64`), with valid orderings (§1.4.4).

---

## 1.4 Instructions and Terminators

Failing any **Requires** condition transitions `lemmyi` to `Stuck(reason)` (§1.5).

### 1.4.1 Integer, Carry/Overflow, Exact, and Bitwise Operations

Applies to `T = iN` (`N ∈ {1, 8, 16, 32, 64, 128}`) and lane-wise to
`T = ⟨K × iN⟩`; `icmp` also compares `T = ptr` / `⟨K × ptr⟩`.

| Syntax | Result (`N`-bit per scalar/lane) | Requires |
|---|---|---|
| `%r = add T %a, %b` `sub` `mul` | `wrap_N(u(a) ±/· u(b))` | |
| `%r = add.nuw T %a, %b` `sub.nuw` `mul.nuw` | as `add`, `sub`, `mul` | exact unsigned result `∈ [0, 2^N)` |
| `%r = add.nsw T %a, %b` `sub.nsw` `mul.nsw` | as `add`, `sub`, `mul` | exact signed result `∈ [-2^(N-1), 2^(N-1))` |
| `%r, %ovf = uadd.ovf T %a, %b` `usub.ovf` `umul.ovf` | `(wrap_N(exact), exact ∉ [0, 2^N))` | |
| `%r, %ovf = sadd.ovf T %a, %b` `ssub.ovf` `smul.ovf` | `(wrap_N(exact), exact ∉ [-2^(N-1), 2^(N-1)))` | |
| `%r = uadd.sat T %a, %b` `usub.sat` `sadd.sat` `ssub.sat` | unsigned/signed clamped result | |
| `%r = udiv T %a, %b` | `⌊u(a) / u(b)⌋` | `u(b) ≠ 0` |
| `%r = udiv.exact T %a, %b` | `u(a) / u(b)` | `u(b) ≠ 0 ∧ u(a) mod u(b) = 0` |
| `%r = urem T %a, %b` | `u(a) mod u(b)` | `u(b) ≠ 0` |
| `%r = sdiv T %a, %b` | `q = trunc_zero(s(a) / s(b))` | `s(b) ≠ 0 ∧ ¬(s(a) = -2^(N-1) ∧ s(b) = -1)` |
| `%r = sdiv.exact T %a, %b` | `s(a) / s(b)` | as `sdiv`, and `s(a) mod s(b) = 0` |
| `%r = srem T %a, %b` | `wrap_N(s(a) - q · s(b))` | as `sdiv` |
| `%r = umin T %a, %b` `umax` `smin` `smax` | min/max under `u` or `s` | |
| `%r = and T %a, %b` `or` `xor` | bitwise boolean op | |
| `%r = not T %a` | bitwise complement | |
| `%r = shl T %a, %n` | `wrap_N(u(a) · 2^u(n))` | `u(n) < N` |
| `%r = lshr T %a, %n` | `⌊u(a) / 2^u(n)⌋` | `u(n) < N` |
| `%r = lshr.exact T %a, %n` | `u(a) / 2^u(n)` | `u(n) < N ∧ u(a) mod 2^u(n) = 0` |
| `%r = ashr T %a, %n` | `wrap_N(⌊s(a) / 2^u(n)⌋)` | `u(n) < N` |
| `%r = ashr.exact T %a, %n` | `wrap_N(s(a) / 2^u(n))` | `u(n) < N ∧ s(a) mod 2^u(n) = 0` |
| `%r = shl.mask T %a, %n` `lshr.mask` `ashr.mask` | as above with `u(n) mod N` | |
| `%r = ctpop T %a` `clz` `ctz` | bit count (`clz`/`ctz` = `N` when `a = 0`), as `iN` | |
| `%r = bswap T %a` | reversed bytes (`N ∈ {16, 32, 64, 128}` static) | |
| `%r = bitreverse T %a` | reversed bits | |
| `%c = icmp P T %a, %b` | `i1` or `⟨K × i1⟩` (`P ∈ {eq, ne, ult, ule, ugt, uge, slt, sle, sgt, sge}`) | |

### 1.4.2 Conversions, Mask Packing, Addressing, Aggregates, and Vectors

| Syntax | Result | Requires |
|---|---|---|
| `%r = trunc Src %a to T` `zext` `sext` | width conversion `iN → iM` (scalar or lane-wise) | |
| `%r = bitcast Src %a to T` | `decode(T, encode_zero(Src, a))`; `Src` and `T` scalar or vector, `size(Src) = size(T)`, and **neither `Src` nor `T` may be or have lane type `i1` or `fnptr`** | |
| `%m = bitpack ⟨K × i1⟩ %v` | packs `⟨K × i1⟩` (`K ∈ {8, 16, 32, 64, 128}`) to `iK` with lane `j` at bit `j` | |
| `%v = bitunpack iK %m to ⟨K × i1⟩` | unpacks `iK` (`K ∈ {8, 16, 32, 64, 128}`) to `⟨K × i1⟩` with bit `j` in lane `j` | |
| `%r = ptrtoint Src %p to T` `inttoptr Src %a to T` | exact bit conversion `ptr ↔ iptr` (scalar or lane-wise) | |
| `%r = select CondT %c, T %a, %b` | `a` if `c = 1` else `b` (`CondT = i1` or `⟨K × i1⟩` matching `T = ⟨K × E⟩`) | |
| `%c = const T const_init` | materialized pure constant `const_init` of type `T` (symbols use `addr @sym`) | |
| `%p = addr @sym` | startup address of `@sym` (`ptr` for `global`, `fnptr S` for `fn`/`extern`) | |
| `%q = ptradd %p, %off` | `wrap_W(u(p) + s(off))` (`%p : ptr`, `%off : iptr`) | |
| `%q = ptradd %p, %i, scale K` | `wrap_W(u(p) + s(i) · K)` (`%i : iptr`, `1 ≤ K < 2^31` literal) | |
| `%q = fieldptr T, %p, k` | `wrap_W(u(p) + offset_T(k))` (`T` struct, `0 ≤ k < num_fields(T)` static) | |
| `%q = elemptr [N × E], %p, %i` | `wrap_W(u(p) + u(i) · stride(E))` (`%i : iptr`) | |
| `%v = extractvalue T %agg, k` | `k`-th field/element of struct or `[N × E]` (`0 ≤ k` static) | |
| `%a = insertvalue T %agg, %v, k` | copy of `%agg` with `k`-th field/element replaced by `%v` | |
| `%v = splat ⟨K × E⟩ %x` | `⟨K × E⟩` with every lane equal to `%x : E` | |
| `%x = extractelement ⟨K × E⟩ %v, %i` | lane `u(i)` of `%v : ⟨K × E⟩` (`%i : i32`) | `u(i) < K` |
| `%v1 = insertelement ⟨K × E⟩ %v, %x, %i` | `%v` with lane `u(i)` replaced by `%x` (`%i : i32`) | `u(i) < K` |
| `%r = shuffle ⟨K × E⟩ %a, %b, ⟨k0, …⟩` | lane `j` is `(a ++ b)[kj]` (`0 ≤ kj < 2K` static) | |
| `%s = reduce.OP ⟨K × iN⟩ %v` | fold over `⟨K × iN⟩`, `OP ∈ {add, and, or, xor, umin, umax, smin, smax}` | |

### 1.4.3 Plain, Vector, Prefetch, and Device Memory

When `, align A` is omitted, `A = align(T)` (or `align(⟨K × E⟩)` for masked
loads/stores, `align(E)` for `gather`/`scatter`).

| Syntax | Effect / Result | Requires |
|---|---|---|
| `%p = alloca T [, align A]` | allocates `size(T)` writable bytes aligned to `max(align(T), A)` owned by current stack frame | |
| `%v = load T, %p [, align A]` | `decode(T, read(p, size(T)))` | `p` aligned to `A`; `[u(p), u(p)+size(T))` readable in one allocation; view race-free (§1.5) |
| `store T %v, %p [, align A]` | `write(p, encode_pad(T, v, oracle_pad))` | `p` aligned to `A`; `[u(p), u(p)+size(T))` writable in one allocation; whole-cell & race-free (§1.5) |
| `prefetch rw lvl, %p` | cache hint (`rw ∈ {read, write}`, `lvl ∈ {L1, L2, L3, stream}`); no-op in `lemmyi` | |
| `%v = load.io T, %p` | MMIO read `(p, T)` (`T` non-`fnptr`, non-`i1` scalar); oracle supplies `Val(T)` | `u(p) ≠ 0`; `p` aligned to `align(T)`; `[u(p), u(p)+size(T))` disjoint from all `allocs` |
| `store.io T %v, %p` | MMIO write `(p, T, v)` (`T` non-`fnptr`, non-`i1` scalar) | `u(p) ≠ 0`; `p` aligned to `align(T)`; `[u(p), u(p)+size(T))` disjoint from all `allocs` |
| `%v = load.mask ⟨K × E⟩, %p, %m, %pass [, align A]` | lane `j`: if `m[j]=1` then `load E` at `p + j·size(E)`, else `pass[j]` | `p` aligned to `A` if any `m[j]=1`; active lanes readable & race-free |
| `store.mask ⟨K × E⟩ %v, %p, %m [, align A]` | writes `encode_zero(E, v[j])` at `p + j·size(E)` for each `m[j]=1` | `p` aligned to `A` if any `m[j]=1`; active lanes writable, whole-cell & race-free |
| `%v = gather ⟨K × E⟩, %ptrs, %m, %pass [, align A]` | lane `j`: if `m[j]=1` then `load E, ptrs[j], align A`, else `pass[j]` | active lanes aligned to `A`, readable & race-free |
| `scatter ⟨K × E⟩ %v, %ptrs, %m [, align A]` | writes `v[j]` to `ptrs[j]` for each `m[j]=1` | active lanes aligned to `A`, writable, whole-cell & race-free; active ranges disjoint |
| `memcpy %dst, %src, %n` | copies `u(n)` bytes (`%n : iptr`); no-op when `u(n) = 0` | when `u(n) > 0`: `src` readable, `dst` writable, ranges disjoint, whole-cell & race-free (§1.5) |
| `memset %dst, %b, %n` | writes `u(n)` copies of `%b : i8` (`%n : iptr`); no-op when `u(n) = 0` | when `u(n) > 0`: `[u(dst), u(dst)+u(n))` writable, whole-cell & race-free (§1.5) |

### 1.4.4 Atomic Memory Operations

`T ∈ {i8, i16, i32, i64, iptr, ptr}` (and `i128` when `W = 64`), requiring
`u(p) mod size(T) = 0` and `[u(p), u(p)+size(T))` inside one allocation
(writable for stores/RMW/cmpxchg) without concurrent plain race (§1.5):

- `atomic.load`: `ord ∈ {relaxed, acquire, seq_cst}`
- `atomic.store`: `ord ∈ {relaxed, release, seq_cst}`
- `atomic.rmw`: `ord ∈ {relaxed, acquire, release, acq_rel, seq_cst}`,
  `op ∈ {xchg, add, sub, and, nand, or, xor, umin, umax, smin, smax}`
- `atomic.cmpxchg`: `ord_s ∈ {relaxed, acquire, release, acq_rel, seq_cst}`,
  `ord_f ∈ {relaxed, acquire, seq_cst}` with `strength(ord_f) ≤ strength(release_stripped(ord_s))`
  (`release_stripped` maps `release → relaxed` and `acq_rel → acquire`, with
  `relaxed < acquire < seq_cst`, rejecting `(release, acquire)`)
- `atomic.fence`: `ord ∈ {acquire, release, acq_rel, seq_cst}`

```text
%v        = atomic.load ord T, %p
            atomic.store ord T %v, %p
%old      = atomic.rmw ord op T, %p, %v
%old, %ok = atomic.cmpxchg ord_s ord_f T, %p, %exp, %new
            atomic.fence ord
```

### 1.4.5 TCB Hardware and Thread Primitives

Valid in `.core`, and rejected by the typed Lemmy checker
([03-generics-and-effects.md](03-generics-and-effects.md) §3.4) outside
`tcb handler` declarations:

1. **Strict IEEE hardware floating-point (`fhw.*`)** on `T ∈ {f32, f64, ⟨K × f32⟩, ⟨K × f64⟩}`
   (round-to-nearest-ties-to-even, never reassociated or contracted by `lemmyc`;
   `fhw.rem` is truncated-quotient remainder `a - trunc_zero(a / b) · b`, i.e. C
   `fmod`, and `fhw.min` / `fhw.max` follow IEEE 754 `minNum` / `maxNum`,
   returning the non-NaN operand when one operand is NaN and ordering `-0.0 < +0.0`):
   - `%r = fhw.(add|sub|mul|div|rem|min|max) T %a, %b`, `%r = fhw.(neg|abs|sqrt) T %a`,
     `%r = fhw.fma T %a, %b, %c`
   - `%c = fhw.cmp P T %a, %b` (`P ∈ {oeq, one, olt, ole, ogt, oge, ord, uno, ueq, une, ult, ule, ugt, uge}`)
   - `%r = fhw.(fptrunc|fpext|uitofp|sitofp|fptoui.sat|fptosi.sat) Src %a to Dst`
   - `%r = fhw.(fptoui|fptosi) Src %a to Dst` (*Requires:* `a` finite and `trunc_zero(a)` in `Dst`'s range)
   - `%s = fhw.reduce.add.seq ⟨K × F⟩ %init, %v` and `%s = fhw.reduce.add.tree ⟨K × F⟩ %v` (`K` power of two)
2. **Fast-math floating-point (`fhw.fast.*`)** on `T ∈ {f32, f64, ⟨K × f32⟩, ⟨K × f64⟩}`
   (usable solely inside `tcb handler @Float.FastMath`):
   - `%r = fhw.fast.(add|sub|mul|div|rem|min|max) T %a, %b`
   - `%r = fhw.fast.(sqrt|rcp|rsqrt|sin|cos|exp2|log2) T %a`
   - `%s = fhw.fast.reduce.add ⟨K × F⟩ %v`
   In `lemmyi` (§1.5), `fhw.fast.*` has **no** undefined behaviour (`Requires: none`,
   never `undef`/`poison`, never `Stuck`) and selects an oracle-chosen `Val(F)`
   bit pattern per operation (`Val(⟨K × F⟩)` on vectors, `Val(F)` on
   `reduce.add`). Because any `Val(F)` bit pattern is permitted by the oracle,
   multi-instruction FMA contraction (`fhw.fast.add(fhw.fast.mul(a, b), c) → fma`),
   associative/commutative reduction reassociation, subnormal flushing, and
   hardware/GPU SFU approximations all strictly satisfy `lemmyc ⊆ lemmyi`
   ([07-targets-and-models.md](07-targets-and-models.md) §7.4) while keeping
   integer bounds, provenance, race-freedom, and `no_trap` fully proved.
3. **Target ISA intrinsics:** `%r = arch.<target>.<feature>.<op> (T1, …) → R (args)`,
   evaluated by `<op>`'s declared pure bit-vector `ArchOpDef` in `CoreProgram`
   when `target = <target> ∧ <feature> ∈ features` (`Stuck("missing_feature")`
   otherwise; [07-targets-and-models.md](07-targets-and-models.md) §7.1).
4. **Threads:**
   - `%tid = thread.spawn %fn, %arg` (`%fn : fnptr (ptr) → (ptr)`, `%arg : ptr`; *Requires:* `%fn` valid non-`"C"` function of signature `(ptr) → (ptr)`)
   - `%res = thread.join %tid` (`%tid : i64`; *Requires:* `tid ∈ dom(threads)`, `tid ≠ 0`, `tid ≠ current_tid`, and `threads[tid].join_claimed = false`)

### 1.4.6 Calls and Terminators

```text
%r1, … = call @f(args)
%r1, … = call.ind ["\"C\""] (T1, …) → (R1, …) %f(args)

jmp L(args)
br %c, L_true(args), L_false(args)
switch T %v, default L_def(args), [k1: L1(args), …]
ret(vals)
become @f(args)
trap
unreachable
```

---

## 1.5 `lemmyi`: Operational State, Weak Memory, and the Oracle

`lemmyi` (`lemmyi/{ast,layout,ops,mem,step,lemmyi}.demand`) is the normative,
executable specification of Erased Core IR:

- **Static well-formedness, layout, and encoding (`lemmyi/layout.demand`):**
  `type_size`, `type_align`, `type_stride`, `encode_pad`, `encode_zero`,
  `decode_val`, reachability-restricted SSA dominance (`check_fn_dominance_and_ssa`),
  pointer-leaf symbol relocation validation (`valid_sym_ref_at_offset`), target
  C-ABI checks (`check_c_abi_sig`), and `check_program`.
- **Pure value, IEEE-754, fast-math, and ISA evaluation (`lemmyi/ops.demand`):**
  wrapping/checked/saturating/exact integer arithmetic, bitpack/bitunpack,
  aggregates, vectors, rational-exact IEEE-754 `fhw.*`, total `Val(F)` oracle
  `fhw.fast.*` (`eval_fhw_fast_result`), and first-order `eval_arch_op`.
- **Lexical `CoreMem` capability and `@CoreMem.Rc11` (`lemmyi/mem.demand`):**
  `init_core` and `step_core` (`lemmyi/step.demand`) execute over `/ { CoreMem }`,
  separating SSA/control semantics from memory. Installing total handler
  `@CoreMem.Rc11(mut st : Rc11Mem)` yields the closed RC11 operational functions
  `init_config`, `step`, and `run_fuel` (`lemmyi/lemmyi.demand`), tracking live
  disjoint allocations (`Global`, `Stack`, `Mapped`, `Code`), per-byte `PlainByte`
  read/write stamps, aligned `AtomicCellData` message histories (`t_0 < … < t_k`
  with RMW exclusivity, pre-conversion `init_readers`, `atomic_readers`, and
  cumulative `atomic_cell_hist_view` for whole-cell de-atomizing plain reads,
  writes, and `unmap`), thread views (`view`, `acq_view`, `rel_fence_view`), and
  global `sc_view`. The reference state also remembers the largest timestamp
  issued at each atomic base address (`atomic_max`, initially empty). Removing
  a cell by plain overwrite or deallocation retires its history but not that
  number. Converting plain bytes creates the first message at one plus the
  previous maximum (one on first use), so even a propagated or SC timestamp
  from a prior lifetime cannot outrun the new history. This assigns no new
  happens-before edge and adds no metadata to machine pointers or storage.
- **Explicit `OracleChoice` inputs (`lemmyi/step.demand`):**
  1. Scheduler choice among `Runnable` threads (`Exited` when all `Finished`,
     else `Deadlocked` when none `Runnable`);
  2. Allocation base hints (`[1, 2^W - size]` aligned/disjoint, or `0` on `"map"` failure);
  3. Fresh `alloca` and aggregate `store` padding bytes `pad`;
  4. Visible atomic message selection (`read_back`) and non-RMW-splitting store
     timestamp placement (`store_back`);
  5. Optional subnormal flush, quiet-NaN payload, and `fhw.fast.*` `Val(F)` result;
  6. Environment answers for `load.io`, `"read"` (validating the full buffer
     `[u(p), u(p)+u(n))` but writing only the returned prefix, §1.6),
     `"write"`, `"open"`, `"close"`, `"clock_ns"`, and `ForeignCall` (result
     values and the callee's memory writes, §1.6).

On every schedule whose sequential interleaving has no data races, the
sequentially consistent oracle (`read_back = 0`, `store_back = 0`, `0x00`
padding, no subnormal flush, exact IEEE results for `fhw.fast.*`) produces the
exact sequentially consistent behaviour; schedules with an SC data race enter
`Stuck("data_race")`.

---

## 1.6 Core Environment and Startup

A standalone `.core` program exports `"main"` (without `"C"`) with signature
`(argc : iptr, argv : ptr) → (i32)` or `() → (i32)` (or `() → ()`, treated as
exit code `0`). When `"main"` takes `(argc, argv)`, startup allocates read-only
`argv[0..argc]` (`argv[argc] = null`) and each NUL-terminated argument string.
Returning `(code)` from `"main"`'s bottom frame unmaps `"main"`'s `alloca`s,
records `main_exit_code = some(u(code) mod 256)`, and marks `"main"`'s thread
`Finished`; once all entries in `threads` are `Finished`, `status` transitions
to `Exited(main_exit_code)`.

Built-in host `extern` primitives (`"read"`, `"write"`, `"open"`, `"close"`,
`"map"`, `"unmap"`, `"clock_ns"`, `"exit"`) form part of `lemmyi`'s operational
contract:

| `extern` name | Signature | Behaviour and *Requires* |
|---|---|---|
| `"read"` | `(fd : i32, p : ptr, n : i64) → (i64)` | *Requires* `s(n) ≥ 0` and (when `n > 0`) `[u(p), u(p)+u(n))` writable, whole-cell & race-free even on error; writes `0 ≤ k ≤ s(n)` bytes to `[u(p), u(p)+k)` and returns `k`, or `< 0` |
| `"write"` | `(fd : i32, p : ptr, n : i64) → (i64)` | *Requires* `s(n) ≥ 0` and (when `n > 0`) `[u(p), u(p)+u(n))` readable & race-free; emits `0 ≤ k ≤ s(n)` bytes and returns `k`, or `< 0` |
| `"open"` | `(path : ptr, n : i64, flags : i32, mode : i32) → (i32)` | *Requires* `s(n) ≥ 0`, `flags ∈ {0, 1, 2}`, `mode = 0`, and (when `n > 0`) `[u(path), u(path)+u(n))` readable & race-free; opens the file named by the `n` path bytes as ISO C `fopen` mode `"rb"` (`flags = 0`, read), `"wb"` (`1`, create or truncate for writing), or `"ab"` (`2`, append) does; returns `fd ≥ 0` or `< 0` |
| `"close"` | `(fd : i32) → (i32)` | emits close event on `fd`; returns `0` or `< 0` |
| `"map"` | `(n : i64) → (ptr)` | *Requires* `s(n) > 0`; allocates `round_up(u(n), 4096)` zero-filled writable `Mapped` bytes aligned to `4096`, or returns `null` |
| `"unmap"` | `(p : ptr, n : i64) → (i32)` | *Requires* `p` and `round_up(u(n), 4096)` match a live `Mapped` allocation and `thread.view` covers all accesses to it; unmaps and returns `0` |
| `"clock_ns"` | `() → (i64)` | returns environment monotonic timestamp |
| `"exit"` | `(code : i32) → ()` | terminates all threads immediately with `Exited(u(code) mod 256)` |

For `"read"`, `"write"`, `"open"` and `"close"`, a negative `OracleChoice.sys_ret`
outside the signed result range denotes `-1`, both in the event and in the
returned bits. Representable errors are unchanged. This totalizes the raw
oracle, not the external interface: environment replies must fit the signature.

On a short `"read"`, retire each atomic cell touched by the prefix as a whole.
Only returned bytes get the new write stamp. Materialize an unwritten suffix
of the last touched cell as plain bytes (`RetiredByte`) from its last message,
retaining `atomic_cell_atomic_view` as their read prerequisite and
`init_readers` as their reader stamps. Other cells are unchanged; zero and
negative returns change no bytes or histories. This is bookkeeping in the
model, not extra machine stores. Reachable cells have a last message of
their exact width. On a synthetic state lacking that message or a matching
head at the cut, `commit_plain_prefix` only writes the prefix, leaving the
other entries unchanged rather than inventing suffix bytes.

An `extern "C"` call takes its result values and the callee's memory writes, a
list of `(addr, bytes)`, from the oracle. In list order each write is checked
as `"read"`'s buffer is (`[addr, addr+k)` for its `k > 0` bytes writable,
whole-cell & race-free; failing is `Stuck` with the same reason) and applied
before the next is checked; the `ForeignCall` event records the symbol,
arguments, results, and writes.

A **behaviour** under an oracle is a finite event trace ending in
`Exited(code)`, `Trapped`, `Deadlocked`, `Diverged`, or `Stuck(reason)`, or an
infinite event trace. Physical stack exhaustion on hardware yields `Trapped`.
