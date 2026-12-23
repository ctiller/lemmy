# `lemmyi/` demands leave `@parse_core` under-constrained

## Contract paths

- `lemmyi/check/grammar.demand` (lines 26–35)
- `lemmyi/lemmyi.demand` (`@parse_core`)

## What is wrong and evidence

`lemmyi/lemmyi.demand` (`@parse_core`) ensures only `(res ≠ none) → accepts_core(src)`, and `lemmyi/check/grammar.demand` lines 26–35 check `(@parse_core(w, s) == none) ∨ accepts_core(s)`. A stub returning `none` on non-literal inputs satisfies both universal properties, and line 33 (the `mutate_byte_at` case) is an instance of line 26.

## Fix

Specify `@parse_core` against a pure `parse_core` AST spec.
