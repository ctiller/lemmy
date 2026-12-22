# "Run after `make clean`" does not say once or before each gate

`docs/rules/review.md` says "The gates are `make check` then
`make check-streams`, run after `make clean` and without `-j`", and
compares the time the gates take together. "Without `-j`" applies to each
command; "after `make clean`" can be read the same way, or as once before
the pair.

At ca3c015 on one host, `make check-streams` took 1.4 s after `make check`
and 84.6 s after its own `make clean`, where it rebuilds what `make check`
had built. With a `make check` that ran for 369 s, the readings give 370 s
and 454 s for one tree. The 10% margin is then 37 s or 45 s, and
`make check-streams` is 0.4% or 19% of the time compared: a change that
adds 40 s to `make check` is declined under the first reading and lands
under the second.

Undecided; options include:

* one `make clean`, then both gates in order;
* `make clean` before each gate.
