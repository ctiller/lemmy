# Surface operator grouping is not specified

`docs/spec/08-codebase-and-bootstrap.md` §8.4 requires nested arithmetic and
comparison expressions, referring to the operator expansions in
`docs/spec/04-forms.md` §4.3. Neither specifies precedence or associativity.
`lemmyi/grammar.demand` recognizes `.term` with one binary-operator category
and a recursively parsed right operand; its recognizer returns acceptance,
not an expression AST or an elaboration rule for grouping that token stream.

For `let %x : i32 = 8 - 3 - 1`, left association produces `4` and right
association produces `6`. For `2 * 3 + 4`, multiplication-first produces
`10` and a right-recursive grouping produces `14`. Unary operators and
comparisons need grouping rules too. The compiled `accepts_lemmy` returns true for complete functions containing
each expression; the operator-expansion table alone does not choose a result.

Clarify whether the grammar's recursive shape fixes semantic grouping, add
an explicit precedence/associativity table for elaboration, or require
parentheses. Until that decision, explicitly grouped expressions can be
lowered without choosing a policy for mixed or repeated ungrouped operators.
