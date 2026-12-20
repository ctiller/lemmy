# `needs 🎲 100000`: the number has no stated meaning

`SPEC.md` §8.6's example demands

```
demand theorem parse_total : … 
   needs 🎲 100000
```

The table says a `needs E` demand is met when the statement's "evidence
state is at least `E` (§8.2)", and "`needs 🎲` is met by a fuzz record or
by a proof". §8.2's states are proved, fuzzed, assumed, open; a sample
count is not part of a state. §8.1 spells the budget `🎲(samples := n)`,
a different syntax.

Evidence: the statement is fuzzed with `🎲(samples := 1)`. Its state is
*fuzzed*, so by the table the demand is met; by the example's evident
intent it is not. A record made with a custom `gen := g` that samples one
point raises the same question.

Options: the number is a minimum sample count the fuzz record must show
(and the generator is constrained how?); or it is a hint with no effect
on whether the demand is met. Either way one spelling.
