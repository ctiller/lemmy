# `⚠️` over "computable pure-layer functions" has no meaning in `lemmyi`

`SPEC.md` §8.1: a reflectable statement may use "computable pure-layer
functions over machine values (which `lemmyc` compiles like any other
pure definition, §8.4)", and `⚠️` "is sugar for computing `e`, branching
on it … It is code."

§8.3: `lemmyi` defines the language and "interprets the **erased core**:
SSA with machine values, memory, capabilities and threads". §8.4:
`lemmyc` compiles pure definitions "to the erased core" and is correct
relative to `lemmyi`.

Evidence: `%r = udiv %a, %b ⚠️` where the statement closes over
`ok : BitVec 64 → Bool`, a recursive pure function. What `lemmyi`
executes at the site is either

* `lemmyc`'s compilation of `ok`, so the language's definition depends
  on the compiler it is the specification of; or
* `ok` evaluated as a pure term, so the erased core contains pure-layer
  terms and is not what §8.3 says.

Either way the check runs in a function whose row may be `{}`, which
"can compute and touch the memory it was handed, and nothing else"
(§6.1), with "no built-in heap" (§4.3). A function "over machine values"
may still build a `Nat` or a `List` on the way; how such values are
"laid out and reclaimed" is open (§11 item 4). Whether that `⚠️` is
rejected, or allocates outside any capability, is not said.

Options: reflectable functions are limited to those that expand to pure
instructions of §3; or erasure inlines a stated, allocation-free
compilation that is part of `lemmyi`'s input, with its own statement.
