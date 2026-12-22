# Stage 2 implementation

The scanner, continuation filter, delimiter reader, type/initializer/declaration/architecture-expression
and pattern indexes, shared grammar terminals and generalized recognizer,
instruction/terminator/header parsers, and Core body/program assembly start the frontend specified in [§8.4](../../docs/spec/08-codebase-and-bootstrap.md). It is compiled by the
`lemmy1 → lemmy0-tables → C99` path. The original seed `lemmy0` builds the
lexer for `lemmy0-native`, which builds the frontend library for `lemmy0-front`.
That compiler uses compiled Lemmy lexing, continuation filtering, terminal
indexing, and grammar recognition to build the Core table library for
`lemmy0-tables`. The latter uses specialized Core syntax assembly during
compilation; the generalized recognizer remains separately exercised. C converts
the indexed values to the seed AST ABI, then the normative semantic validator runs.
There is no `lemmy2` compiler executable yet. Syntax forests and initial scalar
shell lowering are present; general elaboration, evidence checking, lowering,
and the compiler driver remain incomplete.

The scanner implements `lex_lemmy` from `lemmyi/grammar.demand`. The
[executable demands](../../lemmyi/check/bootstrap_lemmy2_lexer.demand) compare
its token kinds, decoded bytes, and physical lines with that definition,
and check retained source spans. It follows the executable integer spellings;
the existing [spelling finding](../../docs/findings/integer-token-spelling-disagreement.md)
remains unresolved. Effective-newline filtering is a separate frontend pass.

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
demands. The adapter has a 100 ms CPU budget, which `make check` reports and
never enforces, and a wall timeout; the working target remains 20 ms.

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
filtering. IDs address the supplied view. The type index neither moves those tokens nor chooses line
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
effect declarations, input-size limit, and CPU budget of the other adapters.

```sh
make build/lemmy2-types-quick
./build/lemmy0 --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_types.demand
```

`initializers.lemmy1` indexes `.core_const_init` and `.core_global_init` in
one reverse pass. `@init.index(count, kinds, spans, text, mates, tags, nodes)`
uses the same balanced, normalized input view as the type pass. Shared token
access lives in `tokens.lemmy1`; neither pass allocates or interacts with the
external system. This is syntax only: literal range checks, symbol resolution,
and conformance to an expected machine type remain for elaboration.

The caller supplies disjoint output regions: one tag byte and five aligned
`iptr` words per token, also disjoint from the input. All regions must fit the
target address space. Tags 1–13 denote zero, null, true, false, integer,
negative integer, float, negative float, string, symbol, struct, array, and
vector; tag zero means no initializer starts there. The five fields are
exclusive end, first child, next sibling, literal token, and constant flag.
Absent links are `count`. The constant flag is one exactly when the valid
initializer contains no symbol reference, distinguishing the two productions.
Leaf literal references point to the value token (after the optional minus);
aggregate literal references are absent. Fields of zero-tag nodes are unspecified.
Ignore the selected root's sibling link, which can belong to an enclosing
initializer. A nonzero root ending at `count` consumes the whole view.

Aggregate lists are nonempty. Their child links are committed only after the
whole candidate validates. Children are indexed before their parents; lists
skip entire child spans. The pass uses fixed-size scratch and no recursive
calls, with linear work in token count and storage reusable for the next file.

The [initializer demands](../../lemmyi/check/bootstrap_lemmy2_initializers.demand)
compare both classifications with the shared grammar, inspect literal and
child links, and exercise deep and wide aggregates. The adapter shares the
other syntax adapter's input limit, effects, budget, timeout, and exit codes.
Successful output is a little-endian 64-bit token count followed by a tag byte
and five 64-bit fields per token.

```sh
make build/lemmy2-initializers-quick
./build/lemmy0 --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_initializers.demand
```

`declarations.lemmy1` composes the type and initializer indexes to recognize
`.core_global` and `.core_extern` prefixes. `@decl.index(count, kinds, spans,
text, mates, types, inits, tags, nodes)` borrows the successful reader tables
and the two syntax-node arrays for the same normalized view. It preserves
all input arrays. The caller supplies disjoint output storage of `count`
bytes for tags and eleven aligned `iptr` words per token, also disjoint from
the input; all regions must fit the target address space. Empty input accesses
no buffers. Outputs can be reused on the next invocation.

Tags 1, 2, and 3 denote const globals, mutable globals, and externs. Tag zero
means neither declaration starts there. Fields are:

| Field | Meaning |
| --- | --- |
| 0 | Exclusive end token ID |
| 1 | Declared symbol token ID |
| 2 | Global's type root |
| 3 | Global's initializer root |
| 4 | Global's alignment literal |
| 5 | External name string |
| 6 | C ABI string, when present |
| 7 | First parameter SSA token |
| 8 | First result type root |
| 9 | Type root for a parameter SSA token |
| 10 | Next signature item |

Absent fields are `count`. Fields 0–8 belong to declaration roots; fields
9–10 live on signature items even though their declaration tag is zero.
Follow field 10 from the first parameter or result, with separate list tails.
Result items are type roots; parameter items carry their type in field 9.
These links are independent of the type index's nested child/sibling links.
All signature links remain absent unless the entire extern validates.
An external name of `"C"` without a second string has no ABI marker; with a
second string, the first decoded `"C"` is the ABI marker.

The pass uses fixed local scratch and scans complete indexed type/initializer
spans without recursive parsing or allocation. It neither resolves symbols nor
checks layout, initializer conformance, duplicate parameter names, or foreign
symbol availability. It indexes prefixes wherever they start; it does not
check program separators or parse function definitions. Continuation filtering
and those later checks remain separate frontend work.

The [declaration demands](../../lemmyi/check/bootstrap_lemmy2_declarations.demand)
compare both productions with the grammar and inspect retained references,
ordered signature lists, rejected-candidate isolation, and deep/wide inputs.
The adapter composes lexer, reader, type, initializer, and declaration passes,
with the existing input limit, effects, budget, timeout, and rejection codes.
It emits a little-endian 64-bit count, then a tag byte and eleven 64-bit fields
per token.

```sh
make build/lemmy2-declarations-quick
./build/lemmy0 --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_declarations.demand
```

`control.lemmy1` parses one complete `.core_term` interval. `@flow.parse(count,
kinds, spans, text, mates, types, inits, begin, limit, events)` borrows the
reader, type, and initializer tables for the same balanced, normalized view.
It consumes exactly `[begin, limit)`, where IDs still address the full view.
The result is `(tag, used)`: tags 1–7 denote `jmp`, `br`, `switch`, `ret`,
`become`, `trap`, and `unreachable`. Failure returns `(0, 0)`; discard partial
event bytes. An empty interval or a limit outside `count` fails without buffer
accesses.

The caller supplies a disjoint aligned array of `{iptr role, iptr token_id}`
records, also disjoint from the input. Capacity `limit - begin` suffices for a
valid interval; all storage must fit the target address space. Events retain
source order, with distinct token IDs and these roles:

| Role | Token reference |
| --- | --- |
| 1 | Type root |
| 2 | Operand root |
| 3 | Destination label |
| 4 | Argument-list opening parenthesis |
| 5 | Signed switch-case value start (minus, when present) |
| 6 | Case-table opening bracket |
| 7 | Become callee symbol |

Delimiter mates identify list boundaries; the existing type and initializer
tables retain internal shapes. Thus bare `label` and `label()` are distinct,
and nested aggregate operands need only one event. This pass preserves all
inputs, reuses caller-owned output, and uses fixed local scratch without
recursive parsing, allocation, or external calls. It skips indexed operand
and type spans and visits argument/case lists in source order. Symbol operands
are accepted, but aggregates containing symbol references are global
initializers and are rejected here. Destination resolution, case uniqueness,
operand typing, and call/edge arity remain semantic checks.

The [terminator demands](../../lemmyi/check/bootstrap_lemmy2_control.demand)
compare syntax with the grammar, inspect events, and exercise deep operands
and wide argument/case lists. The adapter uses the existing stream limits,
effects, budget, and timeout. It exits 5 for syntax failure, with no output; other
rejection codes match the syntax adapters. Success emits little-endian 64-bit
words: token count, tag, event count, then `(role, token ID)` pairs.

```sh
make build/lemmy2-control-quick
./build/lemmy0 --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_control.demand
```

`instructions.lemmy1` parses `.core_instr` with the same interval and storage
contract as the terminator parser. `@ins.parse(count, kinds, spans, text,
mates, types, inits, begin, limit, events)` returns `(shape, used)` or `(0, 0)`
on failure; discard partial event bytes on failure. Capacity `limit - begin`
records suffices. Inputs are preserved, output may be reused, and empty or
out-of-bounds intervals fail before any buffer access.

`instruction-tables.lemmy1` holds sorted opcode spellings, required result
counts, and short syntax patterns. Shapes 1–40 follow the alternatives in
`ssa_instr_body`; shapes 41 and 42 are direct and indirect calls. The opcode
start event retains the particular operation within a shape. Known dotted
names use a fixed 24-byte local buffer and binary lookup; `arch.a.b.c` is
recognized separately so its identifier lengths are unrestricted. Dotted
extensions obey the grammar's physical-line check and allow whitespace
around the dot. The tables are implementation data, not a new grammar.

Events are ordered, distinct token references. The instruction pass uses
roles 1 (type), 2 (operand or constant), 4 (argument-list opener), and 7
(symbol), plus:

| Role | Token reference |
| --- | --- |
| 8 | Result SSA binder |
| 9 | First opcode token |
| 10 | Comparison, atomic, or prefetch qualifier |
| 11 | Integer index, alignment, or scale literal |
| 12 | Type-list opening parenthesis |
| 13 | Shuffle-index opening bracket |
| 14 | C ABI string |

Type and argument lists retain their opening tokens even when empty. Existing
mate links delimit them. Operand, type, and constant events point to indexed
roots; shuffle indices must instead be unsigned integer tokens in a nonempty
square or angle list. Only call instructions permit arbitrary result counts;
overflow and compare-exchange require two, other result-producing operations
one, and side-effect-only operations none. These are syntactic counts, not
callee-signature checks. Type conformance, layout, ranges, name resolution,
atomic ordering legality, and architecture availability remain semantic work.

The pass has no external calls, recursive parsing, or per-node allocation.
It uses fixed local scratch and skips the indexed spans of types and operands.
The [instruction demands](../../lemmyi/check/bootstrap_lemmy2_instructions.demand)
cover every opcode family and qualifier, retained events, rejection cases,
long architecture identifiers, and deep/wide inputs. Its adapter has the same
protocol, effects, limits, and rejection codes as the terminator adapter;
the tag word carries the instruction shape.

```sh
make build/lemmy2-instructions-quick
./build/lemmy0 --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_instructions.demand
```

`arch-expressions.lemmy1` indexes `.core_arch_expr` prefixes. `@arch.index(count,
kinds, spans, text, mates, types, inits, tags, nodes)` borrows the reader,
type, and initializer tables for the same balanced, normalized token view.
Inputs are preserved. The caller supplies disjoint output arrays of one tag
byte and eight aligned `iptr` words per token, also disjoint from input.
All regions must fit the target address space; empty input accesses no buffers.
Outputs may be reused for the next file.

