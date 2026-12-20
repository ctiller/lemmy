# Demanded theorems apply `fn`s as pure functions, which §5.1 forbids

`SPEC.md` §5.1: "A function may be used in types and evaluated in proofs
only through a pure function named in its own signature: one that
`refines` a sketch with an empty row", and its body "is never visible to
another definition".

§8.6: "A demanded theorem mentions functions by what they compute on
modelled values (`parse (render d)`)", with the example

```
demand fn @parse  (text : Slice i8) → (doc : Owned Doc)   / { Alloc }
demand fn @render (doc : Borrowed Doc, out : Buffer i8)   → (out : Buffer i8)
demand theorem roundtrip : valid d → parse (render d) = some d
```

Neither signature has a `refines` clause, so by §5.1 no pure `parse` or
`render` exists. If one is derived from the signature anyway, that is the
automatic reflection this change removed, now for functions with a
non-empty row. The signatures relate inputs to outputs in no way, and a
body must have "exactly that interface", so `roundtrip` cannot be proved
from interfaces; it is provable only by looking at bodies.

The example also does not fit itself: `@parse` returns `Owned Doc` but
the theorems use `some d` and `.isSome`; `render` takes two bundles and is
applied to one; `malformed` is never demanded.

Options: a demanded theorem may mention a `fn` only through the sketch it
`refines`; or define the relation `f x = y` stands for (every call with
model `x` returns model `y`) and say where its proof may see the body.
