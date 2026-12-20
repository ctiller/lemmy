# Which definitions are in a sealed resource's group is not determined

`SPEC.md` §10.1: a `resource` or `place` is "hashed as one group with the
definitions in its `sealed to` and `ends by` lists", "a group is rebound
as a whole", and a commit that changes `repr` "supplies the whole group
again"; one that "leaves a sealed definition behind is rejected".

Evidence 1. §4.5 allows `ends by Txn.commit | Txn.rollback`: the list
names capability members. A member has no body; its meaning is "the
handler in scope", and handlers are separate top-level declarations
(§6.2), any number of them, named in no list. Is the capability in the
group? Are its handlers? If not, a handler for `Txn.commit` receives the
resource, is not an ender and is outside the seal, so it can neither
unfold nor consume it; if so, the group is open-ended and a `repr` change
cannot "supply the whole group".

Evidence 2.

```
resource A (…) := …  sealed to @convert
resource B (…) := …  sealed to @convert
```

`@convert` is in both lists. Whether `A`, `B` and `@convert` are one
group (then changing `A`'s `repr` rebinds `B`), or the declaration is
rejected, is not said.

Options: a group is the transitive closure over shared members, with
handlers of an ender member joined when they are committed; or a
definition may be sealed to one resource only and effect enders get a
separate rule.