Tags 1–12 follow the grammar alternatives: SSA, group, constant, binary,
unary, integer comparison, conversion, select, extractelement, vector,
reduction, and fused multiply-add. Tag zero and end zero mean no expression
begins there. Fields are:

| Field | Token reference |
| --- | --- |
| 0 | Exclusive end of the expression prefix |
| 1 | First child expression |
| 2 | Second child expression |
| 3 | Primary type root |
| 4 | Conversion result type or select arm type |
| 5 | Constant initializer root |
| 6 | Integer comparison predicate |
| 7 | Third child expression |

Absent references are `count`. Each root owns its fixed-arity child references,
including overlapping dotted prefixes such as `reduce.add` and `add`.
Vectors store their first child; advance from a child's exclusive end past
the comma until that end equals the vector's closing token (`root.end - 1`).
Groups retain their sole child. SSA leaves use their own token ID; opcode
spellings remain in the input tables. Type and initializer roots retain their
internal shapes in the borrowed indexes.

The reverse pass uses fixed local scratch, without recursive parsing,
per-node allocation, or external calls. It skips indexed type, initializer,
and child spans, publishing only validated expression roots. This is syntax
only: type agreement, literal ranges, name resolution, and architecture
semantics remain later checks. Whole-view recognition requires a nonzero tag
at token zero whose end equals `count`.

The [architecture-expression demands](../../lemmyi/check/bootstrap_lemmy2_arch_expressions.demand)
compare recognition with the grammar, check root-owned references and failed
candidate isolation, and exercise deep and wide inputs. Its adapter shares
the existing stream limits, effects, budget, timeout, and lexical/delimiter/
normalization rejection codes. Success emits a little-endian 64-bit count,
then one tag byte and eight 64-bit fields per token.

```sh
make build/lemmy2-arch-expressions-quick
./build/lemmy0 --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_arch_expressions.demand
```

`headers.lemmy1` parses complete function, block, and architecture-definition
headers from `01-core.md` §1.1. `@head.parse(count, kinds, spans, text, mates,
types, begin, limit, events)` borrows the reader and type tables for the same
balanced, normalized view. Function and architecture headers exclude body
braces; block headers include their final colon. This pass does not parse
bodies or choose continuation semantics.

The result is `(tag, used)`, with function=1, block=2, architecture=3. Failure
returns `(0, 0)`; discard partial event bytes. It requires exactly `[begin,
limit)`; invalid or empty bounds fail before buffer access. The caller supplies
a disjoint aligned `{iptr role, iptr token_id}` array with `limit - begin`
records, also disjoint from borrowed input. All storage must fit the target
address space. Inputs are preserved, output is reusable, and IDs address the
full view even when `begin` is nonzero.

Events are ordered, distinct token references. Roles reuse type=1, symbol=7,
SSA binder=8, list opener=12, and ABI=14, and add:

| Role | Token reference |
| --- | --- |
| 15 | Exported name string |
| 16 | Inline attribute value (`always` or `never`) |
| 17 | Block label |
| 18 | Cold attribute |
| 19 | Architecture path's first identifier |

Parameter and result lists retain openers even when empty. Each parameter
emits its SSA binder followed by its type root; results emit type roots.
Existing type tables retain nested structure. Architecture paths can have
arbitrarily many or long identifiers, subject to caller storage, with the
same dotted-name physical-line check as the grammar. The input retains their
full spelling. Repeated inline attributes preserve their order. Export name
`"C"` alone has no ABI marker; decoded `"C"` followed by another string does.
Keyword-shaped block labels remain valid identifiers.

The parser reuses declaration parameter validation and instruction type-list
parsing. It uses fixed local scratch without recursive parsing, allocation,
or external calls. Name resolution, duplicate binders, type/layout checks,
and attribute policy remain separate semantic work.

The [header demands](../../lemmyi/check/bootstrap_lemmy2_headers.demand) append
fixed bodies to compare headers against the existing grammar productions,
check exact event references, and exercise deep/wide inputs. Its stream
adapter shares the instruction adapter's protocol, effects, budget, timeout,
size limit, and rejection codes; the tag word identifies the header kind.

```sh
make build/lemmy2-headers-quick
./build/lemmy0 --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_headers.demand
```

`lines.lemmy1` preserves effective line separators while providing the dense
view used by the syntax indexes. `@lines.pack(count, kinds, spans, out_kinds,
out_spans, gaps)` takes tokens **after** continuation filtering; it does not
implement or choose those rules. It removes Newline tokens and records a byte
at each gap: `gaps[id]` is one when a newline preceded dense token `id`, and
`gaps[result]` records trailing newlines. Repeated newlines share one gap.
Other tokens retain all five span fields and borrow the original decoded text.
An Anchor returns `-1`; discard partial output. The result otherwise is the
dense token count. Caller-owned output capacities are `count` kind bytes,
`count` aligned five-word span records, and `count+1` gap bytes, all disjoint
from each other and the input. Even empty input writes its single gap byte.

`@body.function(count, kinds, spans, text, mates, gaps, types, inits, begin,
limit, rows, events)` assembles the existing `.core_fn` grammar over an exact
`[begin, limit)` interval of that dense view. The caller first pairs its
delimiters and indexes types/initializers. All IDs refer to this same view;
physical lines remain available for dotted names. Internal gaps are permitted
only immediately after `{` or before `}`, as consumed by the grammar's
`match_kw_at`. Instructions require separators, blocks require terminators,
and the function requires at least one block. The existing
[own-line discrepancy](../../docs/findings/rule3-identifier-collision-and-core-lines.md)
remains unresolved: this grammar assembly does not decide the additional prose
layout rule. It does not validate names, SSA, types, or control-flow edges.

The result is `(row_count, event_count)`, or `(0,0)` on failure, whose partial
output must be discarded. Empty/out-of-range intervals fail before buffer
access. Both outputs are caller-owned, aligned, disjoint from each other and
all input, and reusable; reserve `limit-begin` seven-word rows and that many
two-word events. All byte sizes must fit the target address space. Inputs are
preserved. Rows appear in source order:

| Field | Meaning |
| --- | --- |
| 0 | Kind: function 1, block 2, instruction 3, terminator 4 |
| 1 | Tag from the corresponding header/instruction/terminator parser |
| 2–3 | Begin and exclusive end token IDs; functions/blocks include children |
| 4 | Owner row: function uses `count`, blocks use 0, instructions/terminators use their block row |
| 5–6 | First and exclusive end event indices for this row's own syntax |

Events concatenate the existing parsers' `(role, token ID)` records, preserving
source order. Function/block event ranges describe only their headers. Dense
rows and stable indices keep ownership separate from token and type tables;
there are no recursive parser calls, per-node allocations, or external calls.
Scratch slots have call lifetimes; storage is supplied at file/pass lifetime.

The [body demands](../../lemmyi/check/bootstrap_lemmy2_bodies.demand) supply
already effective token fixtures, compare with `eval_rule` on those tokens,
and inspect rows, ownership, event ranges, and 1,000-instruction/block/depth
cases. The stream adapter treats every input Newline as effective; it is not a
source compiler. It emits three little-endian 64-bit counts (tokens, rows,
events), then seven-word rows and two-word events. Lexical, delimiter, anchor,
and syntax failures exit 1, 3, 4, and 5 respectively. It retains the shared
I/O effects, input limit, 100 ms CPU budget, and wall timeout; 20 ms remains
the working target.

```sh
make build/lemmy2-bodies-quick
./build/lemmy0 --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_bodies.demand
```

`programs.lemmy1` assembles the `.core_program` grammar from the same dense
token view and effective gap table. `@program.parse(count, kinds, spans, text,
mates, gaps, types, inits, decl_tags, decls, arch, items, bodies, events)`
borrows successful delimiter, type, initializer, declaration, and architecture
indexes for that view. It requires a separator between declarations, permits
an empty program, and checks each declaration's internal gaps. Architecture
headers locate the indexed result type before finding the body brace, so a
struct result cannot be mistaken for a body. This remains syntax assembly:
continuation filtering, the recorded prose layout discrepancy, name/type/SSA
checking, and compilation remain separate.

The result is `(item_count, body_count, event_count)`; `(-1,0,0)` means failure
and discards all partial output. Empty input returns `(0,0,0)` without buffer
access. Output tables are disjoint from each other and all inputs, aligned,
caller-owned, and reusable. Reserve `count` eight-word items, `count` seven-word
body rows, and `count` two-word events; all sizes must fit the target address
space. Inputs are preserved. Item fields are:

| Field | Meaning |
| --- | --- |
| 0 | Kind: const global 1, mutable global 2, extern 3, function 4, architecture definition 5 |
| 1–2 | Begin and exclusive end token IDs |
| 3–4 | First and exclusive end row indices in the shared body table |
| 5–6 | First and exclusive end indices in the shared event table |
| 7 | Architecture-expression root token ID, or `count` when absent |

Global/extern details remain in `decls` at the item's begin token; those items
have empty body/event ranges. Architecture items retain header events and an
expression-root reference, with empty body ranges. Function items retain all
of their body rows and events. The function parser's local owner and event
indices are rebased into the shared tables; token IDs and the `count` sentinel
remain unchanged. Item ranges cover the complete dense view in source order.
The assembler uses fixed local scratch, with no recursive parsing, per-node
allocation, or external calls.

The [program demands](../../lemmyi/check/bootstrap_lemmy2_programs.demand)
compare effective-token fixtures directly with the existing grammar evaluator
and check exact tables, separators, failed-prefix discard, 1,000 globals,
500 functions/architecture definitions, and 1,000 nested result types. The
adapter retains the shared input limit, effects, budget, timeout, and failure
codes. Its successful stream has four little-endian 64-bit counts (tokens,
items, bodies, events), followed by eight-word items, seven-word bodies, and
two-word events. An empty program emits four zero counts. As with the body
adapter, supplied Newlines are already effective; this is not a compiler CLI.

```sh
make build/lemmy2-programs-quick
./build/lemmy0 --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_programs.demand
```

## Patterns

`patterns.lemmy1` indexes `.pat` and `.pat_atom` prefixes for later `let` and
`match` elaboration. It accepts the same balanced, normalized token view as the
Core indexes: no anchors or newline tokens, with original physical lines and
decoded token text retained. Binding, constructor resolution, pattern typing,
and continuation filtering remain separate.

`@pat.index(count, kinds, spans, text, mates, tags, nodes)` borrows successful
scanner/reader tables and fills caller-owned output: one tag byte and six aligned
`iptr` words per token. Inputs and outputs must be disjoint, fit the target
address space, and remain valid through the call. Inputs are preserved; output
storage can be reused. Empty input accesses no buffers.

Tags are path=1, integer=2, negative integer=3, string=4, symbol literal=5,
SSA name=6, tuple=7, list=8. Path syntax includes `_`, `true`, and `false`;
these tags do not resolve their meaning. Zero means no pattern begins here.

