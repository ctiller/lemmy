# Bootstrap implementation

`make` builds the seed demand compiler, `lemmy0`, and the current partial
`lemmy1`, plus `lemmy0-native` with the compiled Lemmy lexer and
`lemmy0-front` with compiled Lemmy lexing, continuation filtering, and grammar
recognition, then `lemmy0-tables` with the specialized Core syntax assembler.
The latter translates the Stage-2 adapters and runs the full demand suite;
indexed Lemmy types, initializers, declarations, and function/block headers
supply their AST values. Terminator events supply control flow, and indexed
instruction events supply their typed AST values. Indexed architecture headers
and expression trees supply architecture definitions. C adapts these values to
the seed runtime ABI; the normative semantic validator follows AST construction.
The bootstrap stages and their required language features are
specified in [the bootstrap chapter](../docs/spec/08-codebase-and-bootstrap.md).

The current `lemmy1` lowers integer `let` and `slot` declarations initialized
with numeric literals, SSA references, or explicitly parenthesized integer
arithmetic or nested calls, plus `*%p = value` assignments to
previously declared integer slots in the same function. Inside explicit Core
blocks it also lowers nested `if`/`else`, `while`, `break`, `continue`, and
`return`. Conditions accept grouped `i1` expressions and calls; loop conditions are
re-evaluated at the header on each iteration.
Integer return arguments support the same grouped expressions and calls, using
the enclosing function’s result types. Other return arguments remain Core
operands. Raw Core can be mixed with
these statements, and untouched source spans are preserved.

Grouped expressions in bindings and assignments support `+`, `-`, `*`, `/u`,
`/s`, `urem`, `srem`, `&`, `|`, `^`, `<<`, `>>u`, `>>s`, unary `-` and `~`,
and `!` for `i1`. Each operation needs its own parentheses, such as
`((%x * 5) + (21 /u 3))`; redundant grouping is also accepted. The declaration
or slot supplies the operand type. Comparisons support `==`, `≠`, `<u`, `<s`,
`≤u`, `≤s`, `>u`, `>s`, `≥u`, and `≥s`. Operand widths are inferred from
integer function and block parameters, earlier integer `let` bindings,
explicit integer results of raw arithmetic, loads, comparisons, casts, selects,
and atomics, direct and indirect calls, aggregate/vector extraction, Boolean
literals, `!`, or nested comparisons.
Their result is `i1`; operand widths propagate through grouped arithmetic independently.
Other raw instruction results still need contextual typing. The target-specific
`iptr` alias is checked by subsequent Core validation.
Expressions are parsed into a temporary stack before emission, then that stack
is reclaimed. Integer declaration types use a growable stack whose extent resets
at each function boundary; a hash index is built lazily for references. Raw
declarations are recorded while copied, and their result types are resolved and
cached only when used. A scan on the first unresolved reference finds later
block parameters and raw declarations, independent of textual block order.
Dotted opcodes accept spaces, tabs, and anchors between their tokens. Raw calls
retain multiple results, including integer results after noninteger results;
direct calls use the callee declaration and indirect calls their explicit
signature. The first use resolves all results of a call together. Declaration
lookup uses a file-lifetime hash index, and discovery
skips function bodies while respecting quoted text and notes. Extraction uses
the selected field or element of its explicit Core type.
Surface calls obtain argument types from callee signatures and evaluate
arguments left-to-right. Integer parameters and a single integer result are
supported, including forward declarations, recursive calls,
and contiguous dotted symbol names. The unresolved
[operator grouping contract](../docs/findings/surface-operator-grouping-unspecified.md)
is recorded separately.

The [Stage-2 frontend](lemmy2/README.md) has a scanner, continuation filter, delimiter reader, and
type, initializer, global/extern, and architecture-expression indexes plus
instruction/terminator/header parsers, Core body/program assembly, and a pure-language
pattern index and generalized grammar recognizer authored in `.lemmy1`,
built through this rung. The recognizer retains every accepted prefix for all
shared grammar productions, including whole-source recognition after anchor
and newline filtering; it does not yet construct elaborated surface trees.
Separate demands check lexical agreement, effective newlines, balanced trees, source spans,
syntax prefixes and child links over stable token IDs.
`make lemmy2` (or `make build/lemmy2`) builds an initial filesystem-facing
`build/lemmy2` CLI (using `LEM_FS`, a portable ISO C99 `stdio.h` file table)
that loads multi-file inputs with DAG `include "rel/path"` expansion and lowers
the current shell/record/enum subset to `.core`, checked via `make check-lemmy2`;
full Bootstrap-Lemmy lowering, proof checking, and native `lemmyc` remain ahead.

