# `atomic.fence` lacks static typing, receipt, and freeze/thaw rules in Chapter 2

## Contract paths

- `docs/spec/01-core.md` (§1.4.4)
- `docs/spec/02-provenance-and-places.md` (§2.4)
- `lemmyi/mem.demand` (`atomic_fence_mem`, `ThreadViews`)
- `lemmyi/grammar.demand` (`typed_ssa_instr`)

## What is wrong

`atomic.fence ord` (`ord ∈ {acquire, release, acq_rel, seq_cst}`) is part of Core IR (`01-core.md` §1.4.4), parsed in typed SSA (`lemmyi/grammar.demand` `typed_ssa_instr`), and operationally modeled in `lemmyi/mem.demand` (`atomic_fence_mem`, using `ThreadViews.acq_view` and `ThreadViews.rel_fence_view`).

However, `02-provenance-and-places.md` §2.4 omits `atomic.fence`, `acq_view`, and `rel_fence_view` entirely:
- Its `atomic.load` rule grants `AcqReceipt V_read` only when `ord ∈ {acquire, seq_cst}`, giving no resource for `relaxed` loads to promote via a later `atomic.fence acquire`.
- Its `atomic.store` rule freezes `@V_new S` only when `ord ∈ {release, seq_cst}`, giving no rule to freeze subjective resources at `atomic.fence release` and release them through a later `relaxed` `atomic.store`.
- There is no typing/mask rule for `atomic.fence` inside or outside `open … close`.

Two implementers cannot determine how fence-based synchronization is checked or proved.

## Fix

Specify static resources and typing rules for `atomic.fence` (`acq_view` tokens from `relaxed` `atomic.load`, `rel_fence_view` / `@V` freeze on `release`/`acq_rel`/`seq_cst` fences, and consumption by `relaxed` `atomic.store`) in `02-provenance-and-places.md` §2.4, or remove `atomic.fence` from the typed SSA layer if unsupported.
