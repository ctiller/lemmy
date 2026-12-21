# Bootstrap implementation

`make` builds the seed demand compiler, `lemmy0`, and the current partial
`lemmy1`. The bootstrap stages and their required language features are
specified in [the bootstrap chapter](../docs/spec/08-codebase-and-bootstrap.md).

The current `lemmy1` lowers integer `let` and `slot` declarations initialized
with numeric literals, SSA references, or explicitly parenthesized integer
arithmetic, plus `*%p = value` assignments to
previously declared integer slots in the same function. Inside explicit Core
blocks it also lowers nested `if`/`else`, `while`, `break`, `continue`, and
`return`. Conditions currently accept boolean SSA references or `true`/`false`;
return arguments must already be Core operands. Raw Core can be mixed with
these statements, and untouched source spans are preserved.

Grouped expressions in bindings and assignments support `+`, `-`, `*`, `/u`,
`/s`, `urem`, `srem`, `&`, `|`, `^`, `<<`, `>>u`, `>>s`, unary `-` and `~`,
and `!` for `i1`. Each operation needs its own parentheses, such as
`((%x * 5) + (21 /u 3))`; redundant grouping is also accepted. The declaration
or slot supplies the operand type. The unresolved
[operator grouping contract](../docs/findings/surface-operator-grouping-unspecified.md)
is recorded separately.

Includes, named types, field assignments, general pointer type lookup,
`match`, comparison and call expressions, and expressions in conditions or
return operands remain unimplemented. Always pass the output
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
[the control checks](../lemmyi/check/bootstrap_control.demand),
[the expression checks](../lemmyi/check/bootstrap_expressions.demand), and
[the seed literal checks](../lemmyi/check/bootstrap_literals.demand).
`make check-streams` additionally exercises compiled stream failures.
These sampled and executable checks are bootstrap evidence, not Stage 3 proofs.

Known failing contract regressions live beside the executable checks but are
excluded from `DEMAND_SRCS` while their findings remain unresolved. Currently
[this string/newline demand](../lemmyi/check/known_grammar_string_newline.demand)
records a defect in the normative continuation predicates; it is not passing
evidence for the bootstrap.
