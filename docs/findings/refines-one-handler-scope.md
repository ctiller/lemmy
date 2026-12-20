# `refines`: one model per function, per installation, or per call?

`SPEC.md` §8.6: "`refines S` in a signature means: there is one handler
for the sketch's row such that on every call the modelled results equal
`S` applied, under that handler's model". Also: "To a caller the model is
some model obeying the contracts", and the handler "is part of the body,
not the interface (§10.1): retuning `cutoff` … changes no dependent."

Evidence: a caller sorts two slices with equal models and wants

```
ghost %h : r1 = r2          ; r1, r2 the modelled results of two calls to @sort
```

* If the existential is per function ("one handler … every call"), `%h`
  holds, but the caller's statement must mention that function's model.
  It is then a term fixed by `@sort`'s body: rebinding `@sort` with
  another handler changes the statement, so dependents are not unchanged;
  and a program holding old and new `@sort` (stale dependents, §10.2)
  must not identify the two models.
* If it is per call (`∃ model` in each result), nothing changes on
  rebinding, but `%h` is unprovable and "one handler" says nothing.

A handler also closes over machine parameters (§6.2), so
`fills SortChoices T by @tuned(%cutoff)` has a different model per
installation; "that handler's model" is then not one model at all.

Options: per-call existential; or an opaque per-function model that is
part of the interface; and either forbid or define handlers with
run-time parameters as fillings.
