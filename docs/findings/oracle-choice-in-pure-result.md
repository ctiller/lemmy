# Oracle choices reach results the spec calls pure functions

`SPEC.md` §8.3 makes allocation addresses, fresh-memory bytes and NaN
payloads oracle choices. Two other rules assume results are functions of
their inputs.

1. §5.1: a `total fn` with empty row and no linear parameters defines
   `@f.fun` with "a theorem that calls agree with it". Evidence:

   ```
   total fn @addr() → ret(%r : i64) / {}
   { entry: %p = alloca i64 as %o
            %r = ptrtoint %p to i64
            ret(%r) }
   ```

   `alloca` needs no capability (§4.3, §6.1) and `ptrtoint` is "always
   allowed" (§2). The result is the oracle's. Loading the slot's fresh
   bytes does the same. No `@addr.fun` can agree with every call.

2. §3: "A pure instruction is a transparent definition" that unfolds to a
   pure-layer term. A float instruction whose NaN payload the oracle picks
   is not a function of its operands, so it cannot unfold to one; yet §5.4
   `eval` and §8.1 reflectable statements are built from "pure
   instructions".

Options for 1: exclude `alloca`-derived addresses and unspecified bytes
from reflected functions, or reflect to a relation. For 2: fix the
payload, or say float instructions are not transparent.
