# Leading comment runs cause quadratic seed grammar work

`lemmyi/grammar.demand`'s effective-newline filter computes the following
non-newline token for each newline, even when earlier rules already discard
it. Generated Stage-0 execution repeats that scan across a comment-only run.
This is an implementation performance problem; the specified token result
does not need to change.

A bounded grammar-acceptance probe of leading `; grammar row` lines followed
by an exported `main` returning zero measured 21 ms for 512 lines, 74 ms for
1,024, and 270 ms for 2,048. The source is accepted in each case. The largest
case already exceeds the 250 ms translation CPU guard before AST construction.

`lemmyi/check/known_bootstrap_comment_runs.demand` records the bounded complete
translation and is excluded from the passing suite. Reuse lookahead within
newline runs, or avoid evaluating unused lookahead through a semantics-
preserving compilation optimization. Include the demand and delete this
finding once the shipping path meets the existing guard.
