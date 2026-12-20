# On GPU targets a stored NaN contradicts what points-to says is in memory

`SPEC.md` §9.4: "a float type has a single NaN value … a `store` of a NaN
writes a NaN bit pattern chosen by the oracle (§8.3)". §2:
`T.encode : ⟦T⟧ → List Byte` is a pure function. §4.1: "`p ↦ T v` is
defined as ownership of `T.size` bytes at `p` … holding `T.encode v`.
Reinterpreting memory at another type is a lemma about `encode`/`decode`,
not a cast."

Evidence, a shader body in which every statement is proved:

```
store f32 %nan, %p using %o as %o1 by …   ; %o1 : %p ↦ f32 NaN
shift %o1 ⇒ %o2 by reinterp               ; %p ↦ i32 (i32.decode (f32.encode NaN))
%x = load i32, %p using %o2 by …          ; %x unfolds to one constant
```

Typing gives `%x` one value for every run; `lemmyi` returns whatever
pattern the oracle wrote. A proof may rest on the constant (an index, a
divisor), so a grounded program gets stuck, against §8.3's adequacy. The
same three lines read a NaN's bits without the proof §9.4 demands of
`bitcast`.

Also: that `bitcast` "takes a proof", but §3's list, "in full", gives
`bitcast` no `by pf` form; and whether `⟦f32⟧` is one type on all targets
(§9.5 runs the same function on the CPU) or a different type per target
is not said.

Options: `p ↦ f32 v` holds bytes related to `v` by a relation, not
`encode`, on targets with one NaN, and reinterpretation lemmas exclude
NaN there; or back ends canonicalise a NaN on every store.
