# An `axiom` has no site, and "proved" over one is neither grounded nor not

`SPEC.md` §8.2: *proved* means "the kernel accepted a term" and cannot be
false at run time; *assumed* covers "`sorry`, an `axiom`, an `extern`
signature". §8.4: each unproved statement "has a **site**: the program
point where the weak evidence is written", under `facts := Proved` code
agrees with `lemmyi` "up to the step at which the run first reaches the
site of a false statement", and a statement is grounded when it and
"every hypothesis in scope at its site", and callers' arguments, are
proved.

Evidence:

```
axiom ax : ∀ b : BitVec 64, b ≠ 0
  call Sys.write(...)
  %r = udiv %a, %b by (ax %b)
```

The kernel accepts the term, so the `udiv` statement is proved, and no
hypothesis in scope is unproved, so by the definition it is grounded: a
GPU `lower` accepts it (§9.4). `ax` is written at no program point, so no
step "reaches its site"; a `Proved` pass may hoist the division above the
write, and the prefix guarantee has no prefix to name. An `extern`
signature and the assumed weak-memory theorems (§7.1) are the same.

The other reading, that any axiom in a proof makes it not grounded,
catches `propext`, `Classical.choice` and `Quot.sound`: then almost no
statement is grounded, and `--deny assumed` (§8.4, required of a released
`lemmyc`) rejects ordinary proofs.

Also §8.2's table says a proved statement cannot be false at run time,
and §8.4 says that is what grounded means and proved does not.

Options: grounded also requires every axiom the term uses to be on a
stated list; give axioms and `extern` signatures a site (program start,
the call); say which of Lean's axioms count as assumed.
