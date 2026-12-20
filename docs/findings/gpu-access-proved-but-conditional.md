# The GPU "memory access is proved" rule admits unproved accesses

`SPEC.md` §9.4: "Every statement that justifies a `load`, `store` or place
operation must be *proved*. Other statements may be proved or fuzzed", and
"Because every access is proved, the back end emits none of the robustness
checks".

A statement is a `by` position "closed over its context" (§10.1), so its
hypotheses include every ghost name in scope. Evidence:

```
  have %h : %i.toNat < %xs.length := 🎲          ; "other statement"
  %v = load f32, %e using %o by (Readable.elem %i %h)
```

The `load`'s statement is `∀ …, i < len → Readable …`: proved. The rule is
met, no check is emitted, and the access is out of bounds whenever `%h` is
false. A fuzzed ghost argument at the call of a shader helper, or at the
host's `dispatch` (§9.5), does the same. §8.6's `meets` says
"transitively"; this rule does not.

Second, the rule makes typing depend on evidence state ("Violations are
type errors"). §8.2: "The states are for reporting and policy only", and
evidence "changes no hash" (§8.1), while typing results are cached under
the check key (§10.1). A `lower … to SpirV` over a function with an open
access statement is rejected or accepted depending on when
`lemmy prove` ran, under one check key.

Options: require every statement an access statement depends on,
transitively and through callers, to be proved; say whether the rule is a
build policy (like `--deny`) or typing, and if typing, put the states in
the check key.
