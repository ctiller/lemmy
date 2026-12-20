# Instantiation can fail, and statics need not have a usable normal form

`SPEC.md` §5.3 says "Instantiation cannot fail". The same section's
Finiteness rule rejects a program "when a chain of instantiations exceeds
a fixed depth", and says an instance's live branch is subject to target
restrictions (§9.4): `@fill[i128]` lowered to `SpirV` fails. Both are
failures at instantiation of a generic that checked.

§5.3 also relies on every static argument having a normal form: instances
are keyed by it, `%c = const e` "materialises a pure value", and "In an
instance the condition is a constant, the branch is folded, and the dead
successor is guaranteed absent". The pure layer is "Lean 4's dependent
type theory, exactly" (§0), with `axiom` declarations (§1). That theory
has no canonicity under axioms or for definitions that do not reduce.
Evidence:

```
axiom k : BitVec 64
  %c = const k                  ; which bytes?
  %b = const (decide (k = 0))   ; folded which way?
```

Neither closed term reduces to a literal. §8.4 adds that statics are run
as compiled code while "Kernel reduction remains the meaning"; for these
terms there is nothing to compile.

Options: `const` and instance keys accept only terms in a computable
fragment (which?); or a stuck static is a commit error. The depth limit's
value is also unstated.
