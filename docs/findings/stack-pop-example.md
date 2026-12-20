# §4.7's `Stack.pop` breaks the no-race claim and names no orderings

`SPEC.md` §7: "well-typed programs have no data races by construction."
§4.7 presents `Stack.pop` as a checked operation.

Its body reads a node non-atomically with only the guard,
`%n = load ptr, %h.next using guard`, and its `take` gives the winner
exclusive `%r ↦ Node T x`. Evidence: thread 1 loads `%h` and stops before
`try`. Thread 2 pops the same node, takes `%h ↦ Node T x`, and stores to
`%h.next`, which whole ownership permits (§7 Fractions). Thread 1 then
runs its non-atomic load. That is a race, and two parties hold rights to
one location at once. The guard's stated meaning ("no node observed
through it is freed") does not prevent the store.

The same body's `atomic load ptr, head` and `cmpxchg ptr, head, …` name no
ordering, though §7 says each atomic instruction names one and §7.1 that
the objective/subjective rule is checked on it. The `take` contains a
points-to, so the orderings decide whether the declaration checks.

Options: the winner takes only what the guard does not cover until
readers are gone; or `next` is read atomically. Either way the example
needs orderings.
