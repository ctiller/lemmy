# Meeting a `demand def` or a bodyless `sketch` has no stated effect on dependents

`SPEC.md` §8.6 gives the rule for one kind: "A `demand fn`'s interface
hash is by definition that of a `fn` with the same signature, so when an
implementation arrives every dependent is rewritten to it". For
`demand def`, and "a `sketch` with no body [which] is itself demanded",
nothing is said. §10.1: a pure `def` or `sketch` is transparent, its
interface "the whole definition"; a demand's is "what it demands". §10.2:
dependents are rewritten only "if the interface hash its dependents see
is unchanged"; otherwise they stay on the old object, stale.

Evidence, the section's own file:

```
sketch parse_spec : List u8 → Option Doc          ; no body
demand theorem roundtrip : valid d → parse_spec (render_spec d) = some d
```

A statement's identity is its proposition with names resolved to hashes
(§10.1), so `roundtrip` names the demands. When `parse_spec` is defined:

* by §10.2 the interface changed, so `roundtrip` and `@parse … refines
  parse_spec` stay on the bodyless demand, where the theorem is
  unprovable and the function pins nothing; or
* they are re-pointed, which makes `roundtrip` a different proposition,
  though "Meeting a demand … [does not change] the demand" and "Changing
  a demand is an interface change".

A bodyless `sketch` is also in no row of the demand table, the build
refusal list or the burndown (§10.4), so it is never counted as unmet.

Options: say dependents of a demanded pure name are rewritten and
rechecked when it is met, and that a demanded statement is identified up
to that rewriting; add the bodyless sketch to the three lists.
