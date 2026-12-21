# Foreign calls do not describe memory effects

`docs/spec/01-core.md` §1.1 binds `extern "C"` declarations to the target C
ABI. In `lemmyi/step.demand`, `OracleChoice.foreign_rets` supplies only result
values: the `ext.is_c` branch of `exec_extern_call` binds them and advances the
caller without any `CoreMem` operation. `Event.ForeignCall` likewise records
only the symbol, arguments, and results.

A C function that writes through a pointer argument therefore has no oracle
choice representing that write. In particular, the owner's pending portable
bootstrap file contract in `docs/spec/08-codebase-and-bootstrap.md` §8.4 routes
file reads through `extern "C" "lem_fs_read"`; the buffer mutation required by
`Fs.Raw.read` in `docs/spec/03-generics-and-effects.md` §3.4 cannot be expressed
by the current Core foreign-call transition.

Clarify whether foreign choices carry checked memory effects, calls use
specified effect summaries, or pointer-mutating externs need another defined
Core boundary. The implementation cannot choose this semantic extension.
