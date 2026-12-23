# Effectful `@parse_core` called in `needs proved` pure demands

## Contract paths

- `lemmyi/lemmyi.demand` (§2, `@parse_core`)
- `lemmyi/check/grammar.demand` (lines 26, 30, 37, 113)
- `lemmyi/check/layout_ssa.demand` (lines 311, 459, 472)
- `lemmyi/check/ops_float.demand` (lines 45, 250)
- `lemmyi/check/rc11_concurrency.demand` (lines 29, 146)
- `docs/spec/03-generics-and-effects.md` (§3.2)
- `docs/spec/06-demands-and-shells.md` (§6.1–§6.2)
- `docs/spec/08-codebase-and-bootstrap.md` (§8.4 Stage 3)

## What is wrong

`lemmyi/lemmyi.demand` declares `demand fn @parse_core(w : Nat, src : String) → (res : Option[CoreProgram]) / { Alloc, Oom }` with `ensures (res ≠ none) → accepts_core(src)` and no `refines` pure `def`. Yet the four `lemmyi/check/*.demand` files call `@parse_core(...)` directly inside anonymous `demand <prop>` propositions with:

1. No `with` handlers for `Alloc` or `Oom` (`Oom` is an unwinding `ctl` capability per `03-generics-and-effects.md` §3.2, and pure propositions have empty capability rows).
2. No `needs` clause, which defaults to `needs proved` (`06-demands-and-shells.md` §6.1(3), §6.2).

Even ignoring capability handling, `@parse_core`'s `ensures` permits returning `none` on every input or returning an arbitrary `CoreProgram` when `accepts_core(src)` holds, so `needs proved` demands asserting `@parse_core(64, src) ≠ none` and specific `check_program` / `run_rc11_default` results are unprovable from `@parse_core`'s contract at Stage 3 (`08-codebase-and-bootstrap.md` §8.4).

## Fix

Define a pure `def parse_core(w : Nat, src : String) → Option[CoreProgram]` in `lemmyi/` that `@parse_core` `refines`, and use pure `parse_core` in `needs proved` demands (or install transparent `Alloc`/`Oom` handlers and mark executable-harness checks `needs 🎲`).
