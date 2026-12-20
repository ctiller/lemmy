# A run with endless events has no outcome, so it is not a behaviour

`SPEC.md` §8.3: "A **behaviour** is the trace of events together with an
outcome: *returned* …, *trapped*, *unwound* …, *diverged* (runs forever
with no further event), or *stuck*." §8.4 proves "every behaviour of the
emitted bytes … is a behaviour `lemmyi` allows".

A run that performs events forever reaches none of the five outcomes:
*diverged* is defined as no further event. Evidence:

```
loop: call Sys.write("a") ; jmp loop        ; source
loop: write "b" ; jmp loop                  ; emitted
```

If only runs with an outcome are behaviours, the emitted program has
none and the inclusion holds vacuously, the hole the deleted finding on
stuck output named, left open for servers and every other program that
does not stop. If such runs are behaviours, the definition does not say
what they are (an infinite trace, or every finite prefix). Two
implementers state different theorems.

The outcome list also differs from the event list in the same section,
where a final outcome is "`ret`, `trap`" and unwinding out of the program
is not an event.

Fix when clear: a behaviour is a finite trace with an outcome or an
infinite trace; or make every finite prefix of a run's trace a (partial)
behaviour.
