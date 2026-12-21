# Resource operator modifiers overlap type and value terms

`lemmyi/grammar.demand` defines a points-to operator as `↦`, `↦ₐ`, or `↦□`,
an optional nonempty brace list, a `.term_atom` type, and optional nonempty
bracket arguments, followed by a `.term` value. Braces and brackets also
start ordinary atoms; juxtaposition extends the value term.

`p ↦{q} T v` has two complete component boundaries: modifier `{q}`, type `T`,
value `v`; or no modifier, aggregate type `{q}`, value `T v`.
`p ↦ T[n] v` similarly permits bracket arguments `[n]` with value `v`, or
no bracket arguments with value `[n] v`. The shared recognizer accepts both
component sets. Whitespace does not distinguish these grammar alternatives.

`docs/spec/02-provenance-and-places.md` §2.2 gives the intended fractional
and atomic spellings, but does not define a boundary-selection rule when
modifiers overlap type/value atoms. Choose a syntactic priority, require
explicit grouping, or specify how contextual elaboration selects among the
alternatives. The constructor retains status 6 for distinct component
boundaries and does not choose one of these policies.
