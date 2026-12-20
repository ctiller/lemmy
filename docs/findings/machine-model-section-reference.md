# §7.1 cites §8.4 for the machine models, which are now §8.5

`SPEC.md` §7.1, "Targets": "The machine models of §8.4 are weak too:
store buffers for `X86_64`, a promising model for `Aarch64`."

This change added §8.5 "Machine models"; §8.4 is "`lemmyc`: the
compiler" and itself points to "(§8.5)" for the models. §8.5 does not
repeat or support the two properties cited (it mentions "store-buffer
flushes" as a tape choice and says nothing of a promising model for
`Aarch64`), so the sentence's claim now has no section behind it.

Fix: cite §8.5 and state there which weak-memory model each CPU target's
machine model uses.
