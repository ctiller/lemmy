# Promise certification: "certain" or "there is a run"?

`SPEC.md` §7.1: a promise is allowed "only if the thread, run on its own
from that point, is certain to perform the store", and the check is a
certificate, "the sequence of the thread's own steps that fulfils it".

One sequence shows that some run fulfils the promise. "Certain" says every
run does. The thread's own steps include loads, whose message is an oracle
choice, so the two differ:

```
T: r = load x (relaxed) ; br r, a, b
a: store y, 1 (relaxed) ; ...
b: ...
```

With two messages for x in the history, a certificate exists for a
promise of `y,1` (read the one that is nonzero); the store is not certain.
One implementer accepts the promise, another rejects it. The text also
does not say against which memory the certificate runs (current only, or
any future one), which changes the set of behaviours.
