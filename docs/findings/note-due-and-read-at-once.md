# A note cannot fall due by the rule that makes anchors due

`docs/SPEC.md` §10.5: an anchor "remembers the hash of what it pointed at …
When the target changes, the anchor is *due* … committing either side,
even unchanged, marks it read." For notes: "A note falls due when the
code it sits on changes", so "it cannot rot unnoticed".

A note is "a section of that definition's *notes document* … with an
anchor from the site". Its target is the section; the code is its
source.

* By the first rule a change to the code changes no target, so the note
  is never due. It needs an anchor from the section back to the code,
  which is not said.
* Code changes only through a commit of the code, which is "committing
  either side" and "marks it read". Evidence: an agent rewrites the
  instruction under `; safe: the guard keeps the node alive` and commits
  with the note untouched. Due (`;!`), or read?
* An agent checks out a directory, edits one definition and commits.
  Every due anchor in the unchanged files is "marked read", unread.

The rendering is not invertible either:

* `;! text`: a due note, or a note whose text starts with `!`?
* `checkout` renders *any* anchor whose section is "a single short
  paragraph" as `; text`. Editing that text: an edit to the cited
  section of `design/parser.md`, or a new note? "Short" has no bound,
  so one store renders differently on two daemons.
* A note "follows" its declaration; a code anchor "stands before a
  declaration".
* §5.4's `form` example still carries a `--` comment, a syntax no
  section gives.

Options: marking read is an explicit act; or only a commit that changes
the other side marks it. Notes anchor in both directions, or fall due
by a rule of their own.
