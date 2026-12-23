# `compute_doms` ignores its `reach` parameter and label-map helpers assume distinct labels

`lemmyi/layout.demand` defines `compute_doms(blocks : List[Block], reach : Set[Nat]) → List[Set[Nat]]`
(lines 1001–1004) with `let _ = reach`, silently discarding its `reach`
parameter and recomputing full reachability via `compute_doms_with_map`. Both
`compute_reachable` (lines 835–863) and `compute_doms` also rely on
`build_label_map` (lines 827–833), which maps each block label to its last
index rather than matching every block carrying that label, without stating a
distinct-labels precondition.

Compiled differential execution against `main` (`8be4165`) observed two
disagreements on direct calls:

- On `blocks = [e: jmp b1, b1: jmp b2, b2: ret(0)]` with `reach = {0, 1}`,
  `compute_doms` returned `[{0}, {0, 1}, {2}]` on `main` and
  `[{0}, {0, 1}, {0, 1, 2}]` after the change.
- On duplicate-label `blocks = [e: jmp a, a: ret(1), a: ret(2)]`,
  `compute_reachable` returned `{0, 1, 2}` on `main` and `{0, 2}` after the
  change.

`check_fn_dominance_and_ssa`, `check_program`, and
`lemmyi/check/layout_ssa.demand:299` are unaffected because they reject or guard
against duplicate block labels first, and `compute_doms` currently has no
callers in the tree.

Either remove unused `compute_doms` (or drop its unused `reach` parameter, or
filter edges/roots by `reach` so the parameter takes effect), and either state
a distinct-labels precondition on `compute_reachable`/`compute_doms` or map
each label to all matching block indices if direct callers without
distinctness checks are intended.
