# A reflected `total fn` shows its body to dependents

`SPEC.md` §5.1 reflects a `total fn` with an empty row and no linear
parameters as a pure function `@f.fun` that "may be used in types and
evaluated in proofs". §5 says callers "never" see a body; §10.1 says a
body change with an unchanged signature leaves every dependent's check key
alone and "nothing is rechecked"; §10.3 says the caller "is correct
against the new callee without anyone looking".

Evidence: `total fn @k() → ret(%r : i64) / {}` returns 7. A dependent
holds `ghost %h : @k.fun () = 7 := by decide`. Rebind `@k` to return 8:
the interface of §10.1 is unchanged, so §10.2 rewrites the dependent to
the new hash unchecked, and its proof is now of a false statement.

The same hole for totality: §10.1's interface list omits `total` and
`decreases`. Changing `total fn @k` to a `fn @k` that loops is "invisible"
by the list, yet a `total fn` caller and every use of `@k.fun` relied on
it.

Options: treat a reflected function as transparent (identity is the whole
definition, like a pure `def`); or put `total` and the reflected function
in the interface hash; or reflect only on request, into a separate pure
definition.
