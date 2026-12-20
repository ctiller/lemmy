# Options do change which programs are accepted

`SPEC.md` §9.3: "Options never change which programs are accepted, only
what was relied on to compile them."

Contradicted by the same document:

* §9.4: "`i64` and `f64` need the `SpirV` options", and violations "are
  type errors". `lower @f to SpirV { int64 := false }` rejects an `@f`
  that `int64 := true` accepts (§9.2's own example sets it).
* §3.2 and §9.2: `features` discharges feature capabilities, and "Anything
  unbound is an error". A function with `X86.Avx2` in its row lowers only
  with that feature set.
* §9.3 itself: under `trust := verified` "the build fails" when a needed
  pass is unproved.

Fix when clear: restrict the sentence to `opt` and `facts`, or say which
options select the accepted subset.
