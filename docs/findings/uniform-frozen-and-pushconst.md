# §9.5 uniforms: `Frozen` and `PushConst` contradict nearby rules

`docs/SPEC.md` §9.5:

* "`Gpu.Frozen p T v` … is `Persistent` (§4.5), so it may be used any
  number of times and dropped". `Persistent` is in §3.1, which says a
  type "with an `Affine R` instance may be dropped … one with
  `Persistent R` may be duplicated". Persistence gives `dup`, not
  `drop`; §4.5: "Nothing is droppable by default; `Affine` (§3.1) must
  be stated." `get` returns `lin (%r : Gpu.Frozen …)`, so an entry that
  calls it must end `%r` and is given no way to.
* The capability table lists `Gpu.Uniform T` and `Gpu.PushConst T`; the
  declaration is `Gpu.Uniform static (T : MType) (tag : Tag)`. `Tag` is
  defined nowhere, and whether `PushConst` takes one is not said.
* "A shader does not know or care which of the two a `get` is; that is
  the binding's choice." They are two capabilities and rows are
  "written in full" (§6.1): the entry says `/ { Gpu.Uniform Params
  .params }` or `/ { Gpu.PushConst Params }`. Either `@push_const` may
  handle `Gpu.Uniform T tag`, and `Gpu.PushConst` is redundant, or the
  shader does choose.
* `@blur`'s `h : u.width.toNat * u.height.toNat ≤ len` uses `len`, which
  nothing binds.

Fix when clear: give `Frozen` an `Affine` instance, or say persistent
resources may be dropped; spell the capability's parameters one way; say
which handlers may bind `Gpu.Uniform`.
