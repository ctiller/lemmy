# Stage 2 implementation

`lexer.lemmy1` and `reader.lemmy1` start the Bootstrap-Lemmy frontend specified in
[§8.4](../../docs/spec/08-codebase-and-bootstrap.md). It is compiled by the
existing `lemmy1 → lemmy0 → C99` path. There is no `lemmy2` compiler executable
yet: parsing, elaboration, evidence checking, and lowering remain to implement.

The scanner implements `lex_lemmy` from `lemmyi/grammar.demand`. The
[executable demands](../../lemmyi/check/bootstrap_lemmy2_lexer.demand) compare
its token kinds, decoded bytes, and physical lines with that definition,
and check retained source spans. It follows the executable integer spellings;
the existing [spelling finding](../../docs/findings/integer-token-spelling-disagreement.md)
remains unresolved. Effective-newline filtering is a later frontend pass.

`@lex.scan(source, length, kinds, spans, text)` borrows a source byte buffer
and three disjoint writable buffers from its caller. For `n` source bytes,
reserve `n` kind bytes, `n` records of `{iptr, iptr, iptr, iptr, iptr}` for
spans, and `2*n` text bytes. All regions must fit the target address space.
The span buffer must satisfy the record alignment. The result is the token
count, or `-1` for invalid lexical input; output from a failed scan is discarded. Empty input requires no buffer accesses.

Token IDs are contiguous indices. Kind numbers follow `TokKind` declaration
order; span fields are source start, exclusive source end, physical line,
decoded-text offset, and decoded-text length. Lines start at one. Source spans
include string delimiters and anchor sigils; token text decodes escapes,
removes anchor sigils, and normalizes warning signs. Text storage needs at
most twice the input bytes because bare warning signs expand from three to
six bytes. Token storage is caller-owned. The scanner uses fixed-size
function-local scratch slots, with no global mutable state or external calls. Buffers can be
reused when processing the next file.

The kinds table separates parser dispatch from the larger span/text records.
Offsets keep token IDs stable if an owning frontend later moves its storage.
The `elemptr [1 × …]` addressing uses the Core element stride; the array count
is not a runtime index bound (§1.4). The caller supplies the actual capacity.

`@read.pair(count, kinds, spans, text, mates, parents)` builds balanced
delimiter trees (§4.1) over a successful scanner result. It recognizes
`(…)`, `[…]`, `{…}`, `⟨…⟩`, `⌜…⌝`, and `⟦…⟧`. Only delimiter tokens
participate: quoted delimiters, anchors, and physical newlines remain leaves.
This pass preserves all tokens; it does not apply line continuation rules or
validate declaration grammar.

The caller supplies two disjoint, aligned arrays of `count` `iptr` values,
also disjoint from the borrowed scanner tables. All regions must fit the
target address space. `mates[id]` is the other endpoint of a delimiter pair,
or `id` for a leaf. `parents[id]` is the nearest enclosing opening token ID,
or `count` at the root; both endpoints of a group have the same parent.
The opening token identifies the group node. Its first child, if present, is
the next token; a sibling follows the current child's mate. No source bytes
or token IDs move.

The result is `count` on success. Otherwise it identifies the first
unexpected or mismatched closing token, or the innermost unclosed opening
token at EOF. These are internal diagnostic locations, not a public error
format; discard partial output on failure. Empty input accesses no buffers.
Parent links serve as the delimiter stack, with constant work per token and
no recursive calls, separate stack buffer, external calls, or mutable globals.
The [reader demands](../../lemmyi/check/bootstrap_lemmy2_reader.demand) check
matching spellings, reciprocal mates, nearest parents, rejection locations,
and deep and wide trees.

`make build/lemmy2-lex-quick` builds the test stream adapter. It is limited to
inputs smaller than 1 MiB and emits binary token records; it is not a compiler
CLI. Its host observations declare `Sys`, `Alloc`, and `Oom` effects in the
demands. The adapter retains the 100 ms CPU guard and a separate wall timeout;
the working target remains 20 ms.

Run its focused demands with:

```sh
make build/lemmy2-lex-quick
./build/lemmy0 --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_lexer.demand
```

`make build/lemmy2-read-quick` builds the analogous reader test adapter,
sharing stream I/O with the lexer adapter and retaining the same limits and
effect declarations. Its output is a little-endian 64-bit count followed by
`(mate, parent)` word pairs. Delimiter failure instead emits its token ID and
exits 3; lexical failure exits 1. Run its demands with:

```sh
make build/lemmy2-read-quick
./build/lemmy0 --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_reader.demand
```
