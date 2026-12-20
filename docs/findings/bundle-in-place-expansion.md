# In-place bundle expansion returns something that is not the bundle

`SPEC.md` §8.6, bundle expansion, "same name as parameter and result":
"as results only a new modelled value and the linear binders at that
value; machine binders and other ghost binders (a fraction, say) are the
parameter's own, unchanged."

```
bundle SliceMut (T : MType) models (xs : List ⟦T⟧)
   := (%p : ptr, %n : i64) ghost (%h : xs.length = %n.toNat)
      lin (%o : %p ↦ [T] xs)
```

Evidence 1, `demand fn @sort (a : SliceMut T) → (a : SliceMut T)`: the
result is `xs'` and `%o : %p ↦ [T] xs'`. `%h` is an "other ghost binder",
so it stays `xs.length = %n.toNat`, about the old value. Nothing says
`xs'.length = %n.toNat`, so the caller does not hold a `SliceMut` and
cannot pass the result to the next function that takes one.

Evidence 2, `@render (…, out : Buffer u8) → (out : Buffer u8) refines fun
d old => old ++ render_spec d`: the result is longer than `old`, but
"machine binders … are the parameter's own, unchanged", so a length
binder cannot change.

The same example has two expansions the table does not give:
`(doc : Option (Owned Doc))` is a bundle under `Option`, not "result
`r : B`"; and `Slice u8`, `List u8`, `u64` use types §2 does not have
(integers are `i8` … "sign-agnostic"), so `T := u8` is no `MType`.

Options: in-place results restate every binder that mentions the
modelled value; or a bundle marks which binders are stable. Spell the
examples with §2's types.