Non-generic named records, including `packed struct`, lower to anonymous
Core layouts with packing and field alignment preserved. Type-position
indexing preserves unrelated labels, opcodes, and symbols with the same name;
record fields can name later declarations. Integer field assignments such as
`%row.kind = %kind` use record identities established by raw `alloca Record`
or `elemptr [N × Record]`. A pointer binding such as
`let %field : ptr = %row.kind` lowers to the named field's address, as
specified by [§2.2](../docs/spec/02-provenance-and-places.md) and
[§8.4](../docs/spec/08-codebase-and-bootstrap.md); reading its value still
requires an explicit `load`. Grouped projections allow continuation newlines. This works for any
field type, including aggregates, and introduces no alignment assertion.
Definitions and type sites have file lifetime; pointer identities are scoped
to their declaring function. Unknown fields,
unknown pointee types, duplicate fields, and cyclic layouts are rejected.
The compiler's program-item writer uses this path.

Includes, enums, record constructors and slots, chained projections,
general pointer bindings and type propagation, `match`, and surface calls
beyond integer signatures with one result remain unimplemented. Record aliases in raw Core
currently cover signatures, globals, and the type operands of `const`,
`alloca`, `load`, `store`, `fieldptr`, `elemptr`, `extractvalue`, and `insertvalue`.
Additional type positions in conversions, selects, indirect calls, and
architecture instructions remain.
Comparisons without a typed operand are rejected;
the [literal-only width rule](../docs/findings/comparison-literal-width-unspecified.md)
is unresolved. Always pass the output
through `lemmy0` to parse and validate the resulting Core program.

For a source file using the supported subset:

```sh
make
./build/lemmy1 < input.lemmy1 > build/input.core
./build/lemmy0 build/input.core -o build/input.c
cc -std=c99 -pedantic -Wall -Wextra -Werror -O2 -DLEM_STDIO -I. \
  build/input.c build/lemmyi_gen.o -o build/input
./build/input
```

The lowerer reads standard input and writes candidate Core to standard output.
`LEM_STDIO` enables real standard streams in generated C99 programs. These
Core programs use the erased external-call boundary; host observations in
the regression demands declare their effects explicitly.

`make check` runs executable demands, including
[the binding checks](../lemmyi/check/bootstrap_lemmy1.demand),
[the record checks](../lemmyi/check/bootstrap_records.demand),
[the control checks](../lemmyi/check/bootstrap_control.demand),
[the condition checks](../lemmyi/check/bootstrap_conditions.demand),
[the comparison checks](../lemmyi/check/bootstrap_comparisons.demand),
[the local type checks](../lemmyi/check/bootstrap_local_types.demand),
[the raw result checks](../lemmyi/check/bootstrap_raw_types.demand),
[the raw call checks](../lemmyi/check/bootstrap_raw_calls.demand),
[the extraction checks](../lemmyi/check/bootstrap_raw_extracts.demand),
[the expression checks](../lemmyi/check/bootstrap_expressions.demand),
[the call checks](../lemmyi/check/bootstrap_calls.demand),
[the return checks](../lemmyi/check/bootstrap_returns.demand), and
[the seed literal checks](../lemmyi/check/bootstrap_literals.demand).
For focused iterations, run `make all build/lemmy1-quick build/lemmy0-quick`, then select a demand file:
`./build/lemmy0 --check-demands --demand-file lemmyi/check/bootstrap_calls.demand`.
An unmatched path fails. Each guarded test executable runs its program in a
child process under one POSIX timer, two seconds of wall time for blocked I/O.
It exits 124 when the timer expires, 128 plus the signal number when another
signal kills the child, and with the child's exit code otherwise. The watchdog
unblocks its signal and leaves the timer armed through exit-time stream
flushing. Compiler observations invoke these executables directly, with no
external timeout process or polling interval.

CPU time stops nothing and fails nothing. Each guarded executable has a CPU
budget, set where `bootstrap/check/` wraps it: 100 ms for lowering, most
Stage-2 adapters, frontend and table translation, the allocation-lookup check,
and the stack check; 500 ms (with a 900 ms wall timeout) for the
expression-graph adapter; 250 ms for seed and native-lexer translation; 10 ms
for the watchdog probe. The
waiting parent reads the CPU time of the child and of the processes the child
waited for. When that exceeds the budget, however the child ended, it appends
the time, the budget and the command to `build/over-budget`. `make check`
empties that file first, and ends by listing its runs, each with the demand
that ran it, whether or not a check failed. After focused iterations,
`awk -f bootstrap/check/over-budget.awk build/over-budget` lists the runs
recorded since. The probe's two CPU loops spend 200 ms by design and are
always listed. The working target is 20 ms. The
[watchdog demands](../lemmyi/check/bootstrap_budgets.demand) exercise normal
returns, CPU loops, blocked I/O, final flushing, and inherited signal masks
with short test limits. A separate test supervisor uses a monotonic deadline
to reap stalled probes even when the timer mechanism under test fails.
`make check-streams` additionally exercises compiled stream failures.

