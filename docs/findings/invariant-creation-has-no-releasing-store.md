# What an invariant holds at creation can never be taken

`SPEC.md` §7: an invariant "is created by a ghost instruction that gives
up `R` for good". §7.1: subjective contents are "each recorded as of the
view of the operation that put it there", and opening yields "the
subjective part only to an instruction that acquires from the store that
released it".

Evidence: thread A initialises `%p.state` to 0, creates the §4.6 lock's
invariant giving up `R` (ordinary memory, so subjective), and spawns B. B
runs `Lock.acquire`, a `cmpxchg` that reads the initial 0. `R` was put in
by a ghost instruction, not by a store, so there is no "store that
released it" to acquire from. Either the first acquisition of every lock
fails to check, or it checks on a rule the text does not give: the
initial message carries no stated view (was it written by a non-atomic
`store`, or by a `relaxed` one that "carries nothing but itself"?), and
nothing says B's view includes A's writes to what `R` covers.

Related gaps the example needs:

* how `p ↦ T v` becomes `p ↦ₐ T v` (and back) is not stated, though a
  location "accessed non-atomically has one value" and one accessed
  atomically has a history;
* whether `spawn` and `join` (§7) carry the view, which decides whether
  subjective linear arguments may be passed to a new thread.

Options: creating an invariant with subjective contents requires an
initialising release store whose message it is tied to; or contents are
tied to a view, and any acquire of a message carrying at least that view
may take them.
