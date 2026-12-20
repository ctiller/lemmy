# `demand handler` is missing from build refusal and from the burndown

`SPEC.md` §8.6's table has a row "`demand fn`, `demand handler`". Two
later lists drop the handler:

* §8.6: "`lemmy build` refuses a program that reaches an unmet `def`,
  `fn`, `place` or `resource` demand". A program that installs an unmet
  demanded handler is not refused by this sentence.
* §10.4's burndown table counts "`def`, `fn`, `place`, `resource`" as
  unimplemented or implemented. A `demand handler` has no row, so it is
  in no count.

`sketch`, `bundle` and `choices` declarations in a demand file are not
demands by the table, though a `choices` leaves the machine-level
capability "the implementer's to write"; whether that capability's
absence is an unmet demand is not said.

Fix when clear: add `handler` to both lists.
