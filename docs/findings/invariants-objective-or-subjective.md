# Invariants are both objective and subjective; the lock fails its own rule

`SPEC.md` §7.1 lists invariants as objective and "ownership of ordinary
memory, `p ↦ T v`, and anything containing it" as subjective. The §4.6
lock is `inv N (∃ b, %p.state ↦ i32 b ∗ …)`: an invariant containing a
points-to, so it is both. An objective resource may be taken on a
`relaxed` load; a subjective one may not. Two checkers disagree on every
shared place.

Two more statements the §4.6 lock, which §7.1 says checks, does not meet:

* §7.1: "A shared place also declares an order on its abstract states,
  and every write operation must advance it." `Lock` declares no order,
  and its state goes 0, 1, 0.
* §7.1: an atomically accessed location "does not hold one value"; it
  holds a history. `%p.state ↦ i32 b` (and §7's
  `atomicrmw … using %r`) asserts one value `b` for such a location. What
  `↦` means for an atomic location is not said.

Also `cmpxchg state, 0, 1, acquire` names one ordering; the failure
ordering is unstated.
