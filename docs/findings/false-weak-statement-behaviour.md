# What a build does at a false fuzzed, assumed or open statement

`SPEC.md` accepts programs whose partial operations rest on evidence that
can be false at run time (§8.2), and `--deny` is optional. Evidence:
`%r = udiv %a, %b 🎲` reached with `%b = 0`. In `lemmyi` that is stuck
(§8.3).

§8.4 exempts `lemmyc` only for "a false statement that a `facts := Any`
build was told it could rely on". Under `facts := Proved` (§9.3) nothing
is exempt, so the emitted code must show "a behaviour `lemmyi` allows",
and stuck is "not a behaviour". Readings:

* the back end inserts a check and traps: contradicts §3 "There are no
  implicit checks";
* it emits the bare instruction: the hardware fault or wrong value is not
  a `lemmyi` behaviour, so the theorem is false;
* the theorem is conditional on the hypotheses of §8.2: then `Proved` and
  `Any` promise the same, and the `facts` exception says nothing.

§9.4 sharpens it: GPU code may not trap, statements may be *fuzzed*, yet
"every access carries a proof" and no bounds check is emitted. A fuzzed
bounds statement is not a proof.

Also "No instruction has undefined behaviour" (§3) needs the qualifier
that this holds only where every statement is proved or checked.
