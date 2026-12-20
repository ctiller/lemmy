# `refines S under H`: "the same answers from outside" to different questions

`SPEC.md` §8.6: a sketch over a traced capability is a script, "a function
of" the answers. "`refines S under H` requires that, given the same
answers from outside, the implementation's events and the sketch's fold
to the same observation under `H`". "Under `BufferedTrace` it may write
once what the sketch writes in three pieces, or the reverse."

When `H` lets the two perform different operations, they ask different
questions, and "the same answers" has no meaning. Evidence:

```
sketch two : Unit → i32 / { Stdio }
   := fun () => let a := write_out "ab"; let b := write_out "cd"; b
demand fn @f () → (r : i32) / { Stdio }  refines two under Stdio.BufferedTrace
```

An implementation that writes `"abcd"` once receives one answer; the
sketch's result is its second. Readings: answers are matched by position
(then which answer is `b`?), by operation (none matches), or the sketch
may not use an answer whose operation `H` lets the implementation merge
(a rule not given). An implementation that retries a short write performs
extra operations only for some answers, and the same question arises.

`hello` avoids this only by discarding `write_out`'s answer.

Options: under `H`, quantify separately over the answers each side
receives and require agreement only when `H` relates them; or require
the sketch's result and later operations to be independent of answers
`H` does not preserve, checked when the demand is committed.
