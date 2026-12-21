# Conflicting inline hints have no specified AST precedence

`docs/spec/01-core.md` §1.1 permits `fn_attr*` and says inline hints are
non-semantic directives ignored by the interpreter. `lemmyi/ast.demand`
represents the hint with one `InlineHint`. Neither defines which value wins
when both attributes occur, for example:

```text
@inline(always) @inline(never) fn @f()→(){e:ret()}
```

The header demands in `lemmyi/check/bootstrap_lemmy2_headers.demand` retain
both events in order without selecting one. Both the seed and indexed AST
readers keep the last hint, but implementation behavior cannot establish the
missing contract. Declaration-value demands use single-attribute fixtures
to check metadata without choosing a precedence rule.

The specification owner can define first-wins, last-wins, rejection of
conflicting hints, or explicitly leave this non-semantic choice unspecified.
