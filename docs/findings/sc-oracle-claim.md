# The "newest message" oracle does not give sequential consistency

`SPEC.md` §7.1 claims an oracle that "never promises and always returns
the newest message yields exactly the sequentially consistent executions".
The same section says only that a store "adds a message newer than the
thread's view"; it need not be newest in the history.

Evidence (2+2W, relaxed, no promises, every load returns the newest):

```
A: store x,1 ; store y,2 ; a = load y
B: store y,1 ; store x,2 ; b = load x
```

A writes x at t=2, B writes y at t=2. A's view of y is still 0, so its
`y,2` may take t=1; likewise B's `x,2`. Both loads return the newest:
a = 1, b = 1. That needs y,2 < y,1 < x,2 < x,1 < y,2, a cycle, so no
interleaving produces it.

Related: who picks a store's timestamp is unstated. §8.3 says the oracle
"supplies every choice" and lists four; the list omits store timestamps,
and also the load message and promise proposals that §7.1 itself calls
oracle choices.

Options: the claim's oracle also places every store newest; or stores
always go newest and only promises place earlier. Either way §8.3's list
must name the choice.
