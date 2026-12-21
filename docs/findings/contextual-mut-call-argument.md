# Call-argument mut overlaps ordinary juxtaposition

`lemmyi/grammar.demand` defines `.arg_expr` as optional `mut` followed by
`.term`. The same grammar accepts `mut` as an ordinary term head followed by
juxtaposition. Thus `f(mut x)` admits either a modified argument `x` or an
ordinary argument whose term is `mut x`; both have the same argument span.

`docs/spec/06-demands-and-shells.md` §6.3 requires explicit call-site `mut`
for mutable arguments and disjoint root paths, but does not say whether this
spelling takes priority over an ordinary term headed by a name `mut`.
Specify a contextual-keyword priority, reserve the name, require grouping
for the ordinary interpretation, or define contextual elaboration of the
alternatives. The expression graph keeps this argument unresolved (6).
