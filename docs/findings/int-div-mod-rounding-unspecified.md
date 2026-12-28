# Executable `Int` `/` and `mod` rounding is unspecified

`docs/SPEC.md` §2.3 item 1 names both `rem` and `mod` for shells and
specs, but no contract file specifies how executable `Int` `/`, `mod`,
and `rem` round (or behave for divisor `0` or negative divisors).
`docs/spec/05-proofs-and-evidence.md` §5.2 item 3 fixes Euclidean
`div`/`mod` for proofs only (`0 ≤ a mod c < c` for `c > 0`).

Because executable rounding is absent from the spec, two conforming
implementations can choose different rounding modes, and a truncating
implementation would break soundness against §5.2 proofs:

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

`lemmyc` currently implements Euclidean `/` and `mod` (matching §5.2)
and truncating `rem`, with `0` on a zero divisor: at `-O0`, `-O1`, and
`-O2`, `g(-3)` evaluates to `2` (satisfying `g_lt`), `(-7) / 2 = -4`,
`(-7) mod 2 = 1`, and `(-7) rem 2 = -1`. However, the spec does not
require this choice, so another implementer could choose truncating `/`
and `mod` (giving `g(-3) = 6`, violating the kernel-checked `g_lt`, and
`(-7) / 2 = -3`).

Options: specify executable `Int` `/` and `mod` as Euclidean (matching
§5.2) and `rem` as truncating toward zero (plus divisor-zero behavior),
or specify truncation and change §5.2 to match.