| Field | Meaning |
|---|---|
| 0 | Exclusive end of the longest pattern prefix; zero when invalid |
| 1 | Exclusive end of its first atom; zero when invalid |
| 2 | First argument/element pattern, or `count` when absent |
| 3 | Next atom after `::`, or `count` when absent |
| 4 | Exclusive dotted-path end, or `count` for other tags |
| 5 | Literal/SSA token, or `count` for paths and groups |

For constructor arguments, field 4 identifies the opening parenthesis when
field 1 extends beyond the path. To traverse arguments or group elements, advance
from a child's field 0 past the comma; stop at the closing delimiter. Empty
groups have no child. Cons links retain the source sequence without choosing a
semantic tree grouping. Each row owns its references, so a constructor and its
parenthesized argument list can both expose independent prefixes.

The reverse pass reuses dotted suffixes, cons tails, and complete child spans;
it uses fixed scratch slots, no recursion, per-node allocation, or external
calls. Invalid extensions retain shorter valid prefixes. The guarded
`build/lemmy2-patterns-quick` adapter emits a little-endian token count followed
by one tag byte and six little-endian 64-bit fields per token. Its shared stream
limits and status codes match the initializer adapter. The separate
[`bootstrap_lemmy2_patterns.demand`](../../lemmyi/check/bootstrap_lemmy2_patterns.demand)
compares grammar acceptance and maximal prefixes, exact references, empty and
invalid inputs, and deep/wide syntax. Its observation declares `Sys/Alloc/Oom`.


`terminals.lemmy1` supplies the terminal operations from the shared grammar
for higher-stratum parsing. `@syntax.index(count, kinds, spans, text, nodes)`
borrows a scanner token view and writes two aligned `iptr` fields per token:
maximal dotted-path end (zero if absent) and next non-newline ID (including
this token). `count` is the end sentinel. Storage is caller-owned, disjoint
from the inputs, reusable, and must fit the target address space. Empty input
accesses no buffers. Views may retain or omit anchors/newlines, but must keep
token order and physical lines; this pass does not perform continuation
filtering or require balanced delimiters.

The reverse pass reuses suffix results, taking linear time and fixed local
scratch. Only identifier components on the first component's physical line
extend a path; the dot's own line is not checked, following the grammar.
Tokens and their span/text arrays remain unchanged.

`@syntax.category(count, kinds, spans, text, nodes, id, category)` returns
`(first, last, stride)`, an inclusive arithmetic sequence of accepted end IDs.
Failure is `(0, 0, 0)`. Paths have stride two and retain every dotted prefix;
other successes have one endpoint and stride one. Thus all path endpoints
across a long dotted name require linear index storage rather than quadratic
lists. Category numbers follow this order:

| IDs | Categories |
| --- | --- |
| 0–2 | ident, path, arch_op |
| 3–7 | ssa_name, sym_name, meta_name, symbol_lit, hash_pin |
| 8–10 | int_lit, float_lit, str_lit |
| 11–13 | op_tok, newline, line_break |

`arch_op` consumes exactly four components beginning with `arch`, even when
more components follow. `line_break` consumes a run of NL tokens or succeeds
without consuming at a physical-line gap; no category matches at EOF. Invalid
category IDs or token IDs fail before accessing input buffers. Binary operators
use exact packed UTF-8 keys and binary lookup; all other category queries are
constant time after indexing.

`@syntax.keyword(count, kinds, spans, text, nodes, id, word, size)` returns
the accepted end ID, or zero. Words are borrowed byte ranges, without a fixed
length limit or NUL-termination requirement. Dotted keywords may end before
the maximal path. An opening brace absorbs immediately following NL tokens;
a closing brace skips preceding NL tokens. Other keywords do not skip NLs.
Empty words fail. `@syntax.string(count, kinds, spans, text, id, word, size)`
implements `StrEq` over decoded string bytes. `@syntax.excluded` takes the
same arguments as `keyword` and implements one `NotKw` exclusion: matching
any decoded token text or any dotted identifier prefix. It does not apply
brace whitespace skipping. Lists of exclusions are a caller operation.

These helpers allocate no nodes and have no external interaction. They retain
syntax only; they do not choose expression grouping, resolve names, or parse
higher-level productions. The [terminal demands](../../lemmyi/check/bootstrap_lemmy2_terminals.demand)
compare all endpoint ranges and keyword/string/exclusion results against the
normative matcher at every token position, including EOF. The test stream
adapter takes a quoted query, a `0`/`1` flag for retaining/removing physical NL
in the test view, a comma, then source on the same line. The comma resets the
lexer's previous-expression state so initial symbol literals tokenize exactly
as standalone source. It emits a little-endian token
count and 47 words per position including EOF. The adapter retains the shared
input limit, effects, budget and timeout; malformed lexical input exits 1.

```sh
make build/lemmy2-terminals-quick
./build/lemmy0 --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_terminals.demand
```

`parser.lemmy1` recognizes an immutable grammar instruction graph over token
views indexed by `syntax.index`. `grammar.lemmy1` supplies the shared grammar's
112 productions as a packed graph, with a readable production inventory.
The [parser demands](../../lemmyi/check/bootstrap_lemmy2_parser.demand) compare
complete endpoint sets with `eval_rule`, require a positive fixture for each
production, and exercise ambiguity, nullable cycles, exhaustion, and reused
storage. This is recognition: it neither builds a derivation tree nor chooses
operator grouping; the [grouping finding](../../docs/findings/surface-operator-grouping-unspecified.md)
remains unresolved.

`@parse.run(count, kinds, spans, text, index, code, code_count, words,
word_size, entry, begin, rows, capacity, buckets, bucket_count, ends)` returns
`(status, used)`. Status 0 means recognition completed, possibly with no
matches; 1 means the arena exhausted; 2 means invalid scalar configuration or
a reachable malformed instruction. Discard partial output on nonzero status.
`used` counts initialized arena rows. On success, the `count + 1` bytes in
`ends` mark all accepted exclusive endpoints, including an empty prefix.

Interning carries its probe position on a block edge, without per-probe stack
storage. Bucket and endpoint initialization uses checked `memset`; word-byte
counts come from Core layout rather than a fixed host pointer size. Atom,
postfix, and term preparation map grammar instruction addresses directly to
scratch columns, preserving the first matching column.

The caller supplies disjoint writable storage: `capacity` aligned rows of six
`iptr` words, `bucket_count` aligned `iptr` buckets, and `count + 1` endpoint
bytes. Inputs are borrowed and disjoint from these buffers. All sizes and
address calculations must fit the target address space; token tables and the
terminal index must describe a valid view. Buckets must be a nonzero power of
two and at least twice capacity. `begin` may equal count; entry must be below
code_count, which cannot exceed 4096. Buffers can be reused for the next call.

Arena IDs identify work, calls, continuations, and completed spans. Interning
identical records closes nullable cycles; appending records also schedules
work. Calls share results with existing and later continuations. All local
scratch slots are outside loops. The pass has no allocation, recursive parser
calls, mutable globals, or external interaction. Path endpoints are enumerated
from terminal ranges. Ambiguous inputs can still require substantial arena
storage; exhaustion is reported rather than returning an incomplete success.

Each instruction is four little-endian bytes with fields
`(op:3, a:12, b:5, next:12)` from least to most significant. Opcodes are return=0,
keyword=1, exact string=2, category=3, exclusion=4, skip NLs=5, fork=6, call=7.
Text instructions address `words[a:a+b]`. Category values `a < 14` use
the terminal category ID; 14–15 remain invalid. A category instruction with
`a ≥ 16` matches a set of `b` keywords at byte offset `a - 16`: each member
has a one-byte nonzero length followed by that many bytes. The set must have
1–31 members, all in bounds. Every matching keyword endpoint is scheduled,
including different dotted prefixes; a malformed member invalidates output.
Fork visits `a` and `next`; call enters `a` and resumes at `next`.
Return completes the current call. Exclusion advances without consuming when
the token/dotted prefix does not match. Unused fields are ignored.

The production adapter uses the terminal adapter's quoted-query protocol,
where the query names a grammar production. It emits little-endian 64-bit
words: token count, used records, endpoint count, then sorted endpoints.
Unknown productions exit 2; engine failures exit 6; lexical errors exit 1.
The synthetic-graph adapter instead takes code/word byte strings, entry,
begin, capacity, bucket count, comma, and source; it emits engine status,
used records, token count, endpoint count, and sorted endpoints. It runs the
same call twice with reused buffers and requires matching status/count.
Both adapters use the existing input limit, budget and timeout; their observations
declare `Sys`, `Alloc`, and `Oom`. The production adapter also accepts flag
`2` to apply `continue.select` and `continue.copy` before indexing; flags
`0` and `1` retain their physical-token test views.

```sh
make build/lemmy2-parser-quick build/lemmy2-parse-graph-quick
./build/lemmy0-native --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_parser.demand
```

The grammar image has a maintenance-only regeneration path. The exporter
reads `lemmy_grammar()` compiled from the normative demand; the Python script
packs its graph and prints Lemmy source. Neither tool is needed by normal
builds or parsing. To compare the checked-in image with a fresh regeneration:

```sh
make build/grammar-source
./build/grammar-source > build/grammar-source.json
python3 bootstrap/grammar-image.py < build/grammar-source.json > build/grammar-image.lemmy1
cmp bootstrap/lemmy2/grammar.lemmy1 build/grammar-image.lemmy1
```


`continuations.lemmy1` implements `strip_anchors` and
`filter_effective_newlines` before syntactic parsing. It follows the executable
grammar's decoded-token comparisons, including the behavior recorded in the
[string-content finding](../../docs/findings/string-content-controls-line-continuation.md)
and [clause-keyword finding](../../docs/findings/rule3-identifier-collision-and-core-lines.md).
It does not validate delimiter pairing: the normative filter uses two broad
stack classes, with braces restoring newline termination inside parentheses.

`@continue.select(count, kinds, spans, text, stack, selected)` returns the
number of retained tokens. Inputs are immutable successful lexer tables.
The caller supplies `count` stack bytes and `count` aligned `iptr` output
entries, disjoint from each other and the inputs. All sizes and addresses
must fit the target address space. The output is a strictly increasing list
of original token IDs; anchors and suppressed newlines are absent. Empty
input accesses no buffers. Storage can be reused across calls.

The forward pass caches the next non-anchor/non-newline token across each
newline run, so blank and note-only lines do not cause repeated lookahead.
Fixed keyword tables use exact byte keys; all local scratch is outside loops.
The pass takes linear time, makes no recursive calls, allocates no memory,
and performs no external interaction.

`@continue.copy(used, selected, kinds, spans, out_kinds, out_spans)` materializes
that selection into dense tables, preserving all five span fields, including
physical line and decoded-text offset. Each output may exactly alias its
corresponding input, or be disjoint. Otherwise all regions, including the
selection, must be disjoint. The borrowed text buffer remains unchanged.

The [continuation demands](../../lemmyi/check/bootstrap_lemmy2_continuations.demand)
compare selected tokens with the normative filter, covering every leading
and trailing spelling, compound clauses, anchors, physical-line boundaries,
delimiter classes, and long newline runs. Whole-source demands compose the
lexer, effective view, terminal index, and grammar recognizer and compare
all accepted endpoints. These endpoints address the effective view.

