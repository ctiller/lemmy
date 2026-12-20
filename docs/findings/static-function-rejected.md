# The static-value table rejects statics the section and the owner allow

`SPEC.md` §0: "Static parameters of any pure-layer type". §5.3: "A static
parameter is a value of any pure-layer type", with `static (cfg : Config)
any structure at all`. The owner's recorded answer to "What may a generic
parameter be?" is "Any pure-layer value".

§5.3's new table of static values: "a function | rejected, except as a
field that no machine code depends on, which is erased".

Evidence:

```
fn @scaled static (g : BitVec 64 → BitVec 64) (%x : i64) → ret(%r : i64) / {}
{ entry: %k = const (g 7)
         %r = mul %x, %k
         ret(%r) }

  call @scaled[fun b => b + 1](%x)
```

`const (g 7)` reduces to the literal 8, so "statics must compute" is
met, yet the argument is a function machine code depends on, and the row
rejects it. A function static used only in types (`static (lt : ⟦T⟧ →
⟦T⟧ → Prop)`) is not "a field" either; whether it is erased or rejected
depends on the reader.

The table also has no row for a static of sort `Type` (other than
`MType`), which "any pure-layer type" admits.

Options: a function static is kept as a closed term and instances are
keyed on its hash (what `Fn S` does); or §0 and §5.3 are narrowed to
first-order data, which changes a recorded decision and is the owner's.
