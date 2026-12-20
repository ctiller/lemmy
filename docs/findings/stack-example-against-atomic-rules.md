# §4.7's `Stack` does not meet the rules §7.1 now states

`SPEC.md` §4.7 presents `Stack` as a declaration that checks. Against
§7.1 as changed:

* `repr := inv N (∃ xs, %p.head ↦ ptr (top xs) ∗ …)` uses the plain
  points-to for `head`, which the body reads with `atomic load` and
  writes with `cmpxchg`. §7.1: a location accessed atomically "does not
  hold one value", and §4.1 gives such locations `↦ₐ`. The §4.6 lock was
  changed to `↦ₐ`; this was not.
* `pop` performs `%h = atomic load ptr, head, acquire`. §7.1: "A shared
  place that offers a plain `atomic load` must declare an order on its
  abstract states, which every write operation advances." `Stack`
  declares none, and pushes and pops do not advance one. Whether a load
  inside a compound body counts as "offered" is not said.
* The winner takes `Item x`, which may be subjective, at
  `cmpxchg ptr, head, %h, %n, acq_rel, relaxed`. §7.1 yields a subjective
  part "only to an instruction that acquires from the store that
  released it". With `g` pushed above `h` and then popped, the message
  holding `h` that the winner reads was written by `g`'s popper, not by
  the push that released `Item x`. Read literally the `take` fails; it
  holds only if views acquired through a chain of messages count.

Options: give `head` `↦ₐ` and either declare an order (for example a
version count) or state what a plain load inside a compound body may
conclude; state the acquire rule in terms of views, not of one store.
