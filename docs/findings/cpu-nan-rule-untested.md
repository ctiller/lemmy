# Untested: that CPU targets return a NaN that is a function of the operands

`docs/SPEC.md` §9.1: "On a CPU target the NaN rule is a function from an
operation and its operands, in order, to the NaN returned, so float
instructions are pure (§3)", and "The CPU rules themselves are not yet
written down; they are to come from the machine fuzzer (§8.5)". §3 rests
the transparency of every float instruction on it, and §3.2 adds that a
back end may split or scalarise a vector "with identical results".

This is a claim about `X86_64` and `Aarch64` processors. Two reviews
could not attack it: nothing in the tree states the rule for either
target, and no processor manual was consulted. It is unsupported until
someone checks, per target and per instruction (`fadd`, `fmul`, `fma`,
`sqrt`, `fptrunc`, …):

* which operand's payload is propagated when several are NaN, and that
  it depends on nothing but the operation and operand order;
* whether the scalar and vector encodings of one operation agree;
* that `lemmyi`'s own float arithmetic (§9.6) returns the same.

The machine fuzzer of §8.5 is the stated means; no recording exists yet.

Fix when checked: state each CPU target's NaN rule in §9.1, or make it a
field of the float mode with the constraints `lemmyc` must respect.
