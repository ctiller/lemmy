# Documents and bugs are objects with no row and no conflict rule

`docs/SPEC.md` §10.5: "Documents are objects in the store … checked out,
committed, forked and pushed exactly as code is", sections "addressed by
heading". §8.1: a bug "is filed as an object". §10.3: "Because
interfaces are defined for every kind of object, so are these sets."
§10.1's table has no row for a document, a bug or a recording (§8.5).

Evidence:

* Two agents edit different sections of one document. One name (the
  second commit forks) or a name per section?
* One agent changes `@parse_recover`'s signature while another edits
  the section that anchors it. `lemmy dependents` "follow anchors", and
  the affected set is "dependents of a name whose interface … the
  commit changes". If the document is in it, interface changes conflict
  with prose edits; if not, "dependents" means two things.
* A function is removed. "One that names nothing is a commit error, in
  either direction", so the commit fails until prose is edited; §10.2:
  "Nothing is ever broken by an update", and old definitions remain.
* `⚓design/parser.md#error-recovery` against `## Error recovery`: the
  map from heading to fragment is not given, nor what two equal
  headings mean, nor how a commit tells a renamed heading (anchors
  rewritten) from one removed and one added (commit error).
* A name may hold a demand and a definition (§10.2). Which hash does
  `⚓@parse` remember, and is it due when the demand is met?

Fix when clear: rows for document, bug and recording; say whether
anchors enter the read and affected sets; define fragments and heading
renames.
