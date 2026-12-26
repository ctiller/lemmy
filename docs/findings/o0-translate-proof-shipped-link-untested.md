# `-O0` translation proof covers a re-implementation, untested against the shipped translator

`docs/spec/07-targets-and-models.md` §7.4 item 2 requires a `proved`
refinement demand for each `lemmyc` pass under `--trust=verified`.
`lemmyc/proofs/x86_o0_translate.lemmy` proves `tr_translate_fn_sound` and
`tr_translate_fn_sim` (610 obligations verify; three goal and definition
tampers are rejected) about `tr_translate_fn`, a separate functional
translator that its header says matches the shipped `x86_o0_translate_fn`
"line-for-line" over a hand projection `FnDecl → TrFn`.

Neither the match nor the projection is checked: no theorem, demand or test
runs both translators on the same input. The source side of
`tr_translate_fn_sim` is `tr_run_src`, defined in the same file (flat byte
memory, allocas placed at the target's stack addresses by `tr_alloca_rel`,
the same `eb`/`ec` evaluators as the target), not `lemmyi/step.demand`. Reading
operand conversion, pass 1 and frame sizing side by side found no difference,
which is not evidence that they agree.

Until a check that could fail ties `tr_translate_fn` to `x86_o0_translate_fn`
and `tr_run_src` to `lemmyi`, this proof does not support §7.4 item 2 for the
shipped `-O0` translator.
