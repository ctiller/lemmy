# Aggregate field alignment overlaps postfix alignment

`lemmyi/grammar.demand` allows an aggregate element to be a `.term` followed
by optional `.align_attr`; `.term_postfix` also accepts `.align_attr`.
`{T @align(8)}` therefore has both a whole aligned term as its element and
an element `T` with a separate field-alignment attribute. The element span
is identical, but its child term ends at different token positions.

`docs/spec/01-core.md` §1.1 and its aggregate layout rules specify field
alignment in erased Core, while `docs/spec/06-demands-and-shells.md` §6.2
also permits field `@align`. They do not settle this surface grammar overlap.
Specify that these derivations are equivalent, assign a syntactic boundary,
or define contextual elaboration that distinguishes them. The expression
graph preserves an unresolved aggregate-element node (6) rather than choosing.
