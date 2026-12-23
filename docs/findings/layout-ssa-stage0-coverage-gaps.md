# Stage-0 layout coverage demand misses four edge cases

`lemmyi/check/layout_ssa.demand` (lines 170–269) adds Stage-0 coverage over `layout_check_exact` for cases `gen_core_type` omits (`docs/spec/01-core.md` §1.2), but leaves four Stage-0 blind spots (covered universally by line 165):

1. All `align_override` structs (`aligned_struct_ty`, `align_trail_ty`, `field0_align_ty`) put `align_override := 4` on `CoreType.I8` (`natural_align == 1`), never on a field with `natural_align > 1`.
2. The only 1-lane vector in `padded_cases` is `CoreType.Vec(1, CoreType.I8)`, where `align(i8) == 1`, leaving `align(⟨1 × E⟩) == align(E)` untested against `1`.
3. No `PackedStruct` case in lines 170–269 has a direct `CoreType.I1` field (line 243 nests `I1` inside `Struct`; line 290 tests `decode_val` only).
4. Hardcoded values in lines 225–240 (`iptr_v0`/`iptr_v1`, `Vec(2, I128)`) have all-zero upper halves (upper 32 bits of 64-bit `iptr`; upper 64 bits of `i128`).

Observed under `lemmy0 --check-demands` against mutated `lemmyi/layout.demand`:

- Ignoring `align_override` when `type_align(w, f.ty) > 1` passes all 51 demands across `lemmyi/check/{grammar,store,layout_ssa,ops_float,rc11_concurrency,c99_refinement}.demand`.
- Returning `1` from `type_align` for `CoreType.Vec(1, e)` passes all 51 core demands.
- Encoding a direct `CoreType.I1` value `0` in `PackedStruct` as `[2]` passes all 51 core demands.
- Zeroing the upper 8 bytes of `CoreType.I128` in `Vec` or upper 4 bytes of 64-bit `IPtr` in `Array` in `encode_pad_at` passes all 11 demands in `lemmyi/check/layout_ssa.demand`.

Fix: in `lemmyi/check/layout_ssa.demand` (lines 170–269), add a field with `natural_align > 1` and `align_override > natural_align` (e.g., `i16 @align(8)`), test `Vec(1, CoreType.I32)`, add `PackedStruct([CoreType.I1, CoreType.I16])` with `i1` values `0` and `1` to `padded_cases`, and give `Vec(2, I128)` and 64-bit `iptr_v0`/`iptr_v1` non-zero upper bytes.
