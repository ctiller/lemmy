# A contextual `let` in a type changes the statement partition

`lemmyi/grammar.demand` accepts `{let x:let y=T\nU=v}` with two complete
`.shell_stmt` lists. As one binding, the type is the let term
`let y=T\nU` and the initializer is `v`. As two statements, the first binding
has type `let y` (an identifier application) and initializer `T`; the second
statement assigns `v` to `U`.

The `term_atom` identifier alternative does not exclude `let`, although
`term` also introduces let terms with that spelling. The shared grammar
accepts the full multiline binding, `let x:let y=T`, and `U=v` separately;
`bootstrap_lemmy2_statements.demand` checks these observations.

`docs/SPEC.md` §2.1 and §2.3 and `docs/spec/06-demands-and-shells.md` §6.3 do not
state how identifier/keyword resolution selects between these statement
lists. Specify the relevant identifier restrictions or a lexical elaboration
rule for selecting a partition. The standalone statement observer reports root ambiguity (6).
