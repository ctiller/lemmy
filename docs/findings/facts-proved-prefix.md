# Under `facts := Proved` compiled code can diverge before `lemmyi` is stuck

`SPEC.md` §8.4: with a false unproved statement and `facts := Proved`,
"the emitted code's behaviour agrees with `lemmyi`'s up to the step at
which `lemmyi` gets stuck. Nothing before that point is disturbed, because
no pass was allowed to reason from the unproved statement." It also says
`lemmyi` gets stuck "at the instruction it was supposed to justify".

A weak proof term may stand in any proof position, including a ghost
argument (§8), which justifies no instruction of its own. Evidence:

```
fn @f(%a : i64, %b : i64) ghost (%h : %b ≠ 0) → ret(%r : i64) / { Sys }
{ entry: call Sys.write(...)
         %r = udiv %a, %b by %h
         ret(%r) }

  %r = call @f(%a, %b) ghost (🎲) ...        ; in @g
```

Inside `@f` the `udiv` statement closes to `∀ a b, b ≠ 0 → b ≠ 0`, which
is proved. §9.3 lets a `Proved` pass reason from proved statements, so it
may compute the quotient before the write. Run with `%b = 0`: the emitted
code faults before the write; `lemmyi` writes, then is stuck at the
`udiv`. Behaviour before the stuck step differs. The same happens within
one body through `have %h : P := 🎲`.

Options: the guarantee runs only up to the step where the false
statement's own site (the call, the `have`) is reached; or a `Proved` pass
may use a proved statement only where none of its hypotheses rests,
anywhere in the program, on an unproved one.
