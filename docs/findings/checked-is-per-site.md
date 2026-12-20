# `checked` cannot be evidence attached to a statement

`SPEC.md` §8.2 lists *checked* as a state of a statement. §10.1: a
statement's identity is the hash of its proposition, evidence is attached
to the statement, and "The same statement arising in two places is proved
once". §10.3 step 2: "if it has evidence already it is done."

A `⚠️` is a branch in one body (§8.1). Evidence:

```
fn @f(%a : i64, %b : i64) … { entry: %r = udiv %a, %b ⚠️ … }
fn @g(%a : i64, %b : i64) … { entry: %r = udiv %a, %b by tac … }
```

Both `by` positions close to `∀ a b, b ≠ 0`. After `@f` commits, that
statement is *checked*. Committing `@g`, whose tactic would fail, finds
evidence and is "done", with no branch in `@g`.

The statement as closed is also plainly false, so no state "cannot be
false" fits it; what the branch proves is `e = 1 → P`, a different
proposition.

Options: `⚠️` raises no statement (the branch edge supplies the proof and
*checked* is a property of the site, reported separately); or the site is
part of the statement's identity for checked evidence.
