# Definition result terms overlap effect-row syntax

`lemmyi/grammar.demand` gives `.def_decl` and `.shell_decl` a result `.term`
followed by an optional `/ row`. But `.term` admits `/` as a binary operator,
and every `.row` spelling (`_` or a brace-enclosed term list) is also a term.
`docs/spec/03-generics-and-effects.md` §3.2 explains explicit rows but does not
say how this syntactic overlap is resolved before elaboration.

For `def f() → Nat / {} {}`, the compiled shared recognizer accepts the whole
`.def_decl`, both prefixes `Nat` and `Nat / {}` as `.term`, and `{}` as `.row`.
One signature split has result `Nat` and explicit empty effects; the other
has result `Nat / {}` and no explicit row. A function type as the result can
likewise absorb the slash into its own effect annotation. This affects syntax
construction, before deciding whether a term actually denotes a type.

Specify a delimiter priority or a restricted result-type production, or state
that elaboration resolves alternative signature partitions and define that
resolution. The syntax builder currently reports multiple complete partitions
(status 6), without choosing a meaning; definitions with unique partitions
remain independently constructible.
