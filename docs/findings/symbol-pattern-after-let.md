# Symbol patterns immediately after let become projections

`lemmyi/grammar.demand` permits `.symbol_lit` in `.pat_atom` and uses `.pat`
after `let` in both `.term` and `.shell_stmt`. However, `lex_lemmy` recognizes
a symbol literal only when the preceding token does not end an expression.
`tok_ends_expr` classifies every identifier, including `let`, as such an end.
Whitespace does not change that decision.

Consequently `let .ok=x\nx` is rejected as a term, while
`let (.ok)=x\nx` is accepted. In `{let .ok=x\nreturn x}`, the statement is
instead an assignment to the path `let.ok`. Both main and the structured
pattern implementation exhibit this behavior. `docs/SPEC.md` §2.3 specifies
`.ident` as a symbol literal, and `docs/spec/06-demands-and-shells.md` §6.3
allows a pattern after `let`.

`lemmyi/check/known_grammar_symbol_pattern.demand` records the failing term
case; it is excluded from `DEMAND_SRCS` until the contract is resolved.
Options include making expression-ending classification aware of keyword
context, or allowing the parser to distinguish a symbol pattern from a
projection. The rule must also preserve genuine projections and names that
coincide with contextual keywords. This finding does not choose a rule.
