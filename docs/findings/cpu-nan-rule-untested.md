# Untested: that CPU targets return a NaN that is a function of the operands

`SPEC.md` §9.1: "On CPU targets the NaN rule is a function of the
operands, so float instructions are pure (§3)". §3 rests the transparency
of every float instruction on it, and §3.2 adds that a back end may split
or scalarise a vector "with identical results".

This is a claim about `X86_64` and `Aarch64` processors. The review could
not attack it: nothing in the tree states the rule for either target, and
no processor manual was consulted. It is unsupported until someone
checks, per target and per instruction (`fadd`, `fmul`, `fma`, `sqrt`,
`fptrunc`, …):

* which operand's payload is propagated when several are NaN, and whether
  that depends on operand order, since instruction selection may commute
  operands or choose between an SSE and a fused encoding;
* whether the scalar and vector encodings of one operation agree;
* what a `lemmy0`-built `lemmyi`, running through a C compiler (§9.6),
  returns for the same inputs.

The machine fuzzer of §8.5 is the stated means; no recording exists yet.

Fix when checked: state each CPU target's NaN rule in §9.1, or make it a
field of the float mode with the constraints `lemmyc` must respect.
