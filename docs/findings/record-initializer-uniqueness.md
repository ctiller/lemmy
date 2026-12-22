# Repeated record initializer names have no defined treatment

`lemmyi/grammar.demand` accepts repeated `.field_init` names in record
construction and functional update. `docs/spec/05-proofs-and-evidence.md`
§5.1 gives their syntax but states neither uniqueness nor a rule for
repeated names.

For `type R { x:i32 }`, `{ R{x:=0} with x:=1,x:=2 }` has a complete parse.
One elaborator can reject the repeated name; another can keep the first
replacement or the last. The specification does not distinguish them.
`R{x:=1,x:=2}` presents the same question for construction.

Specify that names must be unique, or specify which repeated replacement
wins and whether discarded expressions are evaluated. The current fixed-record
lowerer rejects repeated names as unsupported; that restriction does not settle
the full language's semantics.
