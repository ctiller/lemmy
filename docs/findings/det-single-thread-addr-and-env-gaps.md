# `is_det_single_thread` misses alignment, `arch_def` pointer, and env-oracle dependence

## Contract paths

- `lemmyi/lemmyi.demand` (`is_det_single_thread`, `instr_is_det_single`)
- `lemmyi/check/c99_refinement.demand` (lines 21–31, 253–437)

## What is wrong

1. **Unexercised/ineffective `ch_c`:** `ch_c` sets `alloc_addr_hint := 0x200010` (16-byte aligned, taken by `@main`'s `alloc_code`), leaving `alloca i32`s with the same `mod 8`/`mod 16` residues and order as `ch_a` (`0x10004` vs `0x210014`; 4th `alloca` `0x40010` vs `0x240020`). Setting `alloc_addr_hint := 0` still passes all 6 demands in `c99_refinement.demand`.
2. **`arch_def` pointer ops:** `syn_ok` ignores `prog.arch_defs`, though `arch_expr_type` permits `icmp ult ptr` and `ptrtoint`.
3. **Fixed env/CLI inputs:** `map_fail := false`, `sys_ret := 4096`, and `args = []` are never varied.

## Evidence

On `default_x86_64_tcfg()` under compiled `lemmy0`, each passes `check_program` and `is_det_single_thread == true`:

- `alloca i32` + `load i32, %p, align 8`: `run_rc11_default` `Stuck("misaligned_or_oob_load")` vs `run_fuel(0x2000)`/`@run_host`/`@run_c99` `Exited(42)`.
- 4th `alloca i32` + `load i32, %p4, align 16`: `run_rc11_default` `Exited(42)` vs `run_fuel(0x5004)`/`@run_c99` `Stuck("misaligned_or_oob_load")`.
- `arch_def` `icmp ult ptr` (`Exited(1)` vs `run_fuel`/`@run_host` `Exited(0)`) and `ptrtoint & 15` (`Exited(4)` vs `run_fuel`/`@run_host`/`@run_c99` `Exited(0)`).
- `extern "map"(4096)` (`Exited(0)` vs `map_fail := true` `Exited(1)`); `extern "write"(99, %buf, 4)` (stdout `[]` vs `@run_c99` 4 bytes); `main(%argc, %argv)` gating uninit load on `%argc ≠ 0` (`args = [[65]]`: `Exited(0)` vs `Exited(165)`).

## Candidate options

1. Exclude pointer `arch_defs` and over-aligned loads/stores (or vary per-step alignment/order hints), pin `ch_c` in Demand 4, and vary/exclude `map`/`write` dependence.
2. Document the narrower scope (`args = []`, non-failing `map`, stdout `write ≤ 4096`, natural alignment, no pointer `arch_def`).