The filter adapter emits little-endian 64-bit raw/retained counts followed
by original token IDs. It repeats selection using the same storage; lexical
failure exits 1. Both observations declare `Sys`, `Alloc`, and `Oom` and use
the existing input limit and 100 ms CPU budget. They are test interfaces, not
a compiler CLI.

```sh
make build/lemmy2-continuations-quick build/lemmy2-parser-quick
./build/lemmy0-native --check-demands --demand-file lemmyi/check/bootstrap_lemmy2_continuations.demand
```


`lemmy0-front` calls the same frontend passes as the guarded adapters. Its
C bridge supplies storage, converts effective tokens to the seed's values,
and checks the complete `.core_program` endpoint. Source buffers and parser
scratch are registered for Core bounds checks and released after each call;
parser arena exhaustion grows storage and retries rather than rejecting
valid syntax at a fixed test-adapter limit. Image metadata is initialized
before the seed takes arena marks, so repeated compilation retains it.
The raw-lexer observation still bypasses filtering and recognition.

[`bootstrap_native_frontend.demand`](../../lemmyi/check/bootstrap_native_frontend.demand)
observes the actual compiler frontend, compares token views and grammar
acceptance, retains results across repeated calls, and checks that semantic
validation still rejects incorrect result types. A 4,096-line comment-run
translation is reported against the 100 ms CPU budget; the previous compiler
path exhausted 250 ms. Small workloads target 20 ms. Large
frontend translations remain substantially above that target.

The grammar image generator factors identical alternative prefixes and
packs keyword choices into sets. This shares recognition work without choosing a derivation or
changing the normative production inventory. Normal compilation uses the
checked-in image; regeneration remains a maintenance step.

`core-source.lemmy1` composes the continuation filter, dense line projection,
delimiter and syntax indexes, and Core program assembly. `@source.core` takes
successful raw lexer tables plus an aligned, disjoint caller-owned region of
`69 * (raw_count + 1)` `iptr` words; that size and its byte size must fit the
target address space. The region is reusable between files. Inputs remain
immutable. `@source.table(storage, raw_count + 1, field)` addresses the 20
sections listed beside `@source.offsets`; `field` must be in `0..19`.

The result is `(status, dense_count, item_count, body_count, event_count)`.
Status zero publishes the tables. Nonzero status discards all tables and
returns zero counts: 3 denotes delimiter failure, 4 an invalid projected
view, and 5 invalid Core syntax. Token IDs address the dense view, with
original source/text spans and physical lines retained; the gaps table
records effective newlines. This pass performs no semantic validation or
external calls. Its test stream adapter declares effects through
[`bootstrap_lemmy2_core_source.demand`](../../lemmyi/check/bootstrap_lemmy2_core_source.demand)
and emits the existing program table protocol with a 100 ms CPU budget.

`@source.assemble(kept, capacity, kinds, spans, text, storage)` accepts an
already effective token view. It shares assembly with `@source.core`, using
`69 * capacity` `iptr` words with `capacity >= kept + 1`. Input tables must
be disjoint from sections 4–19; sections 0–3 are untouched. All sizes must
fit the target address space. This lets `lemmy0-tables` retain effective
tokens for the seed AST reader without filtering twice. Its bridge allocates
one source-lifetime region and calls the compiled assembler for syntax acceptance.
Sections 18 and 19 preserve type and initializer tags separately from
architecture scratch tags. The bridge transfers the region to the AST reader,
which converts indexed types bottom-up into the existing validator representation.
Initializer conversion follows Lemmy's child links and literal positions using
a reusable traversal stack; expected types and relocation offsets flow down,
and values flow back up. Layout and literal checks use the existing helpers.
Neither conversion reparses syntax. The
[initializer value demands](../../lemmyi/check/bootstrap_core_init_values.demand)
check exact values, relocation offsets, retained newlines, and storage lifetime.
Dense token IDs remain mapped through dotted-opcode and signed-literal packing.
The region is released when parsing finishes; resulting values belong to the
ordinary value arena. Global and external declarations consume indexed fields;
function headers consume header events. A signature prepass uses these same
values to type literal arguments in forward calls. Top-level AST lists grow
with the source. The [declaration value demands](../../lemmyi/check/bootstrap_core_decl_values.demand)
check names, ABI markers, signatures, metadata, growth, and storage lifetime.
Block headers, instructions, terminators, and architecture definitions likewise
consume indexed rows, events, and expression links. Architecture conversion uses
a reusable traversal stack. The earlier seed readers remain for bootstrapping;
they derive literal types from signatures and instruction annotations without a
fixed local-type cache. The [parameter demand](../../lemmyi/check/bootstrap_core_parameters.demand)
runs against both the seed and indexed readers. Semantic validation remains in
the compiled normative definitions; this is not yet the filesystem compiler.

`data.lemmy1` starts surface syntax construction with complete `type` and `enum`
declarations. It uses the shared grammar recognizer, then builds named
`DataNode` rows: one declaration followed by its fields or variants and optional
record invariant. Generic headers, field type phrases, variant payloads, and
predicates remain token ranges for elaboration. Static-parameter ranges exclude
the newline separating the header from its body. Absent variant payloads and
empty `()` remain distinct; alignment syntax stays in the field type range.
The effective token tables retain the lexer's original source spans.

`@data.parse` borrows a balanced effective view, its delimiter mates and terminal
index, and the parser storage described above. It additionally requires seven
scratch words and one eight-word `DataNode` per token, including the count
sentinel. These writable regions are disjoint and caller owned. It returns
`(status, node_count)`: 0 succeeds, 1/2 preserve parser exhaustion/configuration
failures, 5 rejects syntax, and 6 reports multiple complete member-boundary
choices. Discard nodes on failure. The builder allocates nothing and performs
no external interaction. It does not select expression grouping, resolve names,
or elaborate types.

`@data.prepare(count, rows, used, scratch)` indexes completed field, variant,
term, type, and enum grammar calls once. `@data.build(count, kinds, spans, text,
mates, rows, scratch, begin, end, nodes)` then constructs a selected declaration
without reparsing. It accepts only a complete `type_decl` or `enum_decl` call at
those bounds. Bounds and output spans use the enclosing file's token IDs;
absent-value sentinels remain `count`. The last two scratch columns are reset
for each selected body; the five call-index columns and borrowed inputs remain
unchanged. Output has the same `count+1` row requirement and failure rules as
`@data.parse`, which prepares and queries the whole standalone view.

The [data range demands](../../lemmyi/check/bootstrap_lemmy2_data_ranges.demand)
check selected declarations in mixed files, exact offsets and absent payloads,
body-local invariants, invalid bounds, whole-file rejection, and growth. Their
stream adapter declares `Sys`, `Alloc`, and `Oom`; construction has no external
interaction. Field and variant contents are connected by the declaration graph described below.

The [data syntax demands](../../lemmyi/check/bootstrap_lemmy2_data.demand) observe
the compiled implementation through an effect-declared stream adapter. They
check exact nodes, generic and quantified types, invariants, keyword-shaped
names, malformed declarations, and 256-field storage growth. The adapter uses
the same 100 ms CPU budget as other grammar-based frontend checks; 20 ms remains
the target. Surface definitions, statements, elaboration, evidence checking,
and lowering remain before this becomes a `lemmy2` compiler executable.

`definitions.lemmy1` constructs signatures for complete `.def_decl` and
`.shell_decl` inputs. Named `DefinitionNode` rows retain the declaration name,
static header, ordered parameters and their `mut` flags, return-type term,
contracts, and final body. Static headers, terms, and body interiors remain
ranges in the effective token view; statement construction and elaboration
remain separate work. Dotted definition names and sigiled parameter names
retain their original tokens. Newlines preceding a body do not extend a
return-type or contract range.

`@definition.parse` has the same borrowed input and parser-storage arguments
as `@data.parse`. Its scratch requires `10*(count+1)` aligned words and its
output requires `count+1` eight-word rows, disjoint from each other and all
other writable regions.
It returns `(status, node_count)`, with 0 for success, 1/2 for recognizer
exhaustion/configuration failure, 5 for syntax rejection, and 6 for multiple
complete signature or parameter boundaries. Discard nodes on failure. The
implementation allocates nothing and makes no external calls. A suffix pass
over completed grammar calls preserves quantified parameter types and clause
order without selecting expression grouping.

The [signature demands](../../lemmyi/check/bootstrap_lemmy2_definitions.demand)
check exact nodes, contracts, names, physical line boundaries, malformed input,
and storage beyond small fixed buffers through an effect-declared observer.
The observer has the existing 100 ms CPU budget; 20 ms remains the target.
Explicit effect rows currently expose the recorded
[result-term/row ambiguity](../../docs/findings/definition-effect-row-boundary.md)
and return status 6. The builder does not choose a contract resolution.

`blocks.lemmy1` indexes completed surface `.block` candidates and their
ordered `.shell_stmt` spans. `@block.index` borrows a completed shared-grammar
arena plus the same effective tokens, mates, parents, and terminal index.
It can consume an arena for an enclosing declaration or file without another
grammar run. Candidates may come from speculative grammar paths; a later
constructor selects the blocks belonging to its enclosing syntax. This is
statement sequencing, not an elaborated control-flow tree.

The caller supplies `count+1` aligned `SurfaceBlock` rows (four words),
`SurfaceStatement` rows (two words), and three scratch words per token,
including the sentinel. These writable regions are disjoint from one another
and the borrowed inputs. Block rows are indexed by opening-brace token IDs;
`end=0` denotes absence. Successful rows contain exclusive end, first statement
(or `count`), statement count, and status 0. Statement rows are indexed by
begin token ID and store exclusive end and next statement (or `count`). Only
links reached from a successful block row are meaningful. A status-6 block
has multiple complete lists and no selected statements; status 5 indicates
that a completed candidate could not be decomposed.

The index scans arena rows, completed statement endpoints, and tokens without
recursive calls or allocation. Delimiter parents let every block share one
reverse suffix pass; nested blocks are not rescanned separately. Statements
may contain physical newlines, so only grammar endpoints at the containing
block's depth supply boundaries. Expressions and statement components remain
ranges for later construction and elaboration.

`@block.parse` recognizes a standalone block and builds the same index. It
preserves recognizer statuses 1/2, rejects syntax with 5, and returns 6 for an
ambiguous root. Successful output can include an ambiguous nested candidate.
The [block demands](../../lemmyi/check/bootstrap_lemmy2_blocks.demand) check exact
lists, nested empty/trailing-newline blocks, multiline terms, all statement
families, and flat/deep storage through an effect-declared stream observer.
It retains the 100 ms frontend CPU budget; 20 ms remains the target. The
[statement/body boundary](../../docs/findings/statement-body-newline-boundary.md)
is recorded for the specification owner rather than resolved by this pass.

`statements.lemmy1` constructs named statement components from a completed
shared-grammar arena and the `SurfaceStatement` rows selected by `block.index`.
It handles bindings and optional types, place/pointer assignments, if/else-if,
while/for clauses, handler lists and catch bodies, defer, assertions and their
proof/gate annotations, returns, break/continue, and expression/form statements.
Else-if children are queued by token ID in the same forward pass. Expressions,
patterns, types, proof interiors, and form interiors remain token ranges;
`match` remains an expression awaiting expression construction.

