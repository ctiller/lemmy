# Declaration heads also match top-level forms

`lemmyi/grammar.demand` lists `class_decl`, `choices_decl`, `instance_decl`,
and `form_use_decl` as alternatives of `lemmy_file`. The latter excludes
`reserved_stmt_kws()`, which omits `class`, `choices`, and `instance`.
Consequently each of `class C {}`, `choices C {}`, and `instance C {}`
completely matches both its declaration production and `form_use_decl`.
The file-item demands exercise both recognizers and retain both alternatives.

`docs/spec/04-forms.md` §4.1 permits declaration-level forms with a resolved
path head and balanced trailing tree, but does not settle these collisions.
For example, with a form named `class` in scope, the grammar does not decide
whether `class C {}` declares a class or invokes that form. This affects
binding, expansion, and the item's presentation/store kind in
`docs/spec/08-codebase-and-bootstrap.md` §8.1–§8.2.

Possible contracts are reserving these declaration heads, giving built-in
syntax precedence, or resolving/rejecting the overlap during elaboration.
The file index preserves the alternatives; it does not select an option.
