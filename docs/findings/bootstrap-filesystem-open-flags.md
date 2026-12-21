# Bootstrap filesystem flags have no specified encoding

`docs/spec/01-core.md` §1.6 gives `extern "open"` an `i32` flags
argument and mode argument, but defines neither their values nor which byte
paths they accept. `lemmyi/step.demand` records these arguments in `SysOpen`
and takes the result from the oracle without interpreting them.

`docs/spec/08-codebase-and-bootstrap.md` §8.4 requires portable C99 bootstrap
programs and DAG file inclusion. A compiler needs to open source files and
create outputs. Two implementations can choose different flags for reading,
creating, or truncating and both satisfy the current operational demands;
portable bootstrap source cannot choose between them. The existing emitted
Stage-0 wrapper always returns descriptor 4096 without opening a file.

The contract needs either platform-independent flag/mode constants and path
semantics, a specified platform adapter supplying native constants, or a
different portable file-opening interface. Standard input/output can support
stream-based bootstrap work independently of this decision.