`@stmt.index` borrows the effective tokens, delimiter mates, terminal index,
completed arena, and statement spans. Supply `count+1` `StatementNode` rows
(five words), 12 scratch words per token including the sentinel, and
`8*(count+1)` `StatementPart` rows (three words). Writable regions are aligned,
mutually disjoint, and disjoint from borrowed inputs. Nodes are indexed by
begin token; `end=0` means absent. A successful row stores kind, exclusive end,
status 0, first part index, and part count. Parts store role and half-open
bounds. Status 5 means no complete decomposition; status 6 means several, with
kind/first/parts zero. Only returned parts are meaningful. All token IDs refer
to the effective view; body parts include braces. The index returns the node
and part counts, allocates nothing, and makes no external or recursive calls.

The standalone `@stmt.parse` adapter uses the same parser storage as
`@block.parse`, the statement scratch size above, and separate block/span/node/
part buffers. It returns `(status, node_count, part_count)`. Recognizer statuses
1/2 and root-block statuses 5/6 discard output. A successful block may contain
locally unresolved statements, such as a spelling accepted both as an empty
record expression and a form invocation. Lexical elaboration must resolve that
choice. The [contextual-let partition](../../docs/findings/contextual-let-statement-partition.md)
remains a recorded contract ambiguity.

The [statement demands](../../lemmyi/check/bootstrap_lemmy2_statements.demand)
observe exact components and child bounds through an effect-declared adapter,
including keyword-shaped lvalues, multiline initializers, storage growth, and
unresolved alternatives. The frontend CPU budget remains 100 ms; 20 ms is the
target. [Seed data demands](../../lemmyi/check/bootstrap_seed_data.demand)
cover the comma-separated field/variant syntax needed by the observer's types.

`postfix.lemmy1` constructs an atom followed by ordered field, call, bracket,
alignment, and juxtaposition operations. It retains atom and argument interiors
as effective-token ranges. Brackets do not choose indexing versus static
application; call arguments retain the complete `arg_expr`, including any
contextual `mut`. These are syntax components, not expression grouping,
name resolution, or type checking.

`@postfix.prepare(count, kinds, spans, text, mates, parents, rows, used, scratch)`
borrows a complete grammar arena, including one for an enclosing declaration.
It indexes six grammar-call families and comma-list suffixes. Supply
`11*(count+1)` aligned scratch words, disjoint from the borrowed inputs. A single
reverse pass uses delimiter ownership to build nested list boundaries without
rescanning enclosing lists. Choice counts saturate at two.

After preparation, `@postfix.build(count, kinds, spans, text, mates, rows,
scratch, begin, end, steps, arguments)` constructs exactly `[begin,end)`.
It returns `(status, step_count, argument_count)`: status 0 means unique,
5 means no complete postfix decomposition, and 6 means multiple decompositions.
Both counts are zero on failure; output storage is then unspecified. The caller
supplies `count+1` `PostfixStep` rows (five words) and `count+1`
`PostfixArgument` rows (two words), aligned and disjoint from scratch, each other,
and inputs. Only returned rows are meaningful. Each step records kind, begin,
end, first argument index, and argument count; arguments record begin and end.
Step kinds are atom=1, field=2, call=3, brackets=4, alignment=5, juxtaposition=6.
The first step is the atom; later steps partition the remaining source range.
Only calls and brackets have argument rows. Operation ranges include their
punctuation; argument ranges exclude the enclosing brackets and separator commas.

Prepared storage supports repeated and overlapping root queries without another
grammar run. Construction changes only scratch suffix columns and output rows;
list choices remain reusable. Both entry points have no heap allocation,
external calls, or recursive construction. `@postfix.parse` is the standalone
recognizer wrapper and preserves parser statuses 1/2 before construction.

The [postfix demands](../../lemmyi/check/bootstrap_lemmy2_postfix.demand) check
exact chains and argument bounds, mixed nested syntax, effective newlines,
rejection, and growth with the unchanged 100 ms CPU budget (20 ms target).
The [quantifier argument partition](../../docs/findings/quantifier-argument-partition.md)
is preserved as ambiguity rather than assigned a boundary policy.

### Atom components

`atoms.lemmy1` constructs the parts of a selected `.term_atom`, preserving child
ranges for later expression construction and elaboration. Parameters, match
arms, handlers, and bodies remain whole ranges; a lower expression remains one
whole clause for the lowering pass. Syntactic alternatives with different parts
return ambiguity rather than choose type meaning or operator grouping.

`@atom.prepare(count, rows, used, scratch)` indexes thirteen grammar-call families
in a completed arena, including an enclosing declaration's arena. Supply
`17*(count+1)` aligned scratch words, disjoint from borrowed inputs.
`@atom.build(count, kinds, spans, text, mates, index, rows, scratch, begin, end,
parts)` constructs `[begin,end)` and returns `(status, kind, part_count)`.
Status 0 means unique, 5 absent, and 6 multiple component decompositions. Failure
zeroes kind and count; output storage is then unspecified. Supply `2*(count+1)`
`AtomPart` rows (three words each), aligned and disjoint from scratch and inputs.
Only the returned prefix is meaningful. Each row records role, begin, and end;
ranges are nonempty, ordered, disjoint, and bounded by the selected atom.

| Kind | Meaning |
|---|---|
| 1–9 | Word, SSA name, symbol name, metavariable, symbol literal, integer, float, string, special token |
| 10–15 | Parentheses, typed parentheses, list, angle brackets, array shape, vector shape |
| 16–20 | Aggregate, packed aggregate, named record, record update, refinement |
| 21–24 | Pure quote, semantic quote, address, function-pointer signature |
| 25–28 | Match, with, CPU feature, lower clause |

| Role | Meaning |
|---|---|
| 1–6 | Leaf, record head, element, field name, value, update base |
| 7–11 | Binder, type, predicate, extent, element type |
| 13–17 | Row tail, parameter, result, ABI, body |
| 18–22 | Handler, scrutinee, arm, feature, lower clause |

Role 12 is unused. List elements exclude separators and enclosing delimiters;
whole parameters, arms, handlers, bodies, and lower clauses retain their internal
punctuation. Equal item spans from equivalent derivations count once. For
example, `[4×i8]` currently has both list and array-shaped decompositions;
`packed {}` has packed and named-record decompositions. Both return status 6.

Preparation and construction use no heap allocation, external calls, or recursive
construction. Repeated and overlapping root queries reuse the arena and scratch;
construction changes only scratch suffix columns and output rows.
`@atom.parse` is the standalone recognizer wrapper and preserves parser statuses
1/2 before construction. The [atom demands](../../lemmyi/check/bootstrap_lemmy2_atoms.demand)
observe exact parts, ambiguous and rejected input, and 64-element or 64-level
cases through an effect-declared adapter with the unchanged 100 ms CPU budget
(20 ms target).

The range observation demand selects token bounds from an enclosing `.def_decl`
arena, including non-maximal `cpu.has` feature paths. Its count is the enclosing
source's effective token count. The native test adapter accepts a header
`"production" begin end,` before source; `"term_atom" 0 0,` selects the complete
standalone atom. The range adapter declares the same `Sys/Alloc/Oom` effects.

### Term components

`terms.lemmy1` constructs immediate `.term` clauses: prefixes, `let`, `if`,
lambda parameters and body, quantifier binders and body, signatures, postfix
expressions, and operator/ternary suffixes. Child spans remain opaque. This is
neither a complete expression tree nor a choice of semantic operator grouping;
`a+b*c` retains `a`, `+`, and `b*c` as grammar components.

`@term.prepare(count, rows, used, scratch)` indexes seven grammar-call families
from the immutable completed arena. Supply `11*(count+1)` aligned words of
scratch. Columns 0–6 hold grammar calls, 7–9 hold list suffix choices, and 10
holds resource-operator endpoints. Preparation initializes all columns.

`@term.build(count, kinds, spans, text, mates, index, rows, scratch, begin, end,
parts)` returns `(status, kind, part_count)` for `[begin,end)`. Status 0 means
unique component boundaries, 5 absent, and 6 multiple. Failure zeroes kind and
count; output is then unspecified. Supply `count+1` aligned `TermPart` rows
(three words each), disjoint from scratch and borrowed inputs. Only the returned
prefix is meaningful. Each row contains role, begin, and end; ranges are
nonempty, ordered, disjoint, and inside the selected term.

| Kind | Meaning |
|---|---|
| 1–4 | Postfix, binding, conditional, lambda |
| 5–9 | Forall, exists, signature, operator, ternary |

| Role | Meaning |
|---|---|
| 1–5 | Prefix, postfix, pattern, type, value |
| 6–10 | Body, condition, then branch, else branch, parameter |
| 11–14 | Binders, signature, operator, right operand |

Whole parameter, binder, signature, and resource-operator spans retain their
internal syntax for later binding and elaboration. Distinct points-to modifier
boundaries return 6; see the [finding](../../docs/findings/resource-operator-component-boundaries.md).
Equivalent grammar derivations with the same component boundaries count once.
Construction uses caller-owned arrays, no external calls or heap allocation,
and no recursive construction. Repeated and overlapping queries reuse scratch
without changing its grammar-call columns or the borrowed arena.

`@term.parse` recognizes a standalone term, preserving parser statuses 1/2,
then prepares and constructs its components. The [term demands](../../lemmyi/check/bootstrap_lemmy2_terms.demand)
check exact clauses, rejection, ambiguity, enclosing-definition queries, and
64-element or 64-level growth with the existing 100 ms CPU budget (20 ms target).
The effect-declared observation adapter accepts `"production" begin end,` before
source; `"term" 0 0,` selects a whole standalone term. Range observations use
an enclosing `.def_decl` arena and return the enclosing effective token count.

### Expression syntax graph

`expressions.lemmy1` connects term, postfix, and atom components through an
iterative node queue. Node IDs and edge offsets refer to caller-owned arrays;
construction makes no external calls, heap allocations, or recursive calls.
This is syntax assembly. It does not assign semantic operator grouping, bind
names, elaborate types, or lower code. Patterns, parameters, quantified binders,
signatures, handlers, block bodies, and resource/lowering clauses retain
explicit opaque edges for those later passes.

`@expression.prepare(count, kinds, spans, text, mates, parents, rows, used,
term_scratch, postfix_scratch, atom_scratch)` prepares the existing component
indexes once for a completed grammar arena. Scratch requires respectively
11, 11, and 17 words per effective token including the sentinel.

`@expression.build(count, kinds, spans, text, mates, rows, index, term_scratch,
postfix_scratch, atom_scratch, components, steps, arguments, begin, end, nodes,
node_capacity, parts, part_capacity)` builds the selected completed `.term`.
Temporary components need `2*(count+1)` three-word rows; temporary steps and
arguments need `count+1` rows of five and two words respectively. All writable
buffers must be aligned, mutually disjoint, and disjoint from borrowed inputs.
Repeated and overlapping root queries reuse the prepared scratch and arena;
each result starts at node ID 0 and edge offset 0.

