# Stage 2 implementation

The scanner, delimiter reader, and machine-type index start the frontend specified in
[§8.4](../../docs/spec/08-codebase-and-bootstrap.md). It is compiled by the
existing `lemmy1 → lemmy0 → C99` path. There is no `lemmy2` compiler executable
yet: declaration/expression parsing, elaboration, evidence checking, and
lowering remain to implement.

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

`types.lemmy1` indexes the concrete machine-type syntax in the shared
grammar's `.core_type` production. `@type.index(count, kinds, spans, text,
mates, tags, nodes)` consumes a balanced token view after anchor/newline
filtering. That continuation pass remains unimplemented; IDs address the
supplied view. The type index neither moves those tokens nor chooses line
continuation semantics.

The caller supplies a disjoint byte tag array and an aligned array of seven
`iptr` words per token, also disjoint from the borrowed input. All regions
must fit the target address space. A zero tag means no type begins there.
Tags 1–10 are `i1`, `i8`, `i16`, `i32`, `i64`, `i128`, `iptr`, `f32`, `f64`,
and `ptr`; tags 11–15 are array, vector, struct, packed struct, and function
pointer. Node fields are:

| Field | Meaning |
| --- | --- |
| 0 | Exclusive end token ID of the type prefix |
| 1 | First child type token ID |
| 2 | Next sibling type token ID |
| 3 | Array length or vector lane-count token ID |
| 4 | Field alignment literal token ID |
| 5 | First function result type token ID |
| 6 | C ABI string token ID |

`count` denotes an absent link. Function children list parameters followed
by results; field 5 marks the partition. Traverse only children reachable
from the selected root. Ignore that root's sibling and alignment fields:
they may describe an enclosing candidate. Fields of a zero-tag node are
unspecified. A root whose end equals the view length consumes the whole view.

The reverse pass indexes children before parents and skips child spans when
checking lists. It makes no recursive parser calls and uses fixed-size local
scratch slots. Edges are committed only after a complete candidate validates,
so rejected alternatives cannot erase an accepted prefix's alignment.
Dimension and alignment tokens retain their original spelling. This is a
syntax index, not type/layout validation: zero lengths, oversized vectors,
non-scalar vector elements, and invalid alignment values still require the
normative semantic checker.

The [type demands](../../lemmyi/check/bootstrap_lemmy2_types.demand) compare
syntax recognition with the shared grammar and inspect child links, signature
partitions, literal references, and rejected-candidate isolation. The test
adapter exits 4 for unfiltered anchors/newlines, 3 for delimiter errors, and 1
for lexical errors. Otherwise it emits a little-endian 64-bit token count,
then a tag byte and seven 64-bit fields per token. It shares the stream I/O,
effect declarations, input-size limit, and CPU guard of the other adapters.

```sh
make build/lemmy2-types-quick
./build/lemmy0 --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_types.demand
```
