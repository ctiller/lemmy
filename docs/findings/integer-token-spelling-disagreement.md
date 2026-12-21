# Integer spellings differ between prose and the executable lexer

`docs/SPEC.md` §2.3 defines hexadecimal `int_lit` with a lowercase `0x`
prefix followed immediately by a `hexdigit`. In
`lemmyi/grammar.demand`, `lex_lemmy` accepts either `x` or `X` and scans
hex digits or underscores immediately after the prefix, requiring only that
the scanned suffix be nonempty.

Consequently `0x_`, `0x_F`, and `0X2A` are accepted as integer tokens by
the executable grammar but do not match the prose production. Observed:
placing each spelling in `%x = const i32 <spelling>` in an otherwise valid
Core function lets `build/lemmy0 input.core -o output.c` succeed with status 0.

The contract needs one spelling rule: either require the prose prefix and
initial hex digit in the executable lexer, or broaden the prose production.
The implementer cannot select between these alternatives. Bootstrap token
validation currently follows the executable lexer for these spellings.
