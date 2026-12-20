# `@f.model`: a rebind either re-proves dependents or merges two models

`docs/SPEC.md` §8.6: to a caller the model is "one opaque value per function,
`@sort.model`"; replacing the handler "changes no dependent's check";
"Old and new versions of the function are different definitions with
different models, never identified." §10.1: after a body change
"dependents get new identities, and nothing is rechecked"; a statement's
identity is its proposition; evidence is "attached to a statement and
looked up by it".

Evidence: a caller holds a statement `P` that mentions `@sort.model`.
`@sort` is rebound with another handler. How does `P` name `@sort`?

* By identity hash. The rewritten caller's statement is another
  proposition; its evidence is looked up and not found. The proof must
  be found again, by a tactic that may now fail, or carried over by a
  rule the text does not give. A `🎲` record cannot carry over.
* By interface hash, as the check key does. `P` and its evidence
  survive, but `@sort.model` of the old and new bodies is then one
  term. A stale dependent still on the old `@sort` (§10.2) and a
  rewritten one can prove their results equal, which a sketch whose
  result depends on the model does not give. "Never identified" fails.

Options: statements name the function by identity, and a proof over an
opaque model is re-attached by a stated rule (it is parametric in the
model); or the model is an explicit ghost value in the interface.
