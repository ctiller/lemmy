# "Significantly longer" cannot be decided from the recorded times

`docs/rules/review.md` makes a change worse when "the gates take
significantly longer" and records one time on `main` and one on the
change. It gives no threshold, no rule for noise, and no meaning for the
time of a gate that fails.

A change to `docs/rules/review.md` alone leaves every gate input and every
built file byte-identical to f81315f. Serial `make check`, one host, six
runs per side:

| run | `main` | change |
|---|---|---|
| clean | 390.0 s, passed | 372.2 s, failed |
| rebuilt | 60.5 s, failed | 60.2 s, failed |
| rebuilt | 60.6 s, failed | 61.0 s, failed |
| rebuilt, three times | 0.48 s, failed | 0.48 s, failed |

`make` stops at the first failing step, so a failed run's time is time to
failure: one tree gave 0.48 s, 60 s and 390 s. The first pair alone shows a
pass on `main` and a failure on the change that is 4.6% faster, and the
record's one "the result" does not say which side it reports. The failures
are `docs/findings/check-verdict-varies-on-one-tree.md`. Runs that ended at
the same step agreed within 1.5%; nothing says whether 5%, 50% or 2× is
significant.

Undecided; options include:

* a stated ratio or margin;
* repeated runs per side, significant only outside the spread on `main`;
* reviewer judgment, named as such, with its reasoning in the record;
* times compared only between runs that end with the same result.
