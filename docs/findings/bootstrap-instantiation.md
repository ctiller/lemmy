# The from-nothing rebuild needs more of the pure layer than `lemmy0` handles

`SPEC.md` §9.6: `lemmy0` "handles only the fragment of the pure layer
that `lemmyi` uses, plus erasure", and stage 1 is "`lemmyi` runs `lemmyc`
on `lemmyc`'s own source".

`lemmyi` interprets the erased core (§8.3), so something must erase
`lemmyc` first. §5.3: "instantiation is part of erasure", an instance is
keyed by "the normal forms of its static arguments", and branches on
`const (decide …)` are folded. Erasing `lemmyc` therefore means evaluating
whatever pure-layer terms `lemmyc` uses as statics: class instances,
structures, rows, `Fn` records. That is an evaluator for the pure layer
at large, not for `lemmyi`'s fragment (open question 5 hopes to exclude
type classes and higher-order code from it).

So either `lemmy0` is not "deliberately too simple to be interesting", or
the export carries `lemmyc` already erased and instantiated, in which case
the rebuild starts from a product of the system it is meant to rebuild.

Options: restrict `lemmyc`'s statics to `lemmyi`'s fragment; or have
`lemmyi` (pure layer) include an evaluator and do instantiation itself; or
accept a pre-instantiated export and say what re-checks it.
