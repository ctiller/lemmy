# Surface `List` indexing type and bounds behavior are unspecified

`docs/SPEC.md` §2.3 (line 122, `a.b[0].c`) and `docs/spec/06-demands-and-shells.md`
§6.3 (`lval = ident ("." ident | "[" expr "]")*`) give syntax for `[expr]`
indexing, and `docs/spec/05-proofs-and-evidence.md` §5.1 lists `List[T]` as a
pure/shell value type, yet no contract file specifies the index type (`Nat` vs
`Int`), required bounds proofs, or runtime behavior on negative or
out-of-bounds indices.

Because indexing semantics are unspecified, conforming implementations can
diverge on negative indices and bounds checks. On:

```text
shell @main(args : List[String]) → Int {
  let _ = args
  let xs : List[Int] = [11, 22, 33]
  let i : Int = 0 - 1
  xs[i]
}
```

`lemmyc` accepts an `Int` index without a bounds proof, and
`lemmyc/runtime_core.lemmy` (`@rt.list_idx`) silently clamps any negative
index to element `0` (compiled x86_64 exits `11` for `xs[0 - 1]`), while
trapping with exit code `2` on `xs[999]` (`i ≥ xs.length`). Another
implementer could reject `Int` indices, require a proof `0 ≤ i ∧ i < xs.length`,
or trap on negative indices.

Options:
1. Restrict `xs[i]` in `docs/spec/05-proofs-and-evidence.md` and
   `docs/spec/06-demands-and-shells.md` to `i : Nat` (requiring a proof
   `i < xs.length` in pure/proved code, or trapping on `i ≥ xs.length` in
   unchecked shell code).
2. Allow `i : Int` and explicitly specify whether negative indices trap,
   clamp to `0`, or require a proof `0 ≤ i ∧ i < xs.length`.
