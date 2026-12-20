# `⚠️` over "functions that refine a hole-free sketch" is underdetermined

`SPEC.md` §8.1: a reflectable statement is built from "comparisons,
boolean connectives, pure instructions and functions that refine a
hole-free sketch (§5.1), so that the daemon can derive an `i1` expression
`e`", and `⚠️` "is sugar for computing `e`, branching on it".

Before this change the clause named total functions with an empty row and
no linear parameters. A function that refines a hole-free sketch need be
none of those (§8.6: `refines` is "about results, not structure"; a
demanded function may carry `/ { Alloc }` and bundles with `lin`
binders). Evidence: the statement mentions sketch `s`, and

```
fn @a(%x : i64) → ret(%r : i64) refines s / { Alloc }     ; not total
fn @b(%x : i64) lin (%o : R) → ret(%r : i64) lin (%o1 : R) refines s / {}
```

* Which of `@a`, `@b` does `e` call? Neither is named by the statement,
  which mentions only `s`.
* Calling `@a` needs `Alloc` in the enclosing row and may not return;
  calling `@b` needs an `R` the site may not hold. Is the `⚠️` rejected,
  or does the row of the enclosing function silently grow?
* If no function refines `s`, is the statement reflectable?

Options: reflectable functions are total, have an empty row and no linear
parameters, and the statement names the function, not the sketch; or the
daemon compiles the sketch itself (§8.4 compiles pure definitions).
