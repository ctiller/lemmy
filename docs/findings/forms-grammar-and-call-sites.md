# `form` repetition combinators `,*`/`+` and call sites rejected by `lemmyi/grammar.demand`

## Contract paths

- `docs/spec/04-forms.md` (§4.1)
- `lemmyi/grammar.demand` (`multi_ops_table`, `pattern_item`, `form_decl`, `form_use_decl`, `tactic_block_call`, `jux_arg`)

## What is wrong and evidence

1. `04-forms.md` §4.1 specifies `,*` and `,+` pattern repetition combinators, and `lemmyi/grammar.demand` puts `",*"` and `",+"` in `pattern_item` (`RuleExpr.KwIn(["?", "*", "+", ",*", ",+"])`). However, `multi_ops_table()` omits `",*"` and `",+"`, so `lex_lemmy` tokenizes `,` and `*`/`+` separately and `match_kw_at` never matches `",*"` or `",+"`. Invoking `lem_fn_accepts_lemmy` from `build/lemmyi_gen.o` on:
   - `form args ((x : Expr)),* : Elab Unit := fail(0, "x")` → `REJECT`
   - `form args ((x : Expr)),+ : Elab Unit := fail(0, "x")` → `REJECT`
   - `form args ((x : Expr))* : Elab Unit := fail(0, "x")` → `ACCEPT`
2. `04-forms.md` §4.1 states that unexpanded `form` calls in `shell`/`fn` bodies and at declaration level parse as a `path` head followed by operand atoms and/or trailing `{ … }` balanced trees. Yet `lem_fn_accepts_lemmy` returned `REJECT` on:
   - `shell @f() → Unit {\n  log_msg "hello" 42\n}` (`jux_arg` excludes `StrLit` and `tactic_block_call` requires `{ … }` unless `#hash` is present);
   - `derive_codec Doc {\n  field title : String\n}` (`form_use_decl` reuses `tactic_body`, which only accepts `match_arm_list`, `calc_step`, or `fn_stmt`).
3. `04-forms.md` §4.1 requires `:= term` on `form_decl`, whereas `lemmyi/grammar.demand` makes `:= term` optional and `accepts_lemmy` returned `ACCEPT` on `form args (x : Expr) : Elab Unit`.

## Fix

Add `",*"` and `",+"` to `multi_ops_table()` (or match `",", "*"` / `",", "+"`), accept general balanced `Tree` / operand-atom sequences in `form` call sites, and require `:= term` on `form_decl`.
