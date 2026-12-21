# Seed reader does not satisfy the new parameter-count demand

`lemmyi/check/bootstrap_core_instruction_values.demand:145` requires parsing
1,025 function or block parameters. The indexed reader satisfies it, but the
seed reader still rejects the 1,025th parameter as “too many local types”.

After building this tree, running `build/lemmy0 --check-demands --demand-file
lemmyi/check/bootstrap_core_instruction_values.demand` passes the first 15
properties, then exits 1 at line 145. The same command with `lemmy0-tables`
passes all 17 properties. `make check` selects the indexed reader for this
file, so its passing result does not establish the seed requirement.

`docs/spec/08-codebase-and-bootstrap.md` §8.4 requires the Stage-0 compiler
to execute the acceptance demands. Remove the seed's fixed local-type limit
and verify the parameter-count demand against both readers. This seed limit
predates the change; the new demand exposes it.
