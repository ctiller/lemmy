# `lemmyi/` demands leave endianness, `i1` masking, and `@parse_core` under-constrained

## Contract paths

- `lemmyi/check/layout_ssa.demand` (lines 11–14)
- `lemmyi/check/grammar.demand` (lines 26–35, 47)
- `lemmyi/lemmyi.demand` (`@parse_core`, `is_det_single_thread`)
- `docs/spec/01-core.md` (§1.1–§1.2)

## What is wrong and evidence

1. **Under-constrained encoding/decoding:** `lemmyi/check/layout_ssa.demand` lines 11–14 only demand `decode_val(w, ty, encode_pad(w, ty, v, pad)) == v`. A **big-endian** implementation satisfies this demand, and `decode(i1, [b]) = b & 1` (`01-core.md` §1.2) is never demanded for `b ∉ {0, 1}`.
2. **Under-constrained and redundant `@parse_core` demands:** `lemmyi/lemmyi.demand` (`@parse_core`) ensures only `(res ≠ none) → accepts_core(src)`, and `lemmyi/check/grammar.demand` lines 26–35 check `(@parse_core(w, s) == none) ∨ accepts_core(s)`. A stub returning `none` on non-literal inputs satisfies both universal properties, and lines 30–35 (`mutate_byte_at`) are already subsumed by line 26.
3. **Invalid global type in `grammar.demand`:** Line 47 of `lemmyi/check/grammar.demand` declares `global @buf : { i32, ptr, f64 } mut @align(16) = { -1, @c_puts, 0f64:3ff0000000000000 }` where `@c_puts` has type `fnptr "C" (ptr) → (i32)`, not `ptr`. Running `build/lemmy0 --rc11` on lines 40–69 fails with `lemmy0: check_program rejected`.
4. **Over-permissive `is_det_single_thread`:** `lemmyi/lemmyi.demand` (`is_det_single_thread`) allows uninitialized `alloca`+`load`, padding reads after struct `store`, and `fhw.sqrt` NaN + `bitcast`, all of which depend on `OracleChoice` (`pad_bytes` / `qnan_payload`) and host NaN rules.

## Fix

Add explicit little-endian and `i1` bit-masking demands in `layout_ssa.demand`, specify `@parse_core` against a pure `parse_core` AST spec, fix `@buf` to use `fnptr "C" (ptr) → (i32)` in `grammar.demand`, and exclude uninitialized/padding reads and float NaN bitcasts (or canonicalize NaNs) in `is_det_single_thread`.
