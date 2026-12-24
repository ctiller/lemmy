# 7. Targets, GPU Subset, `lower`, and Machine Models

`lemmyc` compiles pre-erasure typed programs directly to native object code and
GPU shader modules. C99 is never a `lemmyc` target; only `lemmy0d` and the
`lemmy0` it compiles from `lemmyi/*.demand`
([08-codebase-and-bootstrap.md](08-codebase-and-bootstrap.md) §8.4) are written
in and emit C99.

---

## 7.1 Target Matrix, C ABI Boundary, and Proof-Directed Codegen

| Target | `W` | Output format | Entry and calling convention |
|---|---|---|---|
| `X86_64` | `64` | ELF64 relocatable object | Internal Lemmy multi-register ABI for `fn`; System V AMD64 ABI for `extern "C" "sym"` / `export "C" "sym"` |
| `Aarch64` | `64` | ELF64 relocatable object | Internal Lemmy multi-register ABI for `fn`; AAPCS64 for `extern "C" "sym"` / `export "C" "sym"` |
| `SpirV` | `32` (`64` opt) | SPIR-V 1.3+ binary module | `export "main"` shader entry; stage derived from entry signature (§7.3) |
| `Wgsl` | `32` | UTF-8 WGSL source module | `export "main"` shader entry; stage derived from entry signature (§7.3) |

- **C ABI type subset (`extern "C"` / `export "C"`):** Signatures carrying `"C"`
  accept at most one return value and restrict parameter and return types to
  C-ABI representations: `i1` (`_Bool`), `i8`, `i16`, `i32`, `i64`, `i128`,
  `iptr`, `f32`, `f64`, `ptr`, `fnptr "C" …`, structs and `[N × E]` arrays of
  C-ABI types, and target-native SIMD register vectors (`16`-, `32`-, or
  `64`-byte vectors on `X86_64` under enabled SSE/AVX/AVX-512 `features`; `8`-
  or `16`-byte vectors on `Aarch64`). Non-native vector widths and multi-value
  returns are rejected on `"C"` signatures.
- **Portable vectors and ISA extensions:** Internal `fn` code accepts `⟨K × E⟩`
  for any `1 ≤ K ≤ 1024`, splitting or scalarizing widths beyond native SIMD
  registers. Target ISA extensions (`X86_64.Avx2`, `Aarch64.DotProd`, …) declare
  pure lane-wise bit-vector definitions (`ArchOpDef`) and lower via
  `tcb handler`s to Core IR `arch.<target>.<feature>.<op> (T1, …) → R (args)`,
  which `lemmyi` evaluates by that pure definition when `<target>` and
  `<feature>` are active (`Stuck("missing_feature")` otherwise).
- **Physical stack exhaustion** on CPU targets triggers `Trapped` via guard
  pages / stack probes.

### Proof-Directed Backend Optimization

**No runtime cost solely for proof.** If the algorithm already meets its
contract, proving it must not require changing the executable algorithm to
add work or strengthen memory ordering. Proofs, witnesses and bookkeeping
erase: no extra ABI fields, pointer tags, loads, stores, copies, allocations,
checks or fences. This does not waive synchronization required for correctness
or erase requested runtime checks (§5.4). Proofs may enable better code;
identical optimized instructions or cycle counts are not required.

Prior to erasing `ghost` and `lin` binders, `lemmyc` lowers permitted facts
(governed by `facts`, §7.2) into explicit backend metadata preserved through
instruction selection, addressing-mode fusion, register allocation, and post-RA
load/store scheduling:

1. **Provenance disjointness (`noalias`):** Separating conjunction
   `%p1 ↦{q1} … ∗ %p2 ↦{q2} …` (`q1 = 1` or `q2 = 1`) proves non-overlapping
   intervals, allowing post-RA load hoisting across stores, `ldp`/`stp` pairing,
   and loop vectorization.
2. **Fractional immutability (`readonly`):** Fractional `%p ↦{q} T v` (`q < 1`)
   held across a call proves the range immutable across that call.
3. **Range, alignment, and exactness facts:** Proved integer bounds, pointer
   alignments, `.nuw`/`.nsw`, `.ovf`, `.exact` divisions/shifts, `bitpack`/`bitunpack`,
   non-zeroed `encode_pad` aggregate stores, and opt-in `fhw.fast.*` envelopes
   ([01-core.md](01-core.md) §1.4.5(2)) eliminate redundant extensions, bias
   fixups, and aliasing stalls.

### Required erasure tests

