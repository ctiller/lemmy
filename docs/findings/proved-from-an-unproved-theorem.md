# A proof that cites a fuzzed or open theorem: which state, which site?

`docs/SPEC.md` §8.2: *assumed* is "the kernel accepted a term that uses some
other `axiom`, an `extern` signature, or a library statement that is
itself assumed". §8.6: a `demand theorem … needs 🎲` may be fuzzed, or
still open, and "Code may refer to a demanded name before anything meets
it". §8.4: each fuzzed, assumed or open statement "has a **site**: the
program point where the weak evidence is written".

Evidence:

```
demand theorem lt_len : ∀ i n : BitVec 64, i.toNat < n.toNat   needs 🎲

  call Sys.write(...)
  %v = load f32, %e using %o by (Readable.elem %i (lt_len %i %n))
```

`lt_len` is false, and fuzzed or open. The `load`'s term cites no axiom,
extern or assumed statement, so by the row its statement is not assumed.
If it is *proved*, no hypothesis in scope is unproved, so it is grounded
and a GPU `lower` accepts it (§9.4). `lt_len`'s weak evidence is written
at no program point, so under `facts := Proved` "the step at which the
run first reaches the site" does not exist, and a pass may move the load
above the write. This is the deleted finding on axioms with a theorem in
the axiom's place; the fix named axioms only.

Fix when clear: a term that cites a statement that is not proved gives
its own statement that statement's state, with its own position as the
site, as for an axiom; and grounded follows cited statements.
