# Effectful record fields have no evaluation order

`docs/spec/05-proofs-and-evidence.md` §5.1 defines named record construction
`R { field := term, ... }` and functional updates
`{ base with field := term, ... }`; §6.3 of
`docs/spec/06-demands-and-shells.md` permits executable shells with lexical
effects. Neither chooses an evaluation order for field expressions or an update base.
`docs/spec/08-codebase-and-bootstrap.md` §8.4 specifies left-to-right
flattening for `.lemmy1` expressions, not full Lemmy named initializers.

For `type R { a:i32, b:i32 }`, consider
`R { b := @next(), a := @next() }`, where an installed stateful handler
makes successive calls return 1 and 2. Source-order evaluation yields
`{a:=2,b:=1}`; declaration-order evaluation yields `{a:=1,b:=2}`.
Replacing the constructor with `{r with b:=@next(),a:=@next()}` gives
the same two outcomes. An effectful base adds another ordering question.
The grammar accepts these field lists without choosing between the results.

Specify source order, declaration order, or another explicit effect-order
rule. The current fixed-record lowerer accepts only effect-free shells and
nontrapping scalar field expressions; it does not resolve effectful ordering.
