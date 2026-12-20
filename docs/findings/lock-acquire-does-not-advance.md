# The lock's order is not advanced by `acquire`, which writes

`docs/SPEC.md` §7.1: a shared place with a plain `atomic store` "must declare
an order on its abstract states, which every write operation advances".
§4.6: `Lock` has `states (n : Nat) ordered by n`, and "Each `release`
advances `n`, the count of hand-overs; that is the order §7.1 requires".

`acquire` is `cmpxchg state, 0, 1, acquire, relaxed`. On success it
writes `state` and leaves `n` where it was (compare §4.7, "`n` counts
successful updates", and `Once.begin`, which moves `Empty` to `Filling`
with the same instruction).

Read strictly, `Lock` is rejected by §7.1, as two earlier findings on
this example said of earlier forms of it. Read as "never moves it back",
the rule asks nothing of `acquire`, and a place whose plain store left
`n` alone would pass too.

Options: "advances" is strict and `acquire` increments `n`; or the rule
binds plain stores only, and says so.
