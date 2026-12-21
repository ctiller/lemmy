# Architecture select and extract annotations disappear before validation

`lemmyi/grammar.demand`'s `core_arch_expr` includes two explicit types for
`select` and a vector type for `extractelement`. `lemmyi/ast.demand`'s
`ArchExpr.Select` and `ArchExpr.ExtractElem` retain only their children.
`arch_expr_type` in `lemmyi/layout.demand` therefore checks inferred child
types without seeing these written annotations.

Both the grammar and bootstrap reader accept these expressions:

```text
select i32 (const i1 true),i64 (const i32 7),(const i32 9)
extractelement i8 (const ⟨2×i32⟩ ⟨7,9⟩),(const i32 0)
```

For each, `arch_expr_type(64,[],body)` returns `some(CoreType.I32)` after
parsing `arch_def x86_64.test.op()→i32{...}`. The written types differ from
the inferred operand types, but no retained AST data records that fact.

The contract needs an explicit mapping: check the written annotations
against inferred operand types during construction, retain them in the
AST for validation, or specify that these annotations are redundant and
unchecked. The current implementation preserves the existing behavior;
this finding does not select a rule.
