# Parenthesized ternaries overlap typed terms

`lemmyi/grammar.demand` permits both `(term)` and `(term : term)` in
`.term_atom`. Its `.jux_arg` also accepts `?` and ordinary identifiers or
integer literals. Thus `(c ? a : b)` admits a grouped ternary, but also a
typed term whose subject is the juxtaposition `c ? a` and whose type is `b`.
Both consume the same input with different immediate components.

`docs/spec/04-forms.md` §4.3 maps ternaries to `select`, but gives no priority
between these parenthesized interpretations. The grammar accepts `c ? a` as
`.term_postfix` and `(c ? a : b)` as `.term_atom`; the syntax graph reports
ambiguity (6) for the latter. An unparenthesized shell return `c ? a : b`
has unique immediate components and lowers independently of this decision.

Specify a contextual disambiguation rule, restrict juxtaposition involving
`?`, or distinguish grouping from typed-term syntax. Until then, preserve
both parses rather than silently choosing the ternary interpretation.
