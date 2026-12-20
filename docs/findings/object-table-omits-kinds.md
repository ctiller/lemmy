# §10.1's table does not cover every kind of object

`SPEC.md` §10.3: "Because interfaces are defined for every kind of
object, so are these sets." The §10.1 table has no row for:

* `axiom` and `instance` (§1 lists both as pure-layer declarations) and
  `class` (§5.3). An `instance` is presumably transparent like a `def`;
  an `axiom` has a proposition and no body, and is *assumed* (§8.2).
* `extern` declarations (§6.3), whose "signature is an axiom". They have
  no body, so the `fn` row's identity, "signature and body", does not
  apply.
* evidence: the row's Interface column describes what evidence is, not
  what dependents see; and nothing says what depends on evidence.

Evidence: agent A commits a proof citing `axiom ax : P`; agent B rebinds
`ax` to `P'`. Whether B's affected set contains A's theorem, and whether
A's proof is rewritten or stale, depends on an interface the table does
not give.

Fix when clear: add the rows (`axiom`, `extern`: identity and interface
are the proposition or signature; `instance`, `class`: as `def` and
`structure`).
