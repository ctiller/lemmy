# Irreducible-loop dominance demand converges in a single pass

`lemmyi/check/layout_ssa.demand` (lines 489–534) adds pure `CoreProgram`
dominance checks covering diamonds, irreducible two-entry loops, and
unreachable blocks. In both irreducible-loop cases (`entry → {left, right}`,
`left → {right, exit}`, `right → {left, exit}`), `entry` has direct edges to
both `left` and `right`, so `compute_doms_with_map` in `lemmyi/layout.demand`
(lines 951–975) computes the final `idom` values on pass 1 (`idom[left] = 0`,
`idom[right] = intersect(0, left) = 0`, `idom[exit] = intersect(left, right) = 0`).
In addition, the pure diamond check (lines 511–517) tests only acceptance, not
non-dominated cross-branch use.

Mutating `lemmyi/layout.demand` line 951 from `for _ in 0 .. (rpo.length + 1)`
to `for _ in 0 .. 1` still passes all 11 demands in
`lemmyi/check/layout_ssa.demand` (including line 490), while accepting an
invalid irreducible SSA program where `entry → {left, right}`, `left` defines
`%x` and jumps to `mid`, `mid` uses `%x` and branches to `{right, exit}`, and
`right` branches to `{mid, exit}` (`lemmy0` exits 0 under the 1-pass mutation;
unmodified `lemmy0` rejects it with exit 1).

Add a pure `CoreProgram` negative dominance case to
`lemmyi/check/layout_ssa.demand` in which a loop block is bypassed through a
retreating RPO edge (such as the `entry`/`left`/`mid`/`right`/`exit` graph
above, requiring at least two Cooper-Harvey-Kennedy passes to converge), and a
pure `CoreProgram` negative diamond case.
