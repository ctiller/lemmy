# The bootstrap export cannot be both "as written" and enough to rebuild

`SPEC.md` §9.6: "The export a rebuild starts from therefore contains only
definitions as written. Nothing in it is a product of the system being
rebuilt." Three things are required to stay in the bootstrap fragment:
`lemmyi`, erasure and instantiation, and `lemmyc`'s static arguments.

§10.1: "Every definition is stored in elaborated form: names resolved to
hashes, implicit arguments filled in", and "A definition's identity is its
expanded form" (§5.4). §5.4: structured control, `eval`, resource
threading, `_` filling and instance resolution are forms, and "The
elaborator is … the standard forms, written in Lemmy, running in the
daemon." Proof terms come from tactics, which are forms too.

So for `lemmyc`'s source, either:

* the export holds the stored objects (expanded, elaborated, with proof
  terms). These are outputs of the forms and tactics the daemon ran, so
  the export is a product of the system being rebuilt, and "as written"
  is false; or
* the export holds the text with its form uses. Then stage 1 must run the
  standard forms and elaboration before anything can be erased, and
  forms are pure-layer code (§5.4) that only `lemmy0` could have
  compiled. They are not among the three things kept in the fragment.

The first finding's objection to a pre-erased export applies one stage
earlier.

Options: say the export is the elaborated store and what re-checks the
expansion (`lemmyk` re-checks proofs, not expansions); or add the
standard forms `lemmyc` and `lemmyi` use to the bootstrap fragment.
