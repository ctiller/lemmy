# Three sentences still deny the undefined behaviour §8.4 now names

`SPEC.md` §8.4: a false fuzzed, assumed or open statement "is the one form
of undefined behaviour Lemmy has"; §8.2 calls it "the one way a Lemmy
program can go wrong". §3 was qualified to match ("Given its proof …").
These were not:

* §5.1: "a well-typed function never performs an undefined operation".
* §9: "What remains is the erased core, with no undefined behaviour".
* §8.3: stuck "is what typing rules out", and §7: "well-typed programs
  have no data races by construction".

Evidence: `%r = udiv %a, %b 🎲` in a function that otherwise checks. The
commit is accepted (§10.3: only a counterexample rejects), so the
function is well typed in the sense of §0 "A commit that type-checks is
accepted". Called with `%b = 0` it performs an undefined operation and
its erased core has undefined behaviour. A `load … by 🎲` on a shared
address gives a race the same way.

§8.3 defines "well typed" as theorem (2) existing and the kernel
accepting it. With hypotheses for unproved statements (§8.2) that
theorem exists for the function above, so the two uses of "well typed"
agree and the sentences are false as written.

Fix when clear: qualify each with "where every statement it rests on is
proved", as §3 now is.
