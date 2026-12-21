# Rule-3 line continuation collides with identifiers and `.core` line rule disagrees

## Contract paths

- `docs/SPEC.md` (§2.1)
- `docs/spec/01-core.md` (§1.1)
- `docs/spec/03-generics-and-effects.md` (§3.2, `mvs_handler`)
- `lemmyi/grammar.demand` (`is_rule2_trailing_tok`, `is_rule3_leading_tok`, `reserved_stmt_kws`, `core_fn`)

## What is wrong and evidence

1. `docs/SPEC.md` §2.1 Rule 3 and `lemmyi/grammar.demand` (`is_rule3_leading_tok`) strip the preceding `LF` before any line starting with one of ~39 clause words (`start`, `to`, `as`, `by`, `where`, `inv`, `mask`, `give`, `take`, `on`, `needs`, `meets`, etc.). None of these are in `reserved_stmt_kws()`, so `var start = 0` and `var to = 0` are accepted, while assigning to them on the next line loses the statement separator and fails parsing. Testing `lem_fn_accepts_lemmy` from `build/lemmyi_gen.o`:
   - `shell @f() → Nat {\n  var start = 0\n  start = 1\n  return start\n}` → `REJECT`
   - `shell @f() → Nat {\n  var to = 0\n  to = 1\n  return to\n}` → `REJECT`
2. `docs/SPEC.md` §2.1 Rule 2 omits `".."` and `"in"`, which `lemmyi/grammar.demand` includes in `is_rule2_trailing_tok`.
3. `01-core.md` §1.1 requires `.core` declaration braces and block headers to stand on lines of their own, yet `lem_fn_accepts_core` returned `ACCEPT` on `export "main" fn @main() → (i32) { entry: ret(0) }`.
4. `03-generics-and-effects.md` §3.2 (`mvs_member` / `mvs_handler`) uses the undefined nonterminal `shell_params` (`lemmyi/grammar.demand` uses `param_list`).

## Fix

Reserve Rule-3 clause keywords or suppress Rule-3 newline stripping when the leading token is followed by assignment/expression operators (`=`, `+=`, `-=`, `*=`), enforce `.core` line breaks in `lemmyi/grammar.demand` (or relax `01-core.md` §1.1), add `".."`/`"in"` to `SPEC.md` §2.1 Rule 2, and replace `shell_params` with `param_list`.
