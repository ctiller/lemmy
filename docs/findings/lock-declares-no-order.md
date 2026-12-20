# §7.1 says the §4.6 lock declares an order; the declaration has none

`SPEC.md` §7.1: a shared place with a plain `atomic load` "must declare an
order on its abstract states, which every write operation advances. …
The same holds for any place with a plain `atomic store`", and then: "the
lock of §4.6: `release` is a plain store, so the lock declares an order
(the count of hand-overs, as ghost state)".

§4.6's declaration, presented as one that checks:

```
place Lock (%p : ptr) (R : Res) : shared
  layout { state : i32 }
  repr   := inv N (∃ b, %p.state ↦ₐ i32 b ∗ if b = 0 then R ∗ Held %p else emp)
```

It has no `states … ordered by` clause (compare `Stack`, §4.7, and `Once`,
§4.8), and `repr` holds no count: its only state is `b`, which goes
0, 1, 0. By §7.1's own rule the declaration is rejected. The first review
filed this; the file was deleted and the example still fails the rule,
now on the plain store.

Fix: give `Lock` a `states` clause and the hand-over count in `repr`, or
state why a place whose only plain store is made by the holder needs
none.
