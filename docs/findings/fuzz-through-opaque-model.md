# A fuzzed statement about `@f.model` depends on the body the caller cannot see

`SPEC.md` §8.6: to a caller the model "is one opaque value per function,
`@sort.model` … it cannot be unfolded", and "retuning `cutoff` or
replacing the pivot rule changes no dependent's check, because no proof a
dependent holds could have depended on which model it was."

Evidence need not be a proof. §8.1: `🎲` samples the context "and
evaluates `P`"; its record must give "the same result" to anyone who
re-runs it. Evidence, in a caller of `@sort`:

```
have %h : (sort_shape @sort.model %xs).head? = %xs.min? := 🎲
```

To evaluate `P` the worker needs a value for `@sort.model`.

* If it uses the handler the body names, the fuzzed evidence depended on
  which model it was. After `@sort` is rebound with another handler the
  caller is rewritten "with nothing rechecked" (§10.1); its statement now
  names the new model, and either carries evidence gathered under the old
  one or silently has none.
* If the model is opaque to the worker too, `P` cannot be evaluated, and
  whether the commit is rejected or the generator must sample models
  "known only to obey the contracts" is not said.

Options: a `🎲` over an opaque model samples the model from the `choices`
laws (needing a generator for them); or it is rejected; or the handler is
visible to `🎲` and a body change re-raises such statements.
