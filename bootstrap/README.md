# Bootstrap implementation

`make` builds the seed demand compiler, `lemmy0`, and the current partial
`lemmy1`. The bootstrap stages and their required language features are
specified in [the bootstrap chapter](../docs/spec/08-codebase-and-bootstrap.md).

The current `lemmy1` accepts integer `let` and `slot` declarations initialized
with numeric literals or SSA references, plus `*%p = value` assignments to
previously declared integer slots in the same function. It preserves other
source spans. It does not yet lower includes, named types, field assignments,
assignments through other pointers, structured control, or nested expressions.
Always pass its output through `lemmy0` to parse and validate the resulting
Core program.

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
[the lowerer checks](../lemmyi/check/bootstrap_lemmy1.demand) and
[the seed literal checks](../lemmyi/check/bootstrap_literals.demand).
`make check-streams` additionally exercises compiled stream failures.
These sampled and executable checks are bootstrap evidence, not Stage 3 proofs.
