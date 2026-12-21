# `make check` passes or fails from run to run on one tree

At f81315f, twelve serial `make check` runs on one host, over
byte-identical inputs and binaries, gave one pass (774 properties) and
eleven failures at two CPU-time guards:

* `lemmyi/check/bootstrap_raw_extracts.demand:48` (2,000 extractions
  through `@lower_lemmy1_quick`, 100 ms guard) was refuted in 5 runs, and
  in 38 of 40 runs of its demand file alone.
* The step running `lemmyi/check/bootstrap_core_parameters.demand` under
  `build/lemmy0-quick` (250 ms guard on the whole file) exited 124 in 6
  runs (4 of them beside an unrelated file comparison), and in 6 of 40
  runs alone. Unguarded, `build/lemmy0` used 0.256–0.260 s of CPU on that
  file.

`docs/findings/bootstrap-raw-call-budget-host-variance.md` names neither;
its two properties passed in all six runs that reached them. The verdict
of the suite therefore reports host timing rather than the tree, and one
gate result cannot tell a regression from an unlucky run.

Give both workloads margin under their guards, or stop deciding
acceptance by CPU time; the choice is the owner's.
