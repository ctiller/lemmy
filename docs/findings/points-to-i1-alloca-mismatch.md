# `p ↦{q} i1 v` invariant contradicts `alloca i1` with `oracle_pad`

## Contract paths

- `docs/spec/02-provenance-and-places.md` (§2.2)
- `docs/spec/01-core.md` (§1.2, §1.4.3)
- `lemmyi/step.demand` (`Instr.Alloca`, line 1142)

## What is wrong

`02-provenance-and-places.md` §2.2 states that `p ↦{q} T v` asserts that "non-padding bytes match `encode_zero(T, v)`", and that `%p = alloca T` produces `FrameSlot %frame %p T A ⊣⊢ (%p ↦ T ? ∗ SlotAnchor %frame %p T A)`, where `%p ↦ T ?` is `∃ v : ⟦T⟧, %p ↦ T v`.

However, `01-core.md` §1.2 defines `encode_zero(i1, v)` as `[0x00]` or `[0x01]` and `decode(i1, [b]) = b & 1`, while `lemmyi/step.demand` line 1142 initializes `alloca i1` with oracle-chosen `pad_bytes` (for example `[0x42]`). With `mem[p] = 0x42`, `decode(i1, [0x42]) = 0`, yet `0x42` matches neither `encode_zero(i1, 0) = [0x00]` nor `encode_zero(i1, 1) = [0x01]`.

## Fix

Define `p ↦{q} T v` in `02-provenance-and-places.md` §2.2 using `decode(T, mem_bytes) == v` (or `b & 1 == v` for `i1` and `encode_zero(T, v)` on non-padding bytes for all other types).
