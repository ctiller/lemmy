# `lemmyi/` demands leave `@parse_core` under-constrained and `is_det_single_thread` over-permissive

## Contract paths

- `lemmyi/check/grammar.demand` (lines 26–35)
- `lemmyi/lemmyi.demand` (`@parse_core`, `is_det_single_thread`)

## What is wrong and evidence

1. **Under-constrained and redundant `@parse_core` demands:** `lemmyi/lemmyi.demand` (`@parse_core`) ensures only `(res ≠ none) → accepts_core(src)`, and `lemmyi/check/grammar.demand` lines 26–35 check `(@parse_core(w, s) == none) ∨ accepts_core(s)`. A stub returning `none` on non-literal inputs satisfies both universal properties, and line 33 (the `mutate_byte_at` case) is an instance of line 26.
2. **Over-permissive `is_det_single_thread`:** `lemmyi/lemmyi.demand` (`is_det_single_thread`) allows uninitialized `alloca`+`load`, padding reads after struct `store`, and `fhw.sqrt` NaN + `bitcast`, all of which depend on `OracleChoice` (`pad_bytes` / `qnan_payload`) and host NaN rules.

## Fix

Specify `@parse_core` against a pure `parse_core` AST spec, and exclude uninitialized/padding reads and float NaN bitcasts (or canonicalize NaNs) in `is_det_single_thread`.
