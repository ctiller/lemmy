# `eval`: `%u` and `%s` are SSA names, and §3 lacks the instructions

`SPEC.md` §5.4 gives `eval` the remainder operators `%u` and `%s`. §0.1
keeps `%` as the SSA sigil, and the spec itself binds `%s` (§5 `@sum`,
§3.2 `reduce.add`). So `eval %a %s %b` is a remainder or three names in a
row, and `eval %s %s %s` cannot be read. The form signature being the
grammar (§5.4) does not help: both are `Expr` tokens.

§5.4 also says operators "map one-to-one onto pure instructions of §3".
§3 lists `add`, `udiv`, `sdiv`, `shl`, `icmp`, `select`, casts, `ptradd`
and aggregate access only. There is no `mul` (used in the expansion shown),
`sub`, `urem`, `srem`, `lshr`, `ashr`, `and`, `or`, `xor`, no instruction
for `~`, and no scalar float arithmetic although `f32`/`f64`, `fma` and
`reduce.fadd` exist.

Options for the first: other spellings for remainder; or a different sigil
rule. For the second: complete §3's list (and say whether it is
exhaustive).
