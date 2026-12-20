# Burndown: evidence is per statement, history is per namespace

`SPEC.md` §10.4: the burndown "needs no bookkeeping of its own: namespace
states are already a history (§10.2), and attaching evidence to a
statement is recorded in that history like a commit, with its time."

Elsewhere evidence is not part of any namespace. §8.1: it "attaches to the
statement and changes no hash". §10.1: "The same statement arising in two
places is proved once". §10.3: `lemmy prove <statement-hash>` attaches it
"without touching any definition". §10.4: "evidence is cached by statement
hash". §10.2: a namespace state maps names to hashes.

Evidence:

* A fork, or an unrelated namespace, proves a statement that a demand in
  namespace `N` also raises. `N`'s demand is now met. Is that an entry in
  `N`'s history? If yes, every proof writes to every namespace sharing
  the statement; if no, the burndown misses the change.
* `lemmy revert <state>` to a state before the proof: `lemmy status` says
  proved (the evidence still exists), the burndown at that state says
  open.
* `lemmy pull` brings evidence and states made under another daemon's
  clock; which time is plotted is not said. Nothing before this sentence
  says a namespace state carries a time at all.

Options: evidence events live in a per-store log (statement, state, time,
origin) that the burndown joins with namespace history; or evidence
attachment becomes part of namespace state and §8.1, §10.1 and §10.3 say
so.
