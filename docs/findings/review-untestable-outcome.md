# The verdict table has no row for UNTESTABLE

`docs/rules/review.md` defines three verdicts, SURVIVED, REFUTED and
UNTESTABLE, and says "Nothing contradicted it" is not SURVIVED. The
verdict table decides only for "everything it attacked SURVIVED", for
precisely named defects, for a broken claim, and for a bug fix without an
artifact.

A change with a claim the reviewer could not attack, and no defect, meets
no row: one reviewer lands it (nothing regressed), another declines
(row 1 is not met).

The Record also has one `claim`, `attack` and `verdict`, while a review
attacks many claims with different verdicts; whether the fields repeat per
claim or summarise is not said.

Options: UNTESTABLE claims are listed and the change lands; or they
block; or each is filed as a finding.
