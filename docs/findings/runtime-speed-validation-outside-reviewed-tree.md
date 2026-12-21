# Runtime speed validation cites checks outside the reviewed tree

The runtime-speed change's commit message reports 112 passing demands,
including three owner-supplied store checks. In this tree, `make check`
reports 109 properties and ends with “All 109 selected demanded properties
checked.” The three additional checks are not identified or supplied.

`docs/rules/review.md` requires independently observed evidence and says an
untestable claim remains unsupported. The reported 112-check run cannot be
reproduced from the reviewed tree. The 109 checked-in demands and compiled
stream checks did pass independently.

Record the reproducible 109-check gate, or supply the additional checked-in
inputs and the command that selects them for independent review.
