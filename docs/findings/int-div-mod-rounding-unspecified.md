# Executable `Int` `/` and `mod` rounding is unspecified

`docs/SPEC.md` §2.3 item 1 names both `rem` and `mod` for shells and
specs, but no contract file says how executable `Int` `/`, `mod` and `rem`
round. `docs/spec/05-proofs-and-evidence.md` §5.2 item 3 fixes Euclidean
`div`/`mod` for proofs only (`0 ≤ a mod c < c`).

lemmyc lowers `mod` and `rem` to the same truncating runtime call, so a
kernel-checked theorem is false of the compiled program:

```text
def g(n : Int) → Int { 3 - (n mod 4) }
theorem g_lt(n : Int) : g(n) < 4 by {
  simp [g]
  omega
}
shell @main(args : List[String]) → Int {
  let _ = args
  let n : Int = 0 - 3
  g(n)
}
```

`--check-demands --verify-evidence` proves and verifies `g_lt`.

`--trust=mebro --standalone` at `-O0`, `-O1` and `-O2` exits 6. `0 ≤ a mod 2`
also proves, yet `(0 - 7) mod 2` and `(0 - 7) rem 2` both run as -1, and
`(0 - 7) / 2` runs as -3, not the Euclidean -4. Two implementers can pick
different rounding, and any proof that relies on `mod` or `/` (bounds,
capacities) need not hold at run time.

Options: specify executable `/` and `mod` as Euclidean (to match §5.2) and
`rem` as truncating, or specify truncation and change §5.2 to match.
