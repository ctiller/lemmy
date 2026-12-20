# A `repr` change leaves callers ill-typed against the sealed functions

`SPEC.md` §10.1 gives `resource` and `place` two interfaces: the whole
declaration for definitions in its `sealed to` and `ends by` lists,
"everything but `repr`, operation bodies and proofs" for everyone else.
§10.3: "Changing a `resource`'s `repr` affects the definitions it is
sealed to and nobody else." §10.2: dependents whose interface hash is
unchanged "are rewritten to the new hash automatically"; the others "keep
pointing at the old definition", and "Nothing is ever broken by an
update."

Evidence: `resource Open (%fd) := D sealed to @open, @read` and

```
fn @user(%fd : i32) lin (%o : Open %fd) … { … call @read(%fd) lin (%o) … }
```

A commit changes only `D`. `@read` sees a changed interface, so it stays
on the old `Open` and is stale; its signature still takes old
`Open %fd`. `@user` sees no change, so it is rewritten to the new `Open`
with nothing rechecked (§10.1). `@user` now passes new `Open %fd` to a
function whose parameter is the old one: two different types. The
rewritten `@user` is ill-typed, or the two `Open`s are silently
identified although their definitions differ.

Also unstated: a resource names its sealed functions and they name it, so
they are mutually recursive and "hashed as a group" (§10.1); whether one
member of such a group can be rebound alone is not said.

Options: a `repr` change must rebind the sealed definitions in the same
commit; or a dependent is rewritten only when every definition it shares
the object with is rewritten too.
