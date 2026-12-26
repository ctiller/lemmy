# `lemmyi/lemmyi.demand` binds `ord_f` instead of `ty` in `Instr.AtomicCmpxchg`

In `lemmyi/ast.demand:278`, `Instr.AtomicCmpxchg` has 8 fields with `ty : CoreType` at 0-based index 4:

```text
AtomicCmpxchg(dst_old : Symbol, dst_ok : Symbol, ord_s : MemOrd, ord_f : MemOrd, ty : CoreType, ptr_op : Operand, exp_op : Operand, new_op : Operand)
```

In `lemmyi/lemmyi.demand:143`, the `Instr.AtomicCmpxchg` arm passes 0-based index 3 (`ord_f : MemOrd`) to `type_has_ptr`:

```text
Instr.AtomicCmpxchg(_, _, _, ty, _, _, _, _) ⇒ ¬type_has_ptr(ty)
```

Because `ord_f` is a `MemOrd` rather than a `CoreType`, `type_has_ptr` never sees `CoreType.Ptr`/`FnPtr`/aggregate pointer fields on an `atomic.cmpxchg` instruction (in untyped/bootstrap execution `match ty` falls through to `_ ⇒ false`), so `¬type_has_ptr(ty)` always evaluates to `true` even when `atomic.cmpxchg` operates on pointer values.

Fix: bind 0-based index 4 instead of index 3:

```text
Instr.AtomicCmpxchg(_, _, _, _, ty, _, _, _) ⇒ ¬type_has_ptr(ty)
```