The result is `(status, node_count, part_count)`: 0 constructed, 1 output
capacity exhausted, 5 absent, 6 ambiguous root term. Failure returns zero
counts and invalidates all output. Status 0 permits locally unresolved
status-6 descendants: their kind, first edge, and edge count are zero. For
example, `[4×i8]` constructs term/postfix nodes and an unresolved atom node.
It does not claim that the expression is uniquely parsed or elaborated.

`ExpressionNode` has seven words: family, kind, begin, end, status, first edge,
edge count. `ExpressionPart` has four: role, begin, end, child. A child of zero
is opaque; otherwise it is the child node ID plus one. Every non-root node
has exactly one incoming edge. Child IDs increase in breadth-first insertion
order and exceed their parent's ID. Child and edge spans agree; edges within
each resolved node are ordered, nonempty, disjoint, and bounded by its span.

| Family | Kinds and edge roles |
|---|---|
| 1 term | Existing term kinds and roles |
| 2 postfix | Kind 1 chain; roles are existing postfix step kinds |
| 3 atom | Existing atom kinds and roles |
| 4 step | Kinds 2 field, 3 call, 4 brackets, 5 alignment; roles 1 field name, 2 argument, 3 alignment integer |
| 5 argument | Kinds 1 plain, 2 mut; role 1 value |
| 6 juxtaposition | Kinds 1 leaf, 2 pure quote, 3 semantic quote; roles 1 leaf, 2 body |
| 7 aggregate element | Kinds 1 plain, 2 aligned; roles 1 value, 2 alignment attribute |
| 16 match arm | Kind 1 arm; roles 1 pattern, 2 body (term or block) |
| 17 pattern | Kinds 1 path, 2 integer, 3 negative integer, 4 string, 5 symbol, 6 SSA, 7 tuple, 8 list, 9 constructor, 10 cons; roles 1 name, 2 literal, 3 element |

Call arguments check both optional-`mut` derivations; aggregate elements check
both term-level and field-level alignment boundaries. The
[mut finding](../../docs/findings/contextual-mut-call-argument.md) and
[alignment finding](../../docs/findings/aggregate-field-alignment-boundary.md)
record the unresolved contract choices. Juxtaposition leaves are constructed
from their own grammar production, which need not create `.term_atom` calls
for the same span. Quoted juxtaposition arguments link to their inner terms.

`match-arms.lemmy1` connects each match arm to its ordered alternative-pattern
spans and body. Completed grammar calls determine the boundaries; reusable
term scratch counts complete alternatives before edges are written. Arm lists
and postfix suffixes visit their own nesting level, skipping balanced-group
interiors; an arm scans only its pattern prefix before querying its body. Distinct
pattern lists or a body accepted as both block and term leave only that arm
unresolved, preserving its siblings. See the
[body ambiguity finding](../../docs/findings/match-arm-body-ambiguity.md).
Caller workspace sizes are unchanged. Preparation fills all three component
indexes in one arena pass using three fixed 4 KiB dispatch tables. The graph
queue reuses its control slots across nodes; failed operator lookahead skips
scratch clearing. Construction adds no heap allocation, external interaction,
or recursive calls. The [match-arm demands](../../lemmyi/check/bootstrap_lemmy2_match_arms.demand)
cover pattern punctuation, nested matches, term/block bodies, ambiguity,
selected roots, capacity limits, file rebasing, and growth, including the
96–256-level regression with the 500 ms CPU budget.

`pattern-graph.lemmy1` connects patterns in match arms and both expression
and statement `let` bindings. Constructor arguments, tuple/list elements, and
cons atoms use the same breadth-first queue. Only the current nesting level
is scanned; balanced interiors are skipped. Names and literals keep their
source spans, including constructor paths and negative signs. Empty groups
and unary tuple syntax remain explicit. Cons is an ordered list of atoms;
association, name binding (including `_`, `true`, and `false`), and match
exhaustiveness remain elaboration work. This uses no additional caller
workspace, heap allocation, recursion, or external interaction. The
[pattern graph demands](../../lemmyi/check/bootstrap_lemmy2_pattern_graphs.demand)
cover nested shapes, literal punctuation, both `let` forms, and growth.

The [expression demands](../../lemmyi/check/bootstrap_lemmy2_expressions.demand)
observe exact graphs, links, opaque/unresolved components, selected roots,
exact/exhausted output capacities, and 64-item/level growth. Adapters declare
`Sys/Alloc/Oom`. The expression-graph adapter has a 500 ms CPU budget and
900 ms wall timeout; 20 ms remains the target. Its depth-256 nested-match
fixture currently takes about 100 ms. The native
observer header is `"production" begin end node_limit part_limit,`; `0 0`
selects the whole term, and limits of `99999999` use its full allocation.
The test adapter allocates eight nodes and sixteen edges per token including
the sentinel, clamping explicit limits to those allocations. The library
checks supplied capacities directly and does not depend on that allowance.

### Selected surface-body graph

`@body.prepare` and `@body.build` in `expressions.lemmy1` connect selected
blocks, statements, and expressions through the same iterative queue. They
borrow one completed grammar arena, including one for an enclosing definition;
no child reparses its source. Only statement lists reached from the requested
body become graph edges. Speculative block candidates inside proofs and form
syntax are not traversed.

Prepare with `(count, kinds, spans, text, mates, parents, index, rows, used,
term_scratch, postfix_scratch, atom_scratch, scratch, blocks, statement_spans,
statement_nodes, statement_parts)`. The first three scratch regions have the
expression sizes above. The additional scratch has `12*(count+1)` words and
is reused sequentially by the block and statement indexes. Supply `count+1`
block, statement-span, and statement-node rows, and `8*(count+1)` statement-part
rows, with their existing four-, two-, five-, and three-word layouts.

Build with `(count, kinds, spans, text, mates, rows, index, term_scratch,
postfix_scratch, atom_scratch, components, steps, arguments, blocks,
statement_spans, statement_nodes, statement_parts, begin, end, nodes,
node_capacity, parts, part_capacity)`. Bounds include the block's braces.
Temporary and output storage has the expression sizes and disjointness rules;
prepared block/statement indexes remain immutable across queries. Construction
uses no heap allocation, external interaction, or recursive calls.

Families 1–7 retain the expression representation. Family 8 is a block, kind 1
(`list`), with role-1 (`statement`) edges. Family 9 is a statement and retains
its component kind/role tags. Type, value, condition, invariant, decreases,
iterable, predicate, and expression parts point to term nodes. Body and catch
parts point to blocks; `otherwise` points to a block or an else-if statement.
A store's pointer points to a postfix node. A `let` binder points to a pattern
node. Assignment places, other binders, handlers, proofs, gates, and forms
remain opaque. A `with` expression's body
points to a block in body queries; standalone expression queries retain their
previous opaque body edge. Match arms likewise connect uniquely selected block
bodies; standalone expression graphs keep those block edges opaque.

Return statuses and output invalidation follow `@expression.build`. An
ambiguous root returns 6 with zero counts; an ambiguous descendant remains a
status-6 node without selected children. This is still syntax construction,
not binding, effect checking, or elaboration.

The [body graph demands](../../lemmyi/check/bootstrap_lemmy2_surface_bodies.demand)
cover exact links, nested control flow and with expressions, opaque proof
interiors, local ambiguity, enclosing-definition queries, capacity exhaustion,
and flat/deep growth through effect-declared observers. The existing 100 ms
frontend CPU budget remains unchanged; 20 ms remains the target.

### Declaration graphs

`@definition.prepare(count, rows, used, scratch)` indexes completed grammar
calls once. `@definition.build(count, kinds, spans, text, mates, index, rows,
scratch, begin, end, nodes)` constructs a selected `.def_decl` or `.shell_decl`
range without reparsing. Scratch has ten words per token including the
sentinel; output nodes retain their eight-word layout. Prepared call columns
remain immutable; query-local suffix columns are reset within the selected
header. Repeated queries can therefore share a whole-file arena. The existing
standalone `@definition.parse` now delegates to these constructors.

`@declaration.prepare` extends `@body.prepare` with a final
`definition_scratch, data_scratch` pair. `@declaration.build` extends
`@body.build` with `definition_scratch, definition_nodes, data_scratch`
immediately before `begin, end`. Data scratch has seven words per token plus
sentinel. The temporary `definition_nodes` buffer has `count+1` eight-word
rows and is reused for data-declaration components. All other
storage sizes, disjointness rules, capacities, and failure statuses are those
of the body graph. No construction call allocates, interacts externally,
recurses, or reparses children.

The graph adds family 10 (`declaration`) and family 11 (`parameter`).
Declaration kinds are definition=1, opaque_definition=2, shell=3, and
total_shell=4. Its ordered roles are name=1, statics=2, parameter=3, result=4,
effects=5, requires=6, ensures=7, decreases=8, and body=9. Empty static headers
have no edge. Names, static binders, and effect rows remain opaque. Parameter
edges point to family 11, result/contract edges to terms, and body edges to
selected blocks. Parameter kinds are plain=1 and mutable=2, with name=1
(opaque) and type=2 (term) roles. A plain parameter named `mut` stays plain.

Root signature ambiguity still returns 6 and invalidates the graph; local
expression/statement/block ambiguity remains an unresolved descendant. The
existing effect-row boundary finding is not resolved by this constructor.
These graphs do not yet bind names or check types, effects, or evidence.

The [declaration graph demands](../../lemmyi/check/bootstrap_lemmy2_declaration_graph.demand)
check exact connections, flags, opaque headers, contextual binders, newline
boundaries, ambiguity, selected declarations from mixed files, rejected ranges,
capacity exhaustion, and parameter/body growth. External observations declare
`Sys`, `Alloc`, and `Oom`; the 100 ms CPU budget is unchanged, with 20 ms the target.

The same API now constructs selected `type_decl` and `enum_decl` ranges.
Declaration kinds record=5, packed_record=6, enumeration=7 add ordered roles
field=10, variant=11, invariant=12. Static headers remain opaque. Invariant
edges point to terms; field and variant edges point to these additional families:

| Family | Kinds | Ordered roles and child families |
|---|---|---|
| 12 field | named=1 | name=1 opaque; type=2 aggregate_element |
| 13 variant | bare=1, payload=2 | name=1 opaque; payload=2 payload; invariant=3 term |
| 14 payload | list=1 | element=1 payload_item |
| 15 payload_item | value=1, parameter=2 | value=1 term; parameter=2 parameter |

Payload nodes include parentheses, so `A()` retains an empty list while `A`
has no payload edge. Payload items use the grammar's union of `term` and
`pure_param`, deduplicating identical endpoints before counting complete lists.
Multiple partitions leave the payload unresolved; field-alignment ambiguity
leaves an unresolved aggregate-element child. Neither discards the unambiguous
surrounding declaration. Ambiguous member lists still invalidate the root.
The existing quantifier-comma and field-alignment findings describe these cases.

