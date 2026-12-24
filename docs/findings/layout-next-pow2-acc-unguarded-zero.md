# `next_pow2_acc` in `lemmyi/layout.demand` diverges on `acc == 0`

`lemmyi/layout.demand` (lines 13–18) defines `next_pow2_acc` with a `decreases` measure that does not hold when `acc == 0`:

```lemmy
def next_pow2_acc(target : Nat, acc : Nat) → Nat
  decreases (if target > acc then target - acc else 0)
{
  if acc ≥ target then acc
  else next_pow2_acc(target, acc * 2)
}
```

When `target > 0` and `acc == 0` (for example, `next_pow2_acc(5, 0)`), `acc ≥ target` is false and the recursive call evaluates `next_pow2_acc(5, 0 * 2)` = `next_pow2_acc(5, 0)` forever with unchanged measure `5`. Although the sole caller `next_pow2` (line 21) passes `acc = 1`, `next_pow2_acc` itself carries neither a precondition `requires acc ≥ 1` nor a zero guard, so a sound termination checker cannot discharge its `decreases` obligation.

Implementation note:

- Under `docs/rules/README.md`, `lemmyi/` is part of the normative contract and is not edited by implementers.
- The compiler's own copies (`ir_next_pow2_acc` at `lemmyc/ir.lemmy:723–729` and `chk_next_pow2_acc` at `lemmyc/check.lemmy:22–28`) have been updated with `if acc == 0 then 1` so their `decreases` obligations verify cleanly.
- In `lemmyc/prover.lemmy`, unguarded multiplicative `decreases` steps (`lo * d` without `lo > 0`) are strictly rejected; for `lemmyi/layout.demand:next_pow2_acc`, the prover does not claim `Proved` (`grounded := false`, zero CIC artifacts) and instead records `PrvTier.Sorry`, which remains blocked by `--deny=sorry` and `status --evidence` until the contract is updated.

Fix: add `requires acc ≥ 1` to `next_pow2_acc` in `lemmyi/layout.demand` (lines 13–18), or guard zero at the start of the body (`if acc == 0 ∨ acc ≥ target then acc`, or `if acc == 0 then 1 else if acc ≥ target then acc ...`).
