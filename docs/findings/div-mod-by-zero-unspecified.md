# Pure `Nat`/`Int` division and modulo by zero are unspecified

`docs/spec/05-proofs-and-evidence.md` §5.2 item 3 specifies Euclidean `div` and
`mod` only for positive constant divisors `c > 0` (*"zero, negative, or
non-constant divisors are outside Stage 3"*), while §5.1 elaborates pure
declarations into Lean 4 CIC. No contract file specifies the executable or
prover value of `a / 0` or `a mod 0` for pure `Nat` or `Int` (unlike Core IR
`udiv`/`urem`/`sdiv`/`srem`, which explicitly require a non-zero divisor in
`docs/spec/01-core.md` §1.4.2).

Because `Nat.mod` in CIC (`lemmyc/prover.lemmy`, `lemmyc/kernel.lemmy`) uses
Lean 4's total unary `Nat.divMod` recursion, `Nat.div a 0 == 0` and
`Nat.mod a 0 == a` (preserving `a == b * (a / b) + (a mod b)` at `b == 0`).
Without a written spec rule for `b == 0`, an implementation can plausibly
choose either `a mod 0 = a` (Lean 4 CIC) or `a mod 0 = 0`, causing compiled
code and proved theorems to diverge if `Nat.mod`/`Int.emod` is unfolded at
divisor `0`.

Suggested resolution: specify total pure `Nat`/`Int` division and modulo at
divisor `0` in `docs/spec/05-proofs-and-evidence.md` (`a / 0 = 0`; `a mod 0 = a`
for `a ≥ 0` and `0` for `a < 0`, matching Lean 4 `Nat.mod` and
`Int.emod : Int → Nat → Nat`), or require `b ≠ 0` at executable `/` and `mod`
sites.
