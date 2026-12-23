# `layout_check_exact` reuses `round_up` without verifying alignment bounds

`lemmyi/check/layout_ssa.demand` independently specifies `type_stride` rounding (line 70) and `next_pow2` (line 82), but `layout_check_struct_meta` (line 35) and `layout_check_exact` (lines 98, 114) call `round_up` from `lemmyi/layout.demand` (lines 25–30) without checking that each rounded offset `off` satisfies `cur ≤ off ∧ off < cur + fa ∧ off mod fa == 0` or that struct size `sz` satisfies `end_last ≤ sz ∧ sz < end_last + exp_al ∧ sz mod exp_al == 0` (`docs/spec/01-core.md` §1.2).

Observed under `lemmy0 --check-demands`:

- Mutating `round_up(n, a)` in `lemmyi/layout.demand` to return `8` when `n == 1 ∧ a == 4` shifts field 1 of `{ i1, i8 @align(4), i16 }`, `{ i1, i8 @align(4) }`, and 32-bit `{ i8, iptr }` from offset `4` to offset `8`, yet passes all 11 demands in `lemmyi/check/layout_ssa.demand` and all 51 demands across `lemmyi/check/{grammar,store,layout_ssa,ops_float,rc11_concurrency,c99_refinement}.demand`. Because no valid `CoreType` has `type_size == 1 ∧ type_align == 4` under that mutation, `type_stride` never calls `round_up(1, 4)` and the universal demand at `lemmyi/check/layout_ssa.demand:165` holds for every valid `CoreType`.
- Mutating `round_up(1, 4)` to return `1` (placing `@align(4)` and 32-bit `iptr` fields at unaligned offset `1`) likewise passes all 51 core demands at Stage 0 because no Stage-0 struct has `end_last == 1` with alignment `4`.

Fix: assert `cur ≤ off ∧ off < cur + fa ∧ off mod fa == 0` for every field offset and `end_last ≤ sz ∧ sz < end_last + exp_al ∧ sz mod exp_al == 0` for struct size in `lemmyi/check/layout_ssa.demand`, or add a universal `round_up` demand (`a ≥ 1 → (let r = round_up(n, a); n ≤ r ∧ r < n + a ∧ r mod a == 0)`).
