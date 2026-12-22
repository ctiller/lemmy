# New `ForeignCall` demand calls effectful `@parse_core` in a `needs proved` demand

`lemmyi/check/rc11_concurrency.demand` (line 292) adds a closed anonymous
`demand (...)` for `extern "C"` oracle-supplied `ForeignWrite` execution with
no `needs` clause, which defaults to `needs proved`
(`docs/spec/06-demands-and-shells.md` §6.1–§6.2). Its body calls
`lemmyi/lemmyi.demand`'s effectful `demand fn @parse_core(64, ...) / { Alloc, Oom }`
without `with` handlers.

As recorded for existing lines 29 and 146 in
`docs/findings/effectful-parse-core-in-proved-demands.md`, `@parse_core` has no
`refines` pure `def` and ensures only `(res ≠ none) → accepts_core(src)`. A
conforming `@parse_core` returning `none` (or any unrelated `CoreProgram`)
refutes line 292, so the demand is unprovable from `@parse_core`'s contract at
Stage 3 (`docs/spec/08-codebase-and-bootstrap.md` §8.4).

Fix: replace `@parse_core(64, ...)` at `lemmyi/check/rc11_concurrency.demand:292`
with the pure `def parse_core` once defined in `lemmyi/` (or construct the
`CoreProgram` value directly, or install handlers and mark the demand
`needs 🎲`).
