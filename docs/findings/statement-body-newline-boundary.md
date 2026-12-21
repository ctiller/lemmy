# A body after a newline can change the statement partition

`lemmyi/grammar.demand` admits two `.shell_stmt` lists for `{f\n{}}`:
`f` followed by the empty aggregate term `{}`, or one `.tactic_block_call`
whose `.tactic_body` starts on the next line. The effective token view retains
that newline. The compiled recognizer accepts `f`, `{}`, and `f\n{}` as
complete `.shell_stmt` inputs, and accepts the enclosing block.

`docs/SPEC.md` §2.1 allows a newline before a statement header's body, while
§4.1 of `docs/spec/04-forms.md` allows named form invocations in statement
position. Neither explains how to choose between these two complete lists
when the identifier could start either a term or a form invocation.

Specify a syntactic priority/restriction, or define how lexical elaboration
selects among statement partitions. Until then, the block index reports
multiple complete lists as status 6 instead of selecting one. Unambiguous
blocks remain independently constructible.
