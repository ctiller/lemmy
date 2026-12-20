# Reservations are a choice nobody makes

`SPEC.md` §7.1 (new): "A thread may reserve the interval immediately
after a message without yet writing to it, which stops any other thread's
update from reading that message."

§8.3: "The **oracle** supplies every choice the language leaves open",
with a list: thread, allocation, fresh bytes, load message, store
placement, promises, code and global placement, GPU NaN bits. Making and
cancelling a reservation is not in it, and a configuration is said to
hold each thread's "frames, view and outstanding promises", not its
reservations. The deleted finding on this list asked for it to be
complete; this change added a choice and not the entry.

The default oracle is affected: one "that never promises, places every
store newest … and always returns the newest message yields exactly the
sequentially consistent executions". It may still reserve. Evidence:
thread A reserves after the newest message of `x` and never uses it;
thread B's `atomicrmw` on `x` must read the newest message and cannot.
Whether B is stuck, blocked or the reservation is illegal is not said,
and none is a sequentially consistent execution. The cited paper's
promise-free semantics revokes "the ability to make promises or
reservations".

Fix: add reservations (made, cancelled) to the oracle's list and to the
configuration, and to the default oracle's "never".
