# `is_det_single_thread` misses independent `flush_denorm_in` vs `flush_denorm_out`

## Contract paths

- `lemmyi/lemmyi.demand` (`is_det_single_thread`)
- `lemmyi/step.demand` (`OracleChoice`, `step_core`)
- `lemmyi/check/c99_refinement.demand` (lines 253–437)

## What is wrong

When `tcfg.allow_denorm_flush == true`, `lemmyi/step.demand` (lines 757–758) allows `OracleChoice.flush_denorm_in` (DAZ) and `OracleChoice.flush_denorm_out` (FTZ) to vary independently. However, `is_det_single_thread` in `lemmyi/lemmyi.demand` compares only `ch_a` (`flush_denorm_in := false, flush_denorm_out := false`) against `ch_b` (`flush_denorm_in := true, flush_denorm_out := true`). A program whose subnormal input flush and subnormal output flush cancel under `(true, true)` matches `(false, false)` at every step and is accepted as deterministic, yet diverges under `(true, false)`.

## Evidence

Compiled `lemmy0` on `tcfg = { default_x86_64_tcfg() with allow_denorm_flush := true }` for:

```core
export "main" fn @main() → (i32) {
entry:
  %a = const f32 0f32:0d800000
  %b = const f32 0f32:27000000
  %c = const f32 0f32:80000001
  %r = fhw.fma f32 %a, %b, %c
  %bits = bitcast f32 %r to i32
  ret(%bits)
}
```

(`2^-100 * 2^-49 + (-2^-149)`):

- `check_program(tcfg, prog) == true` and `is_det_single_thread(tcfg, prog) == true` (both `(false, false)` and `(true, true)` compute `+0.0` and exit `0`).
- `run_rc11_trace_with_oracle` with `flush_denorm_in := true, flush_denorm_out := false` returns `some(([], Status.Exited(1)))` (`0f32:00000001`).

## Fix

When `tcfg.allow_denorm_flush` is `true`, also lockstep-check `ch_a` against `{ ch_a with flush_denorm_in := true, flush_denorm_out := false }` in `is_det_single_thread`, and add the `fhw.fma` DAZ-only case (`expected := false` under `allow_df = true`) to `lemmyi/check/c99_refinement.demand` Demand 4.
