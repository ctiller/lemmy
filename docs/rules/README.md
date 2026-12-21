# Rules

How this repository is worked on. Checking changes is in
[review.md](review.md).

Only the owner changes the rules; where one doesn't cover a case, use
judgment and say so in the commit message.

## Role separation

Specification authors and implementers are strictly separated:

* **Specification authors** collaborate with the owner to write and revise
  the contract: the specification (`docs/SPEC.md` and `docs/spec/`), the
  normative demand files and acceptance properties (`lemmyi/*.demand` and
  `lemmyi/check/*.demand`), and the repository rules (`docs/rules/`).
  Specification authors never author compiler, bootstrap, or daemon
  implementation code.
* **Implementers** take the contract and independently author the
  implementation (`lemmy0d`, `lemmy0`, `lemmy1`, `lemmy2`, `lemmyc`, `lemmyd`,
  and libraries). Implementers never author or modify the specification,
  `lemmyi/`, or repository rules; whenever the contract is contradictory,
  ambiguous, or wrong, an implementer files a finding under `docs/findings/`.

## Neutrality

Nothing in the repository names, configures, or depends on a model, vendor,
or agent product: no agent configuration files, no names in documents,
code, tests, or commit messages, no attribution or co-author trailers.
Roles are described by what they must do. Build tools (C compilers, make,
git) are dependencies and may be named.
