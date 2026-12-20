# *Grounded* reads as one level deep, and omits what a callee returns

`docs/SPEC.md` §8.4: "A statement is **grounded** when it is proved and so is
every statement its proof could have used: every hypothesis in scope at
its site, and, for a function's ghost parameters, what every caller
supplies." §9.4 restates it as "proved, with nothing unproved beneath
it", and emits no bounds check on its strength.

"So is" asks that the statements used be *proved*, not grounded.
Evidence:

```
a:  have %h1 : %i.toNat < %n.toNat := 🎲
    jmp b(...) ghost (lemma %h1)
b(...) ghost (%h2 : %i.toNat < %xs.length):
    %v = load f32, %e using %o by (Readable.elem %i %h2)
```

The `load`'s statement is proved. The one hypothesis it could use is
`%h2`, supplied by the `jmp`, whose statement (closed over `%h1`) is
proved. `%h1` is not in scope at the `load`. By the sentence the `load`
is grounded; by §9.4's restatement it is not. This is the hole two
deleted findings named, one step further out.

The sentence lists the ghost parameters "every caller supplies" and not
the ghost *results* a callee returns: `%r = call @g(...) as ghost (%h)`,
where `@g` proved `%h` from a `🎲` of its own that is out of scope at
its `ret`.

Also §9.4: `dispatch` requires "the proof that the buffers split to be
grounded, or checked there with `⚠️`"; §8.1 rejects a `⚠️` on a
statement that mentions a resource.

Fix: define grounded recursively: proved, and every statement that
supplied a hypothesis, block argument, call argument or callee result
it could use is grounded.
