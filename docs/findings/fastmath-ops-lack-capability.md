# `fhw.fast.*` transcendental ops have no capability interface in Chapter 3

## Contract paths

- `docs/spec/01-core.md` (§1.4.5(2))
- `docs/spec/03-generics-and-effects.md` (§3.4)

## What is wrong

`01-core.md` §1.4.5(2) defines fast-math Core IR instructions `fhw.fast.(sqrt|rcp|rsqrt|sin|cos|exp2|log2)`, `fhw.fast.(add|sub|mul|div|rem|min|max)`, and `fhw.fast.reduce.add`, stating they are usable solely inside `tcb handler @Float.FastMath` (outside `tcb handler`, the type checker rejects all `fhw.fast.*` instructions).

However, `03-generics-and-effects.md` §3.4 announces "`Float` and `FastMath`:", declares `capability Float` with `sqrt` (and arithmetic/cmp/reduce/cvt) but **none** of `rcp`, `rsqrt`, `sin`, `cos`, `exp2`, or `log2`, and never declares `capability FastMath`. Consequently, those six fast-math primitives in Core IR have no capability surface through which typed Lemmy or shell code can invoke them, and `tcb handler @Float.FastMath` has no capability signature to implement them under. (Similarly, there is no `fhw.fast.cmp` instruction to relax `fhw.cmp` unordered/NaN checks under `@Float.FastMath`.)

## Candidate options

- Declare `capability FastMath` in `03-generics-and-effects.md` §3.4 exposing `rcp`, `rsqrt`, `sin`, `cos`, `exp2`, and `log2` (or add them to `Float`), and decide whether `fhw.fast.cmp` belongs in `01-core.md` §1.4.5(2); or
- Remove unreachable `fhw.fast.(rcp|rsqrt|sin|cos|exp2|log2)` from `01-core.md` §1.4.5(2) and `lemmyi/`.
