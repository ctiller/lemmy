# §10.3 still accepts what §5.5, §8.1 and §8.2 now reject

`docs/SPEC.md` §10.3 step 2: "Otherwise its tactic script or `🎲` runs, under
a time budget. A tactic failure does not reject the commit: the statement
is recorded as **open** (§8.2). A fuzzing counterexample does reject it".

Added by this change:

* §8.2: "Only a demanded statement can be open (§8.6); a site in a
  function body always carries evidence someone chose (§5.5)".
* §5.5: when nothing is found "The commit is rejected"; `auto` has "a
  step budget rather than a time limit".
* §8.1: "The commit does not wait"; a counterexample "is a bug against
  the branch", not a rejection.

Evidence: commit `%r = udiv %a, %b by tac` where `tac` fails. §10.3:
accepted, open. §8.2: it cannot be open. Commit a `🎲` whose first sample
is a counterexample: §10.3 rejects, §8.1 accepts and files a bug.

Remnants of the same kind: §5.4 `eval`, "One left unproved is recorded
as open, as anywhere else"; §10.1, "supplying a proof for an open
obligation"; §8.1's example, "fuzz the no-overflow claim at commit". A
pure `theorem` whose tactic fails is covered by neither rule.

The owner's recorded answers: for a proof the daemon cannot complete, "a
tactic fails or times out", "Accept, record as open"; later, for an
*omitted* side condition automation cannot prove, "reject the commit and
request a fuzz token". Extending rejection to written tactics was the
author's addition, reported to the owner and not answered.

Options: a written tactic that fails still leaves its statement open,
and §8.2 and §5.5 are narrowed to omitted proofs; or every unproved body
site rejects, and §10.3, §5.4 and §10.1 are brought into line. Either
way §10.3's fuzz sentence and time budget go.
