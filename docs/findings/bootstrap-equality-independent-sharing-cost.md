# Independently built shared trees still compare exponentially

The immutable value semantics in `docs/spec/06-demands-and-shells.md` §6.3
allow structurally equal values to use different storage. The runtime's
identity shortcut skips storage shared between operands, but comparing two
independently built trees that each share descendants internally still
revisits the same descendant pairs exponentially.

`lemmyi/check/known_bootstrap_equality_sharing.demand` constructs two such
depth-28 trees in linear storage. Its generated property exhausts a 250 ms
CPU timer (exit 124) with the identity shortcut and a 112 MiB arena cap.
The file is excluded from `DEMAND_SRCS` while this finding remains open.

`lemmyi/check/bootstrap_equality.demand` establishes fast comparison only
when the compared operands share storage; its independently constructed
cases have depths zero through seven. Avoid repeated comparison of equal
descendant pairs to satisfy the larger regression without relaxing the
guard. The excluded demand is not passing evidence.