Compile these typed functions with `lemmyc --emit-core --opt=O0` and
inspect the actual output before proof-directed optimization. The first
isolates initialization of the lock state ([§2.5](02-provenance-and-places.md));
the second splits and rejoins a two-element slice (where `Slice.split(1)`
opens a shared ghost `id : AllocId` across `%left` and `%right`, `Slice.join`
rejoins them under `Within id`, and `frame` drops `Within id` and rewrites the
concatenation back into `%out`); the third exchanges a
plain value without a prefill. The atomic `shift`s pack each operation's
post-view and history.

```lemmy
fn @init_lock(%p : ptr)
  lin (%cell : AtomicSlot %p i32)
  → ret() lin (%out : (∃ (v : View, h : List[AtomicEntry[BitVec[32]]]), (%p ↦ₐ{v} i32 h) ∗ AcqReceipt v)) / {}
{
entry:
  atomic.store relaxed i32 0, %p using %cell as (%at, %acq)
  shift %at, %acq ⇒ %out by frame
  ret() lin (%out)
}

fn @split_rejoin(%p : ptr, %n : iptr)
  ghost (xs : List[BitVec[32]], %len : xs.length == u(%n), %two : u(%n) == 2)
  lin (%s : %p ↦ [i32] xs)
  → ret() lin (%out : %p ↦ [i32] xs) / {}
{
entry:
  shift %s ⇒ %left, %right by Slice.split(1)
  shift %left, %right ⇒ %joined by Slice.join
  shift %joined ⇒ %out by frame
  ret() lin (%out)
}

fn @first_exchange(%p : ptr)
  lin (%cell : AtomicValue %p i32 19)
  → ret(%old : i32) lin (%out : (∃ (v : View, h : List[AtomicEntry[BitVec[32]]]), (%p ↦ₐ{v} i32 h) ∗ AcqReceipt v)) / {}
{
entry:
  %old = atomic.rmw relaxed xchg i32, %p, 7 using %cell as (%at, %acq)
  shift %at, %acq ⇒ %out by frame
  ret(%old) lin (%out)
}
```

Require the following machine signatures and single-block bodies, up to
local renaming and formatting. A prefill, fence, stronger store ordering,
extra parameter, instruction or block fails the test. This observation tests
erasure, not the validity of a proof or the behavior of a substitute graph.

```text
fn @init_lock(%p : ptr) → () {
entry:
  atomic.store relaxed i32 0, %p
  ret()
}
fn @split_rejoin(%p : ptr, %n : iptr) → () {
entry:
  ret()
}
fn @first_exchange(%p : ptr) → (i32) {
entry:
  %old = atomic.rmw relaxed xchg i32, %p, 7
  ret(%old)
}
```

---

## 7.2 In-Language `lower`, Options, and Build Cache Key

`ByteSlice` is `{ data : ptr, len : iptr }`. In-language compilation initializes
a `const` global of type `ByteSlice`:

```text
global @saxpy_spv : ByteSlice const =
  lower @saxpy
    handle Gpu.Workgroup                by @workgroup(64, 1, 1),
           Gpu.ReadStorage[f32, .x]     by @read_storage(0, 0),
           Gpu.Storage[f32, .y]         by @storage(0, 1)
    to SpirV { int64 := false, float64 := false, opt := .O2 }
```

Lowered bytes and length are **opaque** in the proof logic. Every capability in
the lowered function's row must be discharged by target defaults or a
0-runtime-argument `handle … by` handler, and cyclic `lower` dependencies error.

### Options and Canonical Build Cache Key

| Option | Values | Changes which programs are accepted? | Meaning |
|---|---|---|---|
| `opt` | `.O0`, `.O1`, `.O2` | **No** | Optimization effort |
| `facts` | `.Proved`, `.Any` | **No** | `.Proved`: passes use only **grounded** statements ([05-proofs-and-evidence.md](05-proofs-and-evidence.md) §5.4) and dominated branch/check conditions. `.Any`: passes may also assume `🎲` and `sorry` obligations globally (§7.4). |
| `trust` | `.verified`, `.mebro` | **Yes** (refuses build if required pass unproved) | `.verified` (default, and enforced by `meets safe`): runs only passes whose equivalence theorems are **grounded**. `.mebro`: also permits `🎲` passes. |
| `features` | set of ISA features | **Yes** (discharges feature capabilities) | Target ISA capabilities assumed present |
| `int64`, `float64` | `Bool` (`SpirV` only) | **Yes** (widens GPU scalar subset) | Enables 64-bit integer or float types in `SpirV` |

```text
BuildKey = hash(pre_erasure_item_hash, static_arg_canonical_values,
                specialized_handler_hashes, fact_states_used, target,
                target_options, opt, facts, executed_pass_hashes, lemmyc_hash)
```

---

## 7.3 The GPU Subset and Shader Bindings (`SpirV` and `Wgsl`)

Every function reachable from a `SpirV` or `Wgsl` `lower` (after concrete
specialization and constant-branch folding) must satisfy:

1. **No trap and no runtime checks:** `trap`, `⚠️`, and `⚠️🎲` are rejected.
2. **Transitively grounded:** Every reachable body obligation is **grounded**;
   entry preconditions are discharged on the CPU host at `Gpu.dispatch`, so
   shaders emit zero bounds-clamping code.
3. **Acyclic, reducible, host-free:** Acyclic call graph, reducible loops, no
   `fnptr`/`call.ind`/`extern`, and no `Sys`/`Foreign`/`Alloc`/`Oom`/`Thread`.
4. **Structured pointers:** `ptrtoint`, `inttoptr`, raw byte `ptradd`, storing
   `ptr` in memory/aggregates, and merging pointers from distinct base resources
   at block parameters are rejected; only `fieldptr` and `elemptr` from one
   `alloca` or descriptor binding are allowed.
5. **Scalars and vectors:** `i1`, `i32`, `f32`, `⟨2..4 × E⟩` native (wider
   vectors split; `i8`/`i16` emulated in 32-bit words; 8-byte-aligned `i64`/`f64`
   require `SpirV` `int64`/`float64`; `i128` rejected).
6. **NaN payload opacity:** `bitcast %x to Dst` where `%x` contains `f32`/`f64`
   and `Dst` differs at any float leaf requires a grounded proof that no float
   leaf is NaN, and GPU memory locations cannot be retyped via `shift` or custom
   `Readable`/`Writable` instances.

| Bound when | What | Mechanism |
|---|---|---|
| At `lower` | Static constants, workgroup size `(wx, wy, wz)`, descriptor `(set, binding)` / `@push_const` | Concrete specialization arguments and 0-arg `lower` handlers |
| Per `dispatch` (CPU host) | Grid counts `(gx, gy, gz)`, uniform value `u : ⟦T⟧`, storage buffers, and split proof over `[0, gx·wx) × [0, gy·wy) × [0, gz·wz)` | Host `Gpu.dispatch` arguments minting per-dispatch ghost/resource tokens |
| Per invocation | Invocation IDs (`⟨3 × i32⟩`), vertex inputs, inter-stage `@location` values, fragment outputs | Entry machine parameters and results |

Uniforms and push constants share `Gpu.Uniform[T, tag]` (`@uniform(set, binding)`
for `size(T) ≤ 65536`; `@push_const` on `SpirV`, ≤ 1 per module, `size(T) ≤ 128`):

```text
capability Gpu.Uniform static (T : MType) (tag : Symbol) {
  fn get()
    ghost (u : ⟦T⟧)
    lin borrow (%tok : Gpu.UniformVal[T, tag] u)
    → ret(%p : ptr) lin (%r : Gpu.Frozen %p T u) / {}
}
```

`Gpu.UniformVal[T, tag] u` and `Gpu.Frozen %p T u` implement both `Persistent`
and `Affine`, with `Gpu.UniformVal` minted solely by host `Gpu.dispatch`. When a
uniform type `T`'s canonical layout ([01-core.md](01-core.md) §1.2) does not
match target extended uniform alignment or has `size(T) < 16`, host `Gpu.dispatch`
pads the upload buffer to `16 · K = round_up(size(T), 16)` bytes and `lemmyc`
emits `[K × ⟨4 × i32⟩]` (`K = ⌈size(T) / 16⌉`), unpacking `T`'s offsets by
static 32-bit word/shift extraction.

---

## 7.4 Compiler Equivalence (`lemmyc`) and Machine Models

Each target `M ∈ {X86_64, Aarch64, SpirV, Wgsl}` has a pure-stratum machine
model `M.step : M.State → M.Tape → Event × M.State` (`Stuck` on any unmodelled
instruction or invalid module layout):

1. **Empirical hardware/driver validation (real device ⊆ `M`):** Checked-in
   `Recording` objects `(target, device_id, prog, input, observed)` from physical
   CPUs, C ABI harnesses, and GPU drivers/validators each raise
   `∃ tape, M.run prog input tape == observed` against `M`'s current hash
   (`proved` via tape search + `lemmyk` reduction; missing tape refutes `M`).
2. **Compiler refinement (`lemmyc` ⊆ `lemmyi`):** Every pass and backend of
   `lemmyc` carries an equivalence demand (`proved` for `--trust=verified` and
   `meets safe`, `≥ 🎲` for `--trust=mebro`) establishing that every behaviour of
   emitted code on `M` under every tape is either stack-exhaustion `Trapped` or
   a `lemmyi`-permitted behaviour of the source program (up to NaN payload on
   GPU targets) — unconditionally when all reached obligations hold, up to the
   first reached site of a false obligation under `facts := .Proved`, and owing
   nothing on runs that falsify a reached weak obligation under `facts := .Any`.