The [data graph demands](../../lemmyi/check/bootstrap_lemmy2_data_graph.demand)
observe exact nodes, payload presence, contextual and sigiled binders,
invariants, local and root ambiguity, mixed-file ranges, capacity boundaries,
and growth. These are syntax graphs; names, types, effects and evidence still
require elaboration.

### File item index

`files.lemmy1` enumerates top-level item spans from one completed `.lemmy_file`
arena. It retains all matching grammar productions for each span, including
surface/Core and MVS/SSA overlaps. These alternatives do not duplicate items.
Different complete partitions return status 6; the index assigns no production
priority or meaning to names, types, effects, or forms. Item interiors remain
opaque and can be passed to the selected declaration constructors.

`@file.index(count, kinds, rows, used, calls, suffix, items, capacity)` borrows
the effective token kinds and an arena from a successful `@parse.run` with
the shared grammar image. Its root must be `.lemmy_file` at token 0 and reach
`count`; another root or an incomplete file returns 5. Supply `26*(count+1)` aligned
words for `calls`, `count+1` four-word `FileSuffix` rows, and `capacity`
three-word `FileItem` rows. Writable regions must be mutually disjoint and
disjoint from inputs; all regions and size products must fit the target address
space. The pass uses a fixed 4096-byte local instruction dispatch
map and no heap allocation, recursive calls, external interaction, or reparsing.
Repeated calls reset scratch and leave the borrowed arena unchanged.

The result is `(status, item_count)`: 0 succeeds, 1 exhausts output capacity,
5 means no complete file, and 6 means ambiguous item boundaries. Failure
returns zero count and invalidates output. Empty files succeed with zero output
capacity. Only the returned prefix of `items` is meaningful; rows contain
`begin`, `end`, and a nonzero `productions` bitset. Ranges exclude inter-item
newlines and use absolute effective-token IDs. Bit positions 0–25 follow the
alternatives of `.lemmy_file` in `lemmyi/grammar.demand`, in declaration order;
they are syntax alternatives, not elaborated declaration kinds.

The [file demands](../../lemmyi/check/bootstrap_lemmy2_files.demand) observe
item spans and named production lists through an adapter declaring
`Sys`, `Alloc`, and `Oom`. Its header is `"production" item_limit,` before
source; `99999999` uses its full allocation. The production must be
`lemmy_file`. The 100 ms CPU budget remains unchanged; 20 ms is the target.

## File syntax forests

`file-graphs.lemmy1` connects indexed file items to declaration graphs from the
same prepared parser arena. A singleton `type_decl`, `enum_decl`, `def_decl`, or
`shell_decl` gets a graph; other items retain their spans and production sets
with no root. This includes overlapping productions: the pass selects no
precedence policy. An ambiguous declaration root becomes one status-6 node,
so its siblings remain available. Local ambiguities keep their existing nodes.
This is syntax construction, before binding, typing, or effect elaboration.

`@file.graph(arena, used, calls, suffix, items, roots, item_capacity,
 nodes, node_capacity, parts, part_capacity)` returns
`(status, item_count, node_count, part_count)`. `FileGraphArena` holds the token
count and pointers required by `@declaration.build`; run `@declaration.prepare`
once on that arena first. Supply the scratch and temporary storage documented
for the declaration builder, plus the `@file.index` scratch, `item_capacity`
`FileItem` rows, and `item_capacity` words for roots. Nodes and parts use the
existing `ExpressionNode` and `ExpressionPart` layouts. All regions must be
disjoint, aligned, and addressable, including their size products.

Roots are zero for opaque items, otherwise node ID plus one. Each supported
item occupies a contiguous graph in source order; nodes within that graph
remain breadth-first. Token spans are absolute. Edges and roots use IDs into
the shared arrays, and every node has exactly one incoming edge or item root.
Constructors write directly into the unused output suffix; the pass rebases
edge offsets and child IDs in place without copying, allocation, recursive
traversal, external interaction, or reparsing. Prepared parser rows and token
inputs remain unchanged; temporary/query scratch is reusable.

Status 0 succeeds; 1 exhausts output capacity; 5 means no complete file;
6 propagates ambiguous file boundaries. Any failure returns three zero counts
and invalidates output. Empty or entirely opaque files need no graph capacity.
An unresolved declaration needs one node and no parts. Only returned prefixes
are valid; failed queries may have overwritten output and scratch.

The [forest demands](../../lemmyi/check/bootstrap_lemmy2_file_graphs.demand)
observe actual compiled output through an adapter declaring `Sys`, `Alloc`,
and `Oom`. Its header is `"lemmy_file" item_limit node_limit part_limit,`;
`99999999` selects the adapter's full allocation. The adapter parses once and
prepares once. Its 100 ms CPU budget is unchanged; 20 ms remains the
iteration target.

## Executable value shells

`shells.lemmy1`, `shell-values.lemmy1`, `shell-operators.lemmy1`,
`shell-types.lemmy1`, `shell-literals.lemmy1`, `shell-select.lemmy1`,
`shell-casts.lemmy1`, `shell-control.lemmy1`, `shell-records.lemmy1`, and
`shell-assignment.lemmy1`, and `shell-enums.lemmy1` lower
a file syntax forest to Core functions for integer, fixed-record and enum shells.
Supported scalar types are `i1`, `i8`, `i16`, `i32`, `i64`, `i128`, and `iptr`. Parameters are immutable register
values. `let` and `var` copy a value; plain assignment replaces a mutable
local's value. Function fallthrough is rejected; returning paths use an explicit
`return` of the declared result type. Parenthesized names, types, call expressions
and callees work.

