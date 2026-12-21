# Nested record validation exceeds the translation budget

`docs/spec/08-codebase-and-bootstrap.md` §8.4 requires the bootstrap to call
compiled normative `check_program`. A global containing 80 nested single-field
records, each wrapping one `i8` initialized to 42, exceeds the existing 100 ms
Core-table translation CPU guard. Its entire data layout occupies one byte.

A guarded phase probe of the indexed AST path parsed this source in 1.3 ms,
then exhausted the 100 ms guard in validation. At depth 16, parsing took
0.6 ms and validation 23 ms; depth 24 already exhausted the guard. The
old complete translator also failed to finish depth 80 within three seconds.
`lemmyi/layout.demand` repeatedly resolves whole subtrees in `check_type`,
`type_size`, and `type_align`, including repeated layout walks for nested fields.

`lemmyi/check/known_bootstrap_nested_layout.demand` records the depth-80
translation and remains outside `DEMAND_SRCS` while this finding is open.
The passing initializer-value demands cover parsing and retaining the same
nested value; they do not establish fast validation or complete translation.

Optimize generated execution while preserving the normative calls and their
results. Raising the guard or replacing the demanded validator with a sampled
equivalent does not resolve this limitation.
