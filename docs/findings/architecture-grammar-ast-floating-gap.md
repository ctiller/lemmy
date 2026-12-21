# Architecture grammar admits operations absent from its AST

`lemmyi/grammar.demand`'s `core_arch_expr` reuses the full instruction
mnemonic families. `lemmyi/ast.demand`'s `ArchExpr` has `FhwBin` and
`FhwFma`, but no floating unary, floating conversion, floating reduction,
or fast floating constructors. Its typing and evaluation functions in
`lemmyi/layout.demand` and `lemmyi/ops.demand` likewise lack those cases.

The normative grammar accepts each of these complete expressions:

```text
fhw.sqrt f32 (const f32 1.0)
fhw.fast.add f32 (const f32 1.0),(const f32 2.0)
fhw.fptosi f32 (const f32 1.0) to i32
fhw.reduce.add.tree ⟨2×f32⟩ (const ⟨2×f32⟩ zero)
```

Embedding each in `arch_def x86_64.test.op()→i32{...}` makes the bootstrap
AST reader return `none`; the indexed syntax assembler recognizes them.
The result type does not matter to this construction failure.

The contract needs either a narrower architecture grammar or corresponding
AST, typing, and evaluation rules. In particular, `docs/spec/01-core.md`
§1.4.5 gives fast instructions oracle-selected results, while architecture
definitions are described as pure bit-vector expressions. An implementer
cannot choose their architecture interpretation. This finding leaves that
choice open.
