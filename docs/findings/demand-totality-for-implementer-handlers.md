# "Total under its handlers" cannot be checked when the demand is committed

`SPEC.md` §8.6: "Every operation the sketch can perform must be given a
meaning by a demand handler: the one the implementer names for a hole …,
the trace handler the demand names for a traced capability. A sketch that
can reach an operation of a capability with no handler named … makes the
demand ill-formed, and it is rejected when the demand is committed, not
discovered by whoever tries to meet it."

For a `choices` capability the handler is named by the implementation
(`fn @sort … fills SortChoices T by @tuned`), which does not exist when
the demand is committed. Evidence, the section's own demand:

```
demand fn @sort (a : SliceMut T) → (a : SliceMut T)
   refines sort_shape
```

`sort_shape` reaches `cutoff`, `pivot` and `small`; no handler is named.
Read literally it is rejected at commit; read otherwise, the check
happens when someone tries to meet it, which the sentence rules out. The
owner's rule was about "their demanded handlers", the ones a demand
names.

The section's example handler is also partial for that sketch:
`model SortChoices.MedianOfThree (T) : Unit := on pivot xs => …` has no
case for `cutoff` or `small`. When that is an error is not said.

"Can perform" / "can reach" is undecided too: syntactic mention, or
reachable for some argument (undecidable for a pure function).

Options: the commit-time rule covers only handlers the demand names
(trace handlers, and holes pinned with `under`), and `fills` checks the
rest; say reachability is syntactic.
