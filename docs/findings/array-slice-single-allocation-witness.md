# Array and slice split rules lack a single-allocation witness

## Contract paths

- `docs/spec/02-provenance-and-places.md` (§2.2)
- `lemmyi/mem.demand` (`find_data_alloc`, `addr_range_free`)

## What is wrong

`docs/spec/02-provenance-and-places.md` §2.2 states uninitialized array bi-entailments
`p ↦ [N × E] ? ⊣⊢ ∗_{k=0}^{N-1} (wrap_W(u(p) + k·stride(E)) ↦ E ? ∗ Pad_k)` and
`p ↦ [N × i8] ? ⊣⊢ p ↦ [m × i8] ? ∗ wrap_W(u(p) + m) ↦ [(N - m) × i8] ?`
(and the adjacent slice rule `p ↦{q} [T] xs`) with only the prose qualifier "in one
live `Plain` allocation" / "in one allocation". Unlike non-packed structs right above
them—which carry single-allocation provenance in `StructPad q S p`—§2.2's `Res`
algebra has no resource witnessing single-allocation provenance for arrays or slices,
and allocation membership depends on dynamic `allocs` (not a pure `⌜P⌝`).

Two implementers read `⊣` (recombination) incompatibly:

1. Applying `⊣` from the pure side conditions alone merges adjacent allocations,
   which is unsound against `lemmyi/mem.demand`.
2. Requiring a heap-level single-allocation witness leaves no way to recombine split
   parts into `p ↦ [N × E] ?`, `p ↦ [N × i8] ?`, or `FrameSlot` (e.g., after
   initializing a `packed` struct via `Writable.to_bytes`).

## Evidence

Stepping `lemmyi` (`init_config` + `step`) on two `alloca [4 × i8]`s (and two
`alloca i32`s) with `alloc_addr_hint` `4096` and `4100` yields adjacent addresses
`u(%q) = u(%p) + 4`, `u(%p) + 8 ≤ 2^64`; `store [8 × i8]` (or `store [2 × i32]`)
at `4096` enters `Status.Stuck("oob_write")` in `find_data_alloc`.

## Candidate options

- Add an explicit single-allocation resource (analogous to `StructPad q S p`) on the
  RHS of the `[N × E] ?`, `[N × i8] ?`, and `[T] xs` rules.
- Express array/slice splitting via magic-wand borrowing rules or an explicit
  allocation-identity parameter on points-to resources.
