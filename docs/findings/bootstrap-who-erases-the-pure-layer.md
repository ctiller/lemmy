# §9.6: what `lemmy0` reads is both the typed store and an untyped language

`SPEC.md` §9.6: "`lemmy0` … reads the exported definitions", and "The
export a rebuild starts from is the stored objects: elaborated definitions
with forms already expanded and proof terms attached … nothing in the
export is erased code". Also: "Types, proofs, universe levels,
type-class resolution and implicit arguments are all gone before `lemmy0`
sees anything … What `lemmy0` reads is an untyped functional language",
and `lemmy0` "checks no types".

Stored objects have "implicit arguments filled in" (§10.1) and are typed
terms. Something must turn them into the untyped language. If `lemmy0`
does, it must decide which arguments are types and proofs, which in
Lean's theory needs their types, in a program that checks none. If the
exporting daemon does, the export holds erased code, which the section
denies, and the rebuild starts from a product of the system being
rebuilt (the first finding's objection).

§11 item 5 still lists as open "the export format `lemmy0` reads, which
must be the recursive definitions as written, not the kernel's recursor
form", while §9.6 has `lemmyk` re-check "every proof term in the export",
which wants the kernel's form.

The re-expansion check ("must reproduce the object exactly") does not
say with which forms: an object made by an older form is unaffected by
its update (§5.4, §10.1), so re-expanding with current forms fails for
every stale definition, and with recorded ones needs every old form in
the export.

Options: objects carry erasure marks the kernel re-checks later; or the
export carries both forms and says what compares them.