The C99 emitter uses native unsigned registers for supported scalar functions,
including the lowerer, and adapters when calling the general boxed emitter.
Field and element address calculations use the compiled normative layouts
and stay in scalar frames. Unsigned arithmetic preserves Core wrapping; memory
access still checks the allocation registry. Single-threaded access caches registry indices, rechecking
liveness and bounds on every hit. Aggregates, i128, unsupported operators and pthread
execution retain the general emitter. `-DLEM_BOXED_CORE` selects general frames
for comparison.
The lookup cache also retains the last allocation and eight recent allocation
ranges. Adjacent field accesses and alternating buffers can reuse those entries
without scanning persistent globals, even when their address-cache slots collide.
All hits recheck the live registry record; zero-byte lookups still use registry
order. The [allocation lookup demand](../lemmyi/check/bootstrap_allocation_lookup.demand)
checks bounds, permissions, registry relocation, dead and reused entries, frame
exit, and colliding buffer accesses at both pointer widths with a 100 ms CPU
budget (20 ms target).

Scalar-frame stack allocations use reusable byte chunks and a separate ownership
stack. Each call checkpoints that storage and releases its allocation-registry
entries on return; loops retain distinct allocations until their frame ends.
Each allocation keeps its own bounds, alignment, and zero initialization.
Chunks grow as needed and retain capacity for reuse. Mappings and boxed-frame
allocations keep their separate ownership. The
[`bootstrap_native_stack.demand`](../lemmyi/check/bootstrap_native_stack.demand)
checks nested and loop allocations at both pointer widths, with a host-allocation
bound and a 100 ms CPU budget.
These sampled and executable checks are bootstrap evidence, not Stage 3 proofs.

Known failing contract regressions live beside the executable checks but are
excluded from `DEMAND_SRCS` while their findings remain unresolved. Currently
[this string/newline demand](../lemmyi/check/known_grammar_string_newline.demand)
records a defect in the normative continuation predicates; it is not passing
evidence for the bootstrap.

`bootstrap_speed.demand` observes full Core parsing, validation, and C99
emission with a 250 ms CPU budget. Lowering has a 100 ms budget. Both target
20 ms and use a wall timeout for blocked I/O.

Grammar recognition uses a scoped scratch checkpoint: after its Boolean result
is known, its temporary storage is reused for token adaptation and AST work.
Caller-owned source and AST values remain outside that checkpoint.
`bootstrap_scopes.demand` exercises translation with a 112 MiB arena cap and
the same 250 ms CPU budget, and checks retained results across later parses.

`bootstrap_lists.demand` checks empty-list concatenation and shared-prefix
appends under the same arena cap and CPU budget before the full demand suite.

[The block checks](../lemmyi/check/bootstrap_blocks.demand) exercise parser
storage growth beyond 128 and 256 blocks. They inspect the 281-block crash
reproducer's AST and compile a 262-block function with a small reachable
component against the existing 250 ms translation budget, and
[the 281-block conditional-chain demand](../lemmyi/check/known_bootstrap_block_validation.demand)
runs in `DEMAND_SRCS` against the same budget. Shipping validation calls the
compiled normative `check_program`.

`bootstrap_equality.demand` checks equality of shared immutable trees under
the same arena cap and the wall timeout. Comparison skips identical storage while
retaining structural comparison for separately constructed values and keys.
Comparing two independently built trees with internally shared descendants
still exceeds the budget. [Its demand](../lemmyi/check/known_bootstrap_equality_sharing.demand)
is excluded while [the finding](../docs/findings/bootstrap-equality-independent-sharing-cost.md)
remains open.

Indexed initializer conversion handles deep records without recursive syntax
parsing, but normative validation of nested record layouts still exceeds the
translation budget. [Its demand](../lemmyi/check/known_bootstrap_nested_layout.demand)
remains excluded while [the finding](../docs/findings/bootstrap-nested-layout-validation-cost.md)
is open; the passing AST checks do not establish fast complete translation.

Stages 3–5 (`make lemmyk1 lemmyc1`, `make lemmyk2 lemmyc2 lemmyi2`,
`make lemmyk3 lemmyc3 lemmyi3`, `make check-stage3`, and `make check-stage45`)
compile the self-hosted compiler, proof checker, and `lemmyi` harness through
`build/lemmy2` into native x86_64 ELF64 fixed-point binaries without altering
`all`, `check`, or `check-streams`; see [lemmyc/README.md](../lemmyc/README.md).