Nonempty `type R { x:i32, tag:i8 }` and `packed type` declarations support
scalar fields, payload-free enums and other finite records. Records retain nominal identity even
when layouts match.
`R{tag:=255,x:=42}` checks each field exactly once and emits `insertvalue`
operations using declaration-order field indices. The accepted effect-free
field expressions are evaluated left to right as written per
[§5.1](../../docs/spec/05-proofs-and-evidence.md#51-the-pure-stratum-and-surface-proof-syntax).
`r.x`, nested paths such as `r.child.value`, constructor projections, and
explicitly grouped call projections such as
`(@make()).x` emit `extractvalue`. Copies, whole-record assignments, parameters,
returns, and mutable control-flow parameters preserve value semantics. Record
declarations may follow their uses in signatures. Scalar operators, conversions,
and `select` remain scalar-only. Empty, recursive, generic, heap-backed,
field-aligned, or invariant-bearing records and mixed ungrouped call/index paths
remain unsupported. A constructor
name shadowed by a local is also unsupported.

Closed, nonempty `enum` declarations with payload-free variants lower to
nominal values represented by `i32` tags. `E.A` constructs a bare variant;
`E.B()` constructs a variant declared with empty parentheses. Unqualified
constructors work when their names identify one declaration. Local value names
remain lexical, and a local receiver such as `E.field` is a normal projection.
Enums pass through parameters, calls, returns, record fields, snapshots,
assignments, conditional values and loop block parameters. Equal tags do not
make different enums or integers interchangeable.

`shell-enums.lemmy1` resolves constructor patterns and checks coverage of every
variant, or accepts a final capture/wildcard. Unique unqualified constructor
patterns resolve as tests; ambiguous names reject. Duplicate alternatives do not
increase coverage. Constructor names never silently become catch-all captures
or irrefutable let binders. Each match resets and completes its coverage check
before visiting its bodies; declaration-owned metadata uses existing syntax
rows. No additional workspace, allocation, or external interaction is needed.
The [enum-value demands](../../lemmyi/check/bootstrap_lemmy2_enum_values.demand)
execute constructors, dispatch, scopes, records and loops and check nominal
errors, capacity, laziness, totality and both target widths. Payload-carrying,
empty, generic and invariant-bearing enums remain unsupported, as do enum
operators and ambiguous unqualified constructors.

Functional updates (`{r with value := e}`) derive a new record of the base's
exact nominal type. Unmentioned fields and earlier copies retain their values.
The base and replacement expressions are each evaluated once in source order;
field names do not bind variables inside replacement expressions. Updates can be
nested, projected, passed to calls, returned, or assigned across control flow.
The base resolves before replacement-field type constraints are collected, using
the existing expression continuation rows. Repeated field names are rejected per
[§5.1](../../docs/spec/05-proofs-and-evidence.md#51-the-pure-stratum-and-surface-proof-syntax).

Assignments accept a mutable local or a named path (`r.child.value = e`),
including replacement of a whole nested record. The pass extracts the path and
rebuilds its containing records with `insertvalue`, replacing the root binding's
SSA identity;
other fields and earlier copies remain unchanged. Scalar `+=`, `-=`, and `*=`
use wrapping arithmetic on both locals and fields. The destination supplies
literal widths, and the RHS is evaluated once before replacement. Its calls
remain part of the totality walk. Parameters and `let` bindings are immutable;
unknown fields, indexed paths, aggregate compound operations, and
incompatible types reject without exposing output. Each record declaration
provides one path frame in its existing value row; acyclic layouts ensure that
a path never needs two frames for the same nominal type. These frames are
separate from expression, control-flow, and layout-printing continuations.
No heap storage or additional scratch capacity is needed.

Typed scalar operands support wrapping `+`, `-`, `*`, bitwise `&`, `|`, `^`,
masked shifts `<<m`, `>>um`, `>>sm`, and comparisons `==`, `≠`, `<u`, `≤u`,
`>u`, `≥u`, `<s`, `≤s`, `>s`, `≥s`. Both operands must have the same scalar
type; comparisons produce `i1`, while other operators preserve that type.
Operands evaluate left to right and may contain calls. A single operator or
explicitly grouped nesting such as `(a - b) * (c + a)` is supported; ungrouped
chains remain rejected pending the recorded operator-grouping decision.
Unary `-` and `~` preserve the operand type; `!` requires and returns `i1`.
One prefix or explicitly grouped prefixes work; ungrouped repeated prefixes
and prefix/binary combinations remain unsupported. The operator table stores
readable spellings and their Core expansions.

Scalar `c ? a : b` emits Core `select`: the condition is `i1`, and both
alternatives have the same exact scalar type as the result. All three operands
are evaluated before selection. Operator alternatives require parentheses;
ungrouped ternary precedence remains undecided. Parenthesized ternaries that
also admit a [typed-term parse](../../docs/findings/parenthesized-ternary-typed-term.md)
return status 6. Unambiguous groups and call arguments can contain selections.
Type constraints flow between both alternatives and the result, independently
of the condition. Calls in either alternative remain part of the totality walk.

Value-producing `if c then a else b` uses separate Core blocks and a result
block parameter. Only the selected alternative executes. Both alternatives
are type-checked and must share the result's exact scalar or nominal record
type; the condition is `i1`. Nested conditionals work in conditions, calls,
operators, record fields, assignments, and returns. Their labels occupy a
separate namespace from statement branches and loops. The existing two-phase
expression walk solves constraints before emitting each branch, using the
same caller-owned rows; no additional scratch storage, recursive calls, heap
allocation, or external interaction is introduced. Calls in both alternatives
remain visible to totality checking, including constant conditions. The
[conditional-value demands](../../lemmyi/check/bootstrap_lemmy2_conditional_values.demand)
cover laziness, widths, nested results, control flow, errors, capacity, and growth.

Value-producing `match` evaluates its scrutinee once and lowers each arm to
its own Core block, joining exact scalar or nominal record result types.
Supported tests are boolean and integer literals (including negative spellings
and unary groups); negative patterns must fit Core's signed literal range
(`i1` permits only negative zero). `|` alternatives share one body. Coverage requires both
boolean values, every variant of a closed enum, or a final single wildcard/capture pattern. Captures are
immutable scrutinee snapshots scoped to their arm; nested captures shadow and
restore outer names. The match expression's unused control component holds
its lexical scope. Captures need no binding slots, and the existing node-count
value-row contract is unchanged. All arm bodies remain type-checked and visible to totality checking.
Payload constructor/aggregate patterns and block arm execution remain unsupported;
[ambiguous arm bodies](../../docs/findings/match-arm-body-ambiguity.md) retain
status 6. [Match-value demands](../../lemmyi/check/bootstrap_lemmy2_match_values.demand)
exercise dispatch, captures, lazy calls, records, loop interaction, and capacity.

Value-producing `let pattern [: Type] = initializer` followed by a newline
and a body evaluates the initializer once, then returns the body's value.
Single names, wildcards, and their unary groups are supported. The initializer
sees the outer scope; the new immutable binding exists only in the body.
Nested lets and matches share lexical scope rows, including shadowing and
restoration. An annotation constrains the initializer independently of the
result; uses in the body may also determine its type. Discarded initializers
still execute and participate in type and totality checks.
`shell-scopes.lemmy1` stores these scopes in existing syntax rows, without
additional binding slots, allocation, or recursive traversal. The
[let-value demands](../../lemmyi/check/bootstrap_lemmy2_let_values.demand)
check evaluation counts, exact types, records, scope, control flow, and capacity.
Refutable and decomposing let patterns remain unsupported.

Explicit `zext(e, T)`, `sext(e, T)`, `trunc(e, T)`, and integer `bitcast(e, T)`
keep the source type independent of the destination. Extension requires a
strictly wider destination; truncation requires a strictly narrower one.
Bitcasts require equal widths and exclude `i1`. Target-dependent widths use
`pointer_bits`. The source can contain calls, operators, selections, or nested
conversions; the destination is a scalar type, not an evaluated operand.
A source whose width is not determined by its own context remains unsupported,
as does invoking a conversion name shadowed by a local binding.

Structured `if` / `else` / `else if` branches lower to Core `br` and `jmp`.
The condition must be `i1`; only the chosen arm executes. Live mutable locals
travel through block parameters, while immutable copies keep their original
SSA values. A block's locals leave scope at its end, so sibling branches can
reuse a name with different types. Shadowing a still-live name remains
unsupported. Arms may return early; every path must eventually return.
Statements after an unconditional return or an if whose arms both return remain
unsupported. Both arms are checked even for constant conditions, and their
calls participate in the totality walk.

Ordinary `while` loops lower to a header, body, and exit with mutable block
parameters. The `i1` condition is evaluated at the header on every iteration.
`break` and `continue` target the nearest enclosing loop, discarding inner
locals on the transfer edge. Bodies can return early, and their locals leave
scope at the end of each iteration. Statements following an unconditional
transfer remain unsupported. Invariants and decreases clauses require proof
elaboration and are rejected; even constant-false bodies are checked.

Integer literals get their width from the declared return type, a local type
annotation, an assignment destination, a call parameter, or a typed operand in
the same expression. Type equalities are collected before emission, so the
source of the type may follow the literal. Comparisons connect operand types
without imposing their `i1` result type on those operands. Literal-only
comparisons and unannotated literal-only locals remain unsupported when no
unique scalar type is supplied. `true` and `false` require an `i1` context.
Decimal and lowercase `0x` hexadecimal literals are accepted; a hexadecimal
prefix must be followed by a hex digit. The broader token spellings covered by
the recorded prose/lexer disagreement remain unsupported in elaboration.
A fixed four-limb check rejects positive
integer tokens outside their scalar range before emission; unary negation is
the specified wrapping subtraction from zero.

Direct calls resolve executable names across the whole file, including forward
references. Arguments evaluate left to right, including nested calls, and must
match the callee's parameter types and arity. Generated register names do not
depend on source names. Call results remain independent snapshots when copied
or assigned. Calls whose results are unused still execute. Ordinary recursion
and loops are accepted; a `total` shell requires a loop-free, acyclic
transitive call graph until termination proofs are supported. This includes
unannotated callees and unused call results. Unrelated recursive or looping
components do not prevent a total shell from lowering.

`@shell.file(kinds, spans, text, roots, item_count, nodes, node_count, parts,
 bindings, binding_capacity, bytes, byte_capacity, values, value_capacity,
 module, module_capacity, pointer_bits)` consumes a successful `@file.graph` result and
its effective tokens. `pointer_bits` must be 32 or 64 and determines `iptr`
literal bounds; it describes the output target, independently of the compiler
host. Supply disjoint, addressable arrays of `ShellBinding`,
output bytes, `ShellValue`, and `ShellItem` with the stated capacities,
also disjoint from the inputs. Value capacity must cover `node_count`; module
capacity must cover `item_count`. Both are checked before accessing scratch.
The binding prefix is reused between functions; each local records its name,
type, current SSA identity, and mutability. Copies retain their old identity
when the source variable changes. Local and module lookup compare exact decoded
name bytes and are linear in their respective table sizes.

Each expression row holds a typed SSA result, a parent/cursor continuation,
a type-equivalence parent, and a separate `ShellControl` continuation for
block/if/while nodes. Type representatives use path compression.
Nested expressions and statement blocks use these rows as explicit stacks
during constraint collection and emission. Block frames retain the incoming
binding count; leaving a scope drops its binding suffix. Module rows hold declaration kinds, names, result types, and the totality
walk's parent/cursor state. Record field nodes cache their checked nominal types.
An iterative three-color
walk rejects recursive layouts, including unused declarations. Layout printing
uses record module rows as a stack and stops when output capacity is exhausted;
repeated child types expand independently. Function traversal uses separate rows.
No additional scratch capacity is required for nested records. The result is
`(status, length)`: 0 exposes exactly `length` bytes; 1 means capacity exhaustion,
6 an unresolved syntax graph, and 7 unsupported or ill-typed input. Every
failure returns length zero; scratch and output may have been overwritten.
Empty files need no capacity. No heap allocation, external interaction,
recursive traversal, mutable globals, or reparsing occur in the lowering pass.
Duplicate executable names are rejected; locals cannot leak between functions.

This is a partial lowering pass, not a compiler entry point. Files must consist
entirely of supported shells, record declarations and enums, with unique simultaneously
live parameter/local variable names,
omitted effect rows (the specified `/ {}` default), and no static parameters or
contracts. Literal binding patterns, wildcard statement bindings, other non-scalar literals,
division/remainder, unmasked shifts, floating operations, implicit conversions,
`for` loops, heap values, mutable parameters/arguments, indirect calls, shadowing,
and evidence elaboration remain unsupported. Explicit effect rows currently
encounter the existing signature-partition ambiguity; contextual `mut` arguments
retain their recorded parse ambiguity as well. None of these constructs
is silently erased. Export/entry-point policy is not invented here: the demands
invoke the emitted symbols from explicit Core test wrappers.

The [expression demands](../../lemmyi/check/bootstrap_lemmy2_shells.demand),
[branch demands](../../lemmyi/check/bootstrap_lemmy2_branches.demand),
[loop demands](../../lemmyi/check/bootstrap_lemmy2_loops.demand),
[record demands](../../lemmyi/check/bootstrap_lemmy2_records.demand),
[assignment demands](../../lemmyi/check/bootstrap_lemmy2_assignments.demand),
[update demands](../../lemmyi/check/bootstrap_lemmy2_updates.demand),
[nested-record demands](../../lemmyi/check/bootstrap_lemmy2_nested_records.demand), and
[path-assignment demands](../../lemmyi/check/bootstrap_lemmy2_path_assignments.demand) declare
`Sys`, `Alloc`, and `Oom` for their host observations and execute the
emitted Core. `build/lemmy2-shells-quick` shares the file-arena adapter and accepts
`byte_limit binding_limit value_limit function_limit pointer_bits, "lemmy_file" item_limit node_limit part_limit,`
before source. `function_limit` now bounds module rows, including records.
The existing demand observers use a 64-bit target;
`@lower_shells_target_lemmy2` selects the target width explicitly. `99999999`
requests full allocation for capacity fields; the stream's
1 MiB input bound and 100 ms CPU budget apply. The target remains
20 ms. This byte-stream executable is a test adapter, not `lemmyc`.

## Filesystem Stage-2 Driver (`build/lemmy2`) and Stage-3 Compiler (`build/lemmyk1`, `build/lemmyc1`)

`bl-rt.lemmy1`, `bl-parse.lemmy1`, `bl-lower.lemmy1`, `kernel.lemmy1`,
`io.lemmy1`, and `driver.lemmy1` assemble the filesystem-facing `build/lemmy2`
CLI (`make lemmy2` / `make build/lemmy2`) built with `-DLEM_FS`
(`bootstrap/lemmy0_fs.h`, a portable ISO C99 `stdio.h` descriptor table
accepting `flags ∈ {0, 1, 2}` for `"rb"`/`"wb"`/`"ab"` with `mode == 0`;
default oracle mode and `-DLEM_STDIO` are unchanged). `build/lemmy2` accepts
input paths, `-o <file>`, `--ptr-width=32|64`, `--ptr32`,
`--target=x86_64|aarch64|spirv|wgsl`, `--emit-core`, `--check-demands`,
`--no-auto-main`, repeatable `--verify-evidence <file>`, `--proved-only`, and
`--`. It expands top-level DAG `include "rel/path"` directives once per
normalized path (rejecting cycles), verifies LMEV v1 CIC/Fuzz evidence artifacts
through its embedded `kernel.lemmy1` checker, lowers Bootstrap-Lemmy programs
(rejecting user `form` declarations) via `@bl.compile_program`, keeps all stack
slots outside loops, grows buffers dynamically without a 1 MiB input cap, and
writes output only after lowering succeeds. `lemmy0`'s emitted C99 function
table (`c99_fns`) grows dynamically, `lemmy0_native_emit.h` indexes declarations
and block labels in O(1), and `lemmy0_core_alloc.h` tracks stack-frame slots and
caches allocations in O(1) so large Stage-3 binaries (`make lemmyk1`,
`make lemmyc1`) compile and execute efficiently. `bootstrap/check/lemmy2-fs.sh`
(`make check-lemmy2`) and `bootstrap/check/stage3.sh` (`make check-stage3`)
exercise Stage 2 and Stage 3 while leaving the serial `make check` and
`make check-streams` gates unchanged. Stage 4–5 full self-hosting
(`lemmyc1` → `lemmyc2` == `lemmyc3`) remains ahead; the portable `extern "open"`
flag and mode contract (`flags ∈ {0, 1, 2}`, `mode = 0`) is specified in
[01-core.md §1.6](../../docs/spec/01-core.md#16-core-environment-and-startup).
