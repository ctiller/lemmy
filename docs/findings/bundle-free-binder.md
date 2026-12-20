# The `Slice` bundle has a free binder, so its expansion is not determined

`SPEC.md` §8.6: "each readable construct below expands, deterministically,
to the precise interface that callers are checked against."

```
bundle Slice (T : MType) models (xs : List ⟦T⟧)
   := (%p : ptr, %n : i64) ghost (%h : xs.length = %n.toNat) lin (%o : %p ↦{q} [T] xs)
```

`q` is bound nowhere: not a bundle parameter, not in `models`, not a
binder. Whether it becomes a ghost parameter of the enclosing signature
(any fraction), is fixed, or is existential decides what callers must
supply. The section's own use shows the readings differ:

```
demand fn @sort (a : Slice T) → (a : Slice T)
```

An in-place sort writes, and "only the whole writes" (§7). With `q`
universally quantified the demand cannot be met; with `q = 1` `Slice`
cannot be the read-only `text : Slice i8` of `@parse`.

How the modelled value itself is bound is also unstated (a ghost
parameter for a parameter bundle, a ghost result for a result bundle?),
as is whether an in-place bundle keeps `q` and the other non-model
binders.

Fix when clear: every name in a bundle body is a parameter, a `models`
name or a binder; state the expansion of a bundle in parameter, result
and in-place position.
