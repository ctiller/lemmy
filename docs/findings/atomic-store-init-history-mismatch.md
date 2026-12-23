# Initializing `atomic.store` history in §2.4 contradicts `lemmyi/mem.demand`

## Contract paths

- `docs/spec/02-provenance-and-places.md` (§2.4)
- `lemmyi/mem.demand` (`atomic_store_mem`, `ensure_atomic_cell`)

## What is wrong

`docs/spec/02-provenance-and-places.md` §2.4 states that an initializing
`atomic.store ord T %v, %p` on `%plain : %p ↦ T ?` yields a singleton history
`%p ↦ₐ{V_new} T [AtomicEntry { val := %v, rel := V_rel, rmw_consumed := false }]`.

In `lemmyi/mem.demand`, `atomic_store_mem` calls `ensure_atomic_cell`, which:

1. on fresh `alloca` `PlainByte`s (from oracle `pad_bytes`), creates `msg0` holding
   those uninitialized bytes and appends `msg_new` (length 2);
2. on a cell returned to `p ↦ T v ⊢ p ↦ T ?` by erased ghost `from_atomic`, retains
   the existing `MemEntry.AtomicHead(cell)` and appends `msg_new` to its prior history.

Because `p ↦ₐ{q, V_hist} T H` is `Objective` (§2.4), a concurrent thread with an older
view can read uninitialized `alloca` pad bytes or a pre-`from_atomic` value without a
data race.

## Evidence

Stepping `lemmyi` (`check_program == true`, `pad_bytes = [66]`) where thread 0 spawns
thread 1, executes `alloca i32` and `atomic.store release i32 7, %p`, and publishes
`%p` via relaxed `atomic.store` gives `cell.history.length == 2`; thread 1's
`atomic.load acquire i32, %p` (`atomic_read_back = 1`) reads `1111638594`
(`0x42424242`) with `Status.Running`. A second `atomic.store release i32 2, %p` after
`atomic.store release i32 1, %p` (erased `from_atomic` + weakening + re-init) leaves
`cell.history.length == 3` with `1` at index `1`.

## Candidate options

- Track uninitialized vs. initialized plain bytes (and handle re-init after
  `from_atomic`) in `lemmyi/mem.demand` while preserving `msg0` on initialized
  globals/plain stores (keeping RC11 Store Buffering valid).
- Revise `docs/spec/02-provenance-and-places.md` §2.4 to match `lemmyi/mem.demand`'s
  history semantics instead of claiming a singleton `[%v]`.
