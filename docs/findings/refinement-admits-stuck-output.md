# The compiler's statement does not rule out code the model is stuck on

`SPEC.md` §8.5: "An instruction or construct the model does not cover
makes the model stuck, and the refinement proof shows compiled code is
never stuck", hence "What is not modelled cannot be emitted."

The statement proved (§8.4) is: "every behaviour of the emitted bytes on
the target's machine model is a behaviour `lemmyi` allows for the source
program". What a behaviour is, is not defined for either side. For
`lemmyi`, "Stuck is not a behaviour" (§8.3).

Evidence: a back end that emits one unmodelled opcode for every program.
If stuck is not a behaviour of the model either, the emitted bytes have
no behaviours and the inclusion holds vacuously; the back end has the
type §8.4 asks for ("`lower … to` accepts any definition of that type").
The same question arises for output that loops forever without events
when the source returns: nothing says whether divergence is a behaviour.

Two implementers state different theorems: one adds "and the emitted code
is never stuck", one does not; one compares traces of events only, one
also termination and the final outcome.

Fix when clear: define behaviour (event trace plus outcome, with
divergence and stuck as outcomes), and make model-stuck a behaviour that
`lemmyi` never allows.
