# A bundle passed as a parameter is consumed, against "gives it back"

`docs/SPEC.md` §8.6: "Reading takes a `Slice` at any fraction and gives it
back". The expansion table: "parameter `a : B` | the bundle's machine,
ghost and linear binders as parameters"; results appear only for "same
name as parameter and result".

The section's own demand:

```
demand fn @parse  (text : Slice i8) → (doc : MaybeOwned Doc)  / { Alloc }
```

`text` is a parameter only, so by the table
`lin (%o : %p ↦{q} [i8] xs)` goes in and nothing comes back. That
resource has no ender ("Plain points-to resources obtained any other way
are ended by returning them to where they came from", §4.5) and is not
`Affine`. So either no body has "exactly that interface", since it
cannot dispose of `%o`, or the caller's buffer is gone after one parse
and can never be freed. `@render (doc : Borrowed Doc, …)` raises the
same question through a bundle the section does not define.

Two implementers: one expands by the table, one returns a read bundle
implicitly.

Options: the demand must name it on both sides,
`(text : Slice i8) → (text : Slice i8, doc : …)`; or a bundle may be
declared borrowed, and a borrowed parameter expands as the in-place row
with nothing restated.
