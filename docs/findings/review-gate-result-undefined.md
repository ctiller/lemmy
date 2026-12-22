# "The same result" does not say when two failing runs are alike

`docs/rules/review.md` counts a change worse when "the gates together take
more than 10% longer than on `main`, comparing only runs that end with the
same result". It never says what a result is: pass or fail, or also where a
failing run stopped. `make` stops at the first failing step and exits 2
wherever that is, so the two readings part whenever both sides fail.

A change to `docs/rules/review.md` and `docs/findings/` alone left all 111
files the build keeps byte-identical to ca3c015. Both gates together, as
the rule names them, on one host:

| pair | `main` | change |
|---|---|---|
| first | 311.4 s, failed: exit 124 in the `lemmyi/check/bootstrap_core_parameters.demand` step | 369.0 s, failed: `lemmyi/check/bootstrap_raw_extracts.demand:48` refuted |
| second | 370.3 s, failed: the same property | 370.5 s, failed: the same property |

Read as pass or fail, the first pair ends alike and the change is 18.5%
slower: decline. Read as where the run stopped, the first pair cannot be
compared and the second differs by 0.07%. A fifth run over the same inputs
stopped at a third place, `lemmyi/check/bootstrap_raw_types.demand:202`,
after 361.6 s.

Under the second reading the first pair left nothing to compare, and the
rule does not say what a review does then; the second pair above was run
by the reviewer's choice.

Undecided; options include:

* compare only passing runs;
* compare failing runs too when they stop at the same step or property;
* with either, say what a review does when no pair ends alike: repeat the
  runs, or record that time was not compared.
