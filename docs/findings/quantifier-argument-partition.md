# Quantifier binder commas overlap argument separators

`lemmyi/grammar.demand` accepts `f(∀ x:T,z,y)` with two complete argument
lists. It can mean one argument, `∀ x:T,z,y`, with binders `x:T` and `z`
and body `y`; or two arguments, `∀ x:T,z` and `y`, with only `x:T` bound
in the first argument. Existential quantifiers have the same overlap.

The `.quant_binders` and call-argument productions both use commas, and
`.quant_binder` permits an untyped binder. The grammar accepts each of
these argument spans separately. `bootstrap_lemmy2_postfix.demand`
checks the competing spans and preserves root ambiguity (6), including
when a field access follows the call. Parenthesizing the first argument
as `f((∀ x:T,z),y)` gives a unique outer list.

Specify a binder/argument boundary rule, require delimitation in this
context, or define how elaboration selects among the argument lists.
This syntax pass does not select one of those policies.
