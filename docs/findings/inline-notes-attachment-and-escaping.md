# Inline `;` note attachment, slot uniqueness, and escaping are inconsistent

## Contract paths

- `docs/SPEC.md` (§2.1)
- `docs/spec/08-codebase-and-bootstrap.md` (§8.1–§8.3)
- `lemmyi/store.demand` (`NoteRow`, `same_note_slot`, `sym_iface_changed`)
- `lemmyi/step.demand` (lines 741, 1951, 2053)
- `lemmyi/check/layout_ssa.demand` (lines 316, 336, 347)

## What is wrong

1. `docs/SPEC.md` §2.1 defines `; text` as an anchored note "on the preceding declaration or statement (or the next declaration when `;` is the first token on its line)". However, `lemmyi/step.demand` (lines 741, 1951, 2053) and `lemmyi/check/layout_ssa.demand` (lines 316, 336, 347) place `;` as the first token on a line before statements inside `def` bodies and before elements inside `[ … ]` list literals, which are neither preceding statements nor next declarations.
2. `08-codebase-and-bootstrap.md` §8.1 keys inline notes by `(file, ord, site)` where `site` is the preorder AST node index, and `lemmyi/store.demand` (`same_note_slot`) identifies note slots solely by `(file, ord, site)`. Two `;` notes targeting the same node (e.g., two leading `;` lines, or a leading `;` line and an end-of-line `;` note on one statement) collide and cannot round-trip.
3. `08-codebase-and-bootstrap.md` §8.3 claims bijective escaping (`; <text>` with literal leading `!` escaped as `; \!<text>`), without escaping a literal leading `\!`, making `; \!foo` ambiguous between literal `!foo` and literal `\!foo`; `SPEC.md` §2.1 also writes `; \!…` while §8.3 writes `; \!<text>`.
4. `lemmyi/store.demand` (`sym_iface_changed`) checks only `DeclKind.Demand` and `DeclKind.Def`, ignoring named `DeclKind.Instance` dependencies.

## Fix

Define attachment for standalone `;` lines before statements/list items and distinguish multiple notes per `site`, escape leading `\` before `!`, align spacing between `SPEC.md` §2.1 and §8.3, and include `DeclKind.Instance` in `sym_iface_changed`.
