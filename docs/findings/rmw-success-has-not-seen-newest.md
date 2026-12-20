# A successful `cmpxchg` need not have seen the newest message

`SPEC.md` §7.1: "A place whose only reads are the read half of `cmpxchg`
or `atomicrmw` needs no order: those read the message they then succeed,
so on success they have seen the current state."

The same section: a store's message is "not necessarily newest in the
history", a load "may return any message not older than the thread's
view", and an update writes "immediately after" the message it read.
§4.1: `p ↦ₐ T v` is about the "newest message". Evidence, a place with no
plain load and no declared order:

```
op set   := atomic store v, 5, relaxed            give emp  take emp
op claim := cmpxchg v, 0, 1, relaxed, relaxed
     take fun ok => if ok then Claimed else emp
```

History `0@0`. Thread A runs `set`; its message lands at timestamp 10 and
the invariant now says the newest value is 5. Thread B, whose view is
still at 0, runs `claim`: it reads `0@0`, nothing sits immediately after
it, so it succeeds and writes there. B succeeded without seeing the
newest message, and afterwards the newest is still 5, not 1. A proof of
`claim` that used the quoted rule takes `Claimed` in a state the
invariant never held.

The §4.6 lock is such a place (`release` is a plain store). It is safe
only because the releasing thread has itself seen the newest message, an
argument the rule does not ask for.

Options: the exemption applies only where every write is an update; or
every plain store in such a place must be made from a view that has seen
the newest message.
