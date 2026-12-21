# Core compilation crashes on a modest sequence of conditional blocks

`docs/spec/08-codebase-and-bootstrap.md` §8.4 requires `lemmy0` to parse,
validate, and compile Core. A valid function containing 140 consecutive
conditional checks instead terminates with signal 11. This occurs both on
`main` (`08e24b2`) and on the comparison-lowering change (`4207b88`); it is
not introduced by comparison lowering.

Generate the input with:

```python
checks = []
for i in range(140):
    checks.extend([
        f"%a{i}=add i1 0,0", f"%b{i}=icmp eq i1 %a{i},0",
        f"br %b{i}, yes{i}, no{i}", f"no{i}:", "ret(7)", f"yes{i}:",
    ])
source = ('export "main" fn @main() → (i32) {\ne:\n'
          + '\n'.join(checks) + '\nret(42)\n}\n')
open('many-blocks.core', 'w').write(source)
```

Running `build/lemmy0 many-blocks.core` produced subprocess return code
`-11` and no diagnostic in both trees. Every SSA name is unique, every use
is dominated by its definition, and each conditional's true successor
continues to the next check. Execution should finish with 42.

Add a regression demand and remove the failure in Core parsing or checking;
the observation does not identify which phase crashes. Larger surface
comparison tests currently encounter this existing limitation too.
