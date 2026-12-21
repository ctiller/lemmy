# File boundary ambiguity has no executable witness

`lemmyi/check/bootstrap_lemmy2_files.demand` tests overlapping productions
on identical spans and ambiguity inside declarations, but never demands
status 6 for two different complete top-level item partitions. The new
`bootstrap/lemmy2/README.md` promises that result from `@file.index`.

Independent review tried 117 combinations of multiline `let`, conditional,
quantified, proof, resource, form and declaration inputs. They returned
success or no complete file; none reached status 6. The overlap and local
ambiguity tests therefore do not establish the different-boundaries claim.

Supply a valid source with two distinct complete partitions under
`lemmyi/grammar.demand`, explain both partitions, and add an acceptance demand
for `(none,6,0)`. If such partitions are impossible under this grammar,
state and justify that limitation instead of presenting status 6 as an
exercised behavior. Until then, this behavior is unsupported.
