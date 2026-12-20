# §4.8's `Once` breaks the rules §4.8 and §7.1 give for guards

`SPEC.md` §4.8: "Guards are subjective … [a guard] can be obtained only
from an acquiring operation", and rule 3: "Every operation that issues a
guard acquires from the store that released the last write to the field."
§7.1: subjective resources are "taken only by a load that is `acquire` or
stronger", and an `op` that breaks this "is a type error".

The section's own example:

```
op finish := atomic store state, 2, release
     give Filler %p     take Seen %p Ready
```

`finish` is a store. It acquires nothing, and it takes the read guard
`Seen %p Ready`. Read as written, `Once` is rejected by rule 3 and by
§7.1. (The finisher's view does include its own write; no rule says that
suffices.)

Rule 3 is also phrased as acquiring "from the store that released" the
write, the one-store reading §7.1 replaced with "The rule is about views,
not about one particular store".

Two smaller contradictions in the same section:

* guards generate "`Writable` and `Readable` instances (§4.3)"; those are
  §4.2, and §4.3 is allocation;
* `Once` is `shared`, and §4.6's table gives shared places "atomic
  instructions only", while §4.6 says the words are "reachable only
  through those operations". The guarded `store`/`load` are neither.

Fix when clear: state guard issue in terms of views (an operation may
issue a guard when its thread's view afterwards includes the last write),
correct the reference, and say in §4.6 that guarded fields are the
exception.
