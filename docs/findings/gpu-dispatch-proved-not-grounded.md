# GPU: the entry's preconditions need only be proved, not grounded

`SPEC.md` §9.4: `lower` refuses a function "unless every statement in it
and in everything it reaches is *grounded* (§8.4)", so that "the back end
emits none of the robustness checks". §8.4: grounded includes, "for a
function's ghost parameters, what every caller supplies", and "*proved*
alone is relative to its hypotheses".

For the entry, §9.4 says its "ghost parameters are discharged by the host
at `dispatch` (§9.5), on the CPU, where they may be proved or checked with
`⚠️`, and not otherwise." Proved, not grounded. Evidence, on the host:

```
have %h : %n.toNat ≤ %buf.length := 🎲
dispatch @saxpy_spv … ghost (by exact split_of %h) …
```

The ghost argument's statement, closed over `%h`, is proved. The shader's
accesses are grounded given its parameters, no clamp is emitted, and when
`%h` is false the shader reads out of bounds. This is the pattern the
deleted finding named, moved one call up.

Second, `lower` is a constant initialiser (§9.2) and cannot see callers:
whether "every statement … is grounded" at `lower` includes the entry's
parameters, and what `dispatch` knows of them when the bytes are
"opaque", is not said. The linear `Slot %id` has the same question: the
proof "that it splits" is a statement on the host.

Fix when clear: `dispatch` requires its ghost arguments and split proof
grounded (or checked), and `lower` checks everything but the entry's
parameters.
