# `⚠️🎲`: "nothing relies on it" against `facts := Any`

`SPEC.md` §8.1: with `⚠️🎲` "the check stays in the code, and the
statement that it never fires is raised and fuzzed. That statement is
reported but nothing relies on it."

§9.3: under `facts := Any` a pass may reason from "fuzzed, assumed and
open statements too". Evidence:

```
%r = shl %a, %n ⚠️🎲          ; built with --facts=Any
```

The raised statement `∀ …, n < N` is fuzzed, so by §9.3 a pass may reason
from it, conclude the false edge is dead, and delete the branch. Then the
check does not stay in the code and the build relies on the statement;
when it is false §8.4 owes nothing about the run. One implementer keeps
the check under every setting, another removes it under `Any`.

Options: statements raised by `⚠️🎲` are excluded from what `Any` may
reason from; or the sentence is limited to `facts := Proved`.
