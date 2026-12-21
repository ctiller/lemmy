# Long conditional chains exceed the bootstrap translation budget

`docs/spec/08-codebase-and-bootstrap.md` §8.4 requires `lemmy0` to call the
compiled normative `check_program` directly. The block-table overflow is
fixed, but translating long conditional chains still misses the owner's
20 ms target and the existing 250 ms regression CPU guard.

`lemmyi/check/known_bootstrap_block_validation.demand` records the original
140-conditional, 281-block workload. It is excluded from `DEMAND_SRCS`
while this finding remains open. `lemmyi/check/bootstrap_blocks.demand`
checks that workload's parsed AST and separately checks complete translation
of 262 blocks with a small reachable component.

A bounded phase probe on a 65-conditional version measured 158 ms for
normative grammar recognition, 25 ms for token adaptation, 2 ms for the AST,
396 ms for normative `check_program`, and 1 ms for C emission. The original
140-conditional probe exhausted a 900 ms CPU guard during validation.
`lemmyi/layout.demand`'s `reach_step` and `dom_step` repeatedly scan blocks;
the current generated execution allocates intermediate lists and closures.

Optimize compilation/runtime execution while preserving normative calls.
A replacement checker tested for sampled equivalence does not satisfy the
direct-call requirement. Neither relaxing the guard nor treating the
excluded demand as passing evidence resolves the performance limitation.
