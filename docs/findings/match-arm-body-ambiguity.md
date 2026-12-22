# Match-arm bodies can be both blocks and terms

`lemmyi/grammar.demand` defines `.match_arm` as patterns followed by `⇒`
and `Alt([Ref(.block), Ref(.term)])`. Both alternatives accept `{}` and
`{x}`: an empty/one-statement block or an aggregate term. Even `{return y}`
has both readings, because `return y` is also a juxtaposition term;
`{let y=1\nreturn y}` overlaps through the term binding production.
Thus `match x {A⇒{return y}}` does not determine whether the arm executes
a return statement or produces an aggregate containing a term application.

`docs/spec/05-proofs-and-evidence.md` §5.1 and
`docs/spec/06-demands-and-shells.md` §6.3 also allow block-or-term arms
without specifying a disambiguation rule. The executable grammar accepts
both readings; its alternative order does not specify elaboration priority.

Possible resolutions include a contextual elaboration rule, distinct syntax
for block bodies, or a defined priority. Choosing among these belongs to the
specification. Until resolved, syntax graphs retain an unresolved arm when
both readings survive. `lemmyi/check/bootstrap_lemmy2_match_arms.demand`
checks these overlaps and that unambiguous sibling arms remain connected.
