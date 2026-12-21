# Wide global encoding copies growing buffers

The 20 ms iteration target is not met for a valid 1,024-field `i32` global.
`lemmyi/layout.demand`'s `encode_pad_at` specifies bytes correctly, but its
`splice_bytes` fold is compiled into repeated buffer copies. The C99 emitter
in `bootstrap/lemmy0_driver.c` uses that evaluator for global initializers.

After sharing initializer layout, a phase probe on alternating 17/25 fields
measured 189 ms grammar acceptance, 76 ms token adaptation, 8 ms AST building,
8 ms checking, and 308 ms emission. The normal 250 ms CPU translation guard
exits 124. This is an implementation performance defect, not a specification
ambiguity. A direct byte-buffer encoder or a semantics-preserving improvement
to immutable buffer construction could remove the repeated copies; grammar
acceptance also needs improvement to reach the iteration target.

`lemmyi/check/known_bootstrap_wide_globals.demand` records the failing bounded
translation demand, outside the passing suite. Delete this finding and include
the demand when the complete shipping translation meets the existing budget.
