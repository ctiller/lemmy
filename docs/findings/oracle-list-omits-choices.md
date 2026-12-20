# §8.3's oracle list still omits choices the language leaves open

`SPEC.md` §8.3: "The **oracle** supplies every choice the language leaves
open", followed by a list (thread, allocation address, fresh bytes, load
message, store placement, promises). The earlier finding asked for the
list to be complete; these are still without a source:

* `%c = cpu.has X86.Avx2` (§3.2). Its result depends on the processor.
  It is not in §3's list of pure instructions ("in full … exhaustive for
  scalars"), not an event (§8.3 lists `Sys` and `Foreign` requests
  only), and not an oracle choice. What `lemmyi` returns is unstated.
* The address `%f = addr f as %c` yields (§3) and the address of a
  `global` (§10.5). Both are observable: a `fnptr` or `ptr` stored to
  memory can be read back as an integer through an `encode`/`decode`
  lemma (§4.1), and `ptrtoint` applies to the second. If `lemmyi` fixes
  them, `lemmyc` must place code and data at those addresses; if not,
  they are choices.
* The NaN a GPU float instruction returns (§9.1 "leave it open").

Fix when clear: add them to the list, or state that `cpu.has` is answered
by the environment as an event and that code and global addresses are
parameters of the configuration.
