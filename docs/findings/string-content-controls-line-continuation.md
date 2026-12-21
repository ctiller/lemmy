# String contents incorrectly control line continuation

`lemmyi/grammar.demand` `is_rule2_trailing_tok` and
`is_rule3_leading_tok` compare decoded text after excluding only delimiters,
newlines, and anchors. Consequently a `StrLit` containing `else`, `+`, or `=`
is treated as an operator or keyword. `docs/SPEC.md` §2.1 instead specifies
continuation after an operator or keyword token; §2.3 makes a quoted string
one literal token.

Observed with `lemmy0`: the two individually accepted declarations
`global @a : [4 × i8] const = "else"` and
`global @b : i32 const = 0`, separated by LF, are rejected together.
The LF disappears during `filter_effective_newlines`.

`lemmyi/check/known_grammar_string_newline.demand` records the intended
behavior. It is a known failing contract regression, deliberately not in
`DEMAND_SRCS`; add it there when repairing the normative token predicates.
Only identifier tokens should match keyword continuation rules and only
operator/punctuation tokens should match symbolic rules. Audit both leading
and trailing predicates, including literal tokens and sigiled names.

The first-rung lowerer can represent its `else` constant as an explicit byte
array while this defect is unresolved.
