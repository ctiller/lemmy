# "Reduces to a literal of its type" is undefined for most static types

`SPEC.md` §5.3: "A concrete static argument or `const` operand that does
not reduce to a literal of its type is a commit error", and a term "that
mentions an `axiom`, or is otherwise stuck, has no value to use".

The same section allows statics of types that have no literals: `Fn S`,
`Row`, `MType`, "any structure at all", and class instances. Its own
example:

```
class Ord (T : MType) where
  lt     : ⟦T⟧ → ⟦T⟧ → Prop
  strict : StrictOrder lt
  cmp    : Fn (…)
```

An `Ord i64` argument contains a `Prop`-valued function and a proof.
Proofs routinely mention axioms (`propext`, `Classical.choice`,
`Quot.sound` are part of "Lean 4's dependent type theory, exactly", §0)
and need not reduce. One implementer rejects `@max[i64, inst]` whenever
`inst.strict` was proved with `propext`; another ignores proof fields; a
third rejects every function-valued field as not a literal.

The instance key has the same gap: an instance is named by "the normal
forms of its static arguments" (§5.3). Two proofs of `strict` are equal by
proof irrelevance and have different normal forms, so whether two uses
"share an instance" depends on the reading.

Options: define the value of a static structurally (constructors down to
literals, `Fn` and row references by hash, propositions and proofs
erased, functions rejected or kept as closed terms) and key instances on
that.
