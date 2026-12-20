# *Fuzzing* and *refuted* are missing wherever states are acted on

`docs/SPEC.md` §8.2 now has six states, "strongest first": proved, fuzzed,
fuzzing, assumed, open, refuted. The lists that act on states have the
old four:

* §8.2 `--deny open,assumed,fuzzed,checked`; §10.4 `--deny open,assumed`;
* §8.2, §8.4: "fuzzed, assumed and open statements appear as
  hypotheses", a program "may rest on statements that are fuzzed,
  assumed or open";
* §9.3: `facts := Any` adds "fuzzed, assumed and open statements";
  `trust := mebro` adds "passes whose statements are fuzzed";
* §8.7 "assumed, fuzzed or open"; §10.4 `lemmy status`, and the
  burndown's "open, assumed, fuzzed, proved".

Evidence: `%i1 = add.nuw %i, 1 🎲`, built a second after the commit. Its
state is *fuzzing*.

* `--deny fuzzed`: refused (fuzzing is weaker) or built (not named)?
* Is it a hypothesis of the function's theorem? May an `Any` pass reason
  from it? Does `mebro` take a pass whose statement is still fuzzing?
* `needs 🎲` (§8.6, "at least `E`"): is `E` fuzzed or fuzzing?
* Burndown: which column? A demand fuzzed on Monday and refuted on
  Friday is, by "the best evidence that had arrived" (§10.4), fuzzed
  for ever.

§8.1 also: "Too few samples surviving the hypotheses is reported the
same way, as a bug". Whether that statement is then refuted (so every
build is refused), fuzzed (budget spent, no counterexample, which is the
table's definition) or still fuzzing is not said.

Fix when clear: say in each list whether fuzzing counts as fuzzed; give
refuted a place in the burndown and in "best evidence"; state the state
of a statement its generator cannot reach.
