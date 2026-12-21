# Raw-call lowering does not reproducibly meet the CPU guard

`lemmyi/check/bootstrap_raw_calls.demand:78` requires a 10,000-call function
with a forward callee to lower within the 100 ms CPU guard supplied by
`lemmyi/check/bootstrap_calls.demand`. Two isolated selections of the new
demand file failed at this property. A later isolated selection passed all
11 properties without source changes.

An independently generated equivalent input repeatedly exited 124 through
the guarded candidate. Six unguarded candidate runs consumed approximately
165–182 ms of child CPU time. The same input also exceeded the guard using
the lowerer compiled from main, so these observations do not establish a
performance regression. The existing 10,000-instruction property at
`lemmyi/check/bootstrap_raw_types.demand:176` likewise failed on both versions.

The new functionality has passing independent execution checks, but its
timing evidence varies on the review host. Preserve the owner's fast-iteration
target: optimize the measured path or specify reproducible benchmark
conditions and establish the guard under those conditions. Do not count
only the successful rerun as evidence that the bound consistently holds.
