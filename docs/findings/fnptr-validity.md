# Nothing says when a `fnptr` may be called

`SPEC.md` §3: "No instruction has undefined behaviour." §2 gives
`fnptr S`, says a pointer "is an address and nothing else", and allows
`bitcast … to T`, `inttoptr` and loading any type from memory. §5.3 gives
`%p = addr f` and passes `fnptr` values "as ordinary arguments".

No section lists an indirect call instruction, or what a caller presents
to show the address holds a function of signature `S`. Evidence:

```
%f = bitcast %x to fnptr S      ; %x : i64, any bits
call %f(...)
```

Either this is accepted, and the step is stuck in a well-typed program,
or it is rejected by a rule the spec does not state. A `fnptr S` loaded
from memory through a reinterpreting `encode`/`decode` lemma (§4.1) raises
the same question.

Options: `fnptr S` values arise only from `addr` and no cast or decode
produces one; or an indirect call takes a proof or persistent resource
that the address is code of signature `S`.
