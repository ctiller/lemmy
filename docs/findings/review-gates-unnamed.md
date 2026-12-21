# Gate time is compared over gates the rules do not name

`docs/rules/review.md` says "a review that runs gates runs them on `main`
too" and counts "the gates take significantly longer" as worse. Nothing in
`docs/rules/` says which commands the gates are, when a review must run
them, or under what conditions; the only other use is the record's
`gates:` line.

Reviewers have read that line differently. Of the 70 records on `main` at
f81315f, 30 report `make check`, 14 `make -j2` or `-j4`, 6 state that full
`make check` was not run and report selected demand files, and 20 name no
make target. On one host at f81315f, serial `make check` from a clean tree
took 390 s, `make check-streams` 1.5 s, and one selected demand file
0.46 s.

So the rule accepts a change that adds a slow demand to `make check`
whenever its reviewer times a selection or runs nothing: the regression
the rule exists to catch lands unmeasured. A gate the change adds cannot
run on `main` at all.

Undecided; options include:

* name the gate commands and conditions (clean or rebuilt, serial or
  `-j`) and say which changes must have them timed;
* keep reviewer-chosen gates and say gate time is judged only over what
  ran, run identically on both sides;
* require the full gates on both sides only when a change alters a gate
  input.
