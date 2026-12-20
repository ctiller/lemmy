# `Gpu.Uniform.get` lets the shader choose the uniform's value

`docs/SPEC.md` §9.5:

```
capability Gpu.Uniform static (T : MType) (tag : Tag) {
  fn get() ghost (u : ⟦T⟧) → ret(%p : ptr) lin (%r : Gpu.Frozen %p T u) / {}
}
```

and "`u` is the same in every invocation … A uniform is thus how a fact
the host knows becomes a proof every invocation can use."

`u` is a ghost *parameter* of `get`. The caller supplies ghost arguments
(§5), and in the member's theorem they are universally quantified
(§8.3). Nothing ties `u` to the entry's own `ghost (u : ⟦Params⟧)`, to
the handler, or to what the host passed at `dispatch`. Evidence, in any
entry holding the capability:

```
%p = call Gpu.Uniform.get() ghost (zero) as lin (%r)
%w = load i32, %p.width using %r
```

`%w` unfolds to `zero.width` (§4.2) whatever the host wrote. Two calls
with different arguments give two `Frozen` facts about one block. A
bound proved from the chosen value is grounded, no clamp is emitted
(§9.4), and the access is out of bounds. The signature also makes
`Gpu.HostUniform T (%v)` unimplementable: it must return
`Frozen %p T u` for every `u`.

Were `u` a ghost result instead, the entry's requirement `h` on its own
parameter `u` would say nothing about the value read.

Options: the value is a ghost resource the entry receives from
`dispatch` and `get` reads, as `C.did t` is threaded (§8.6); or `get`
returns `u` with a persistent fact equating it to a per-dispatch ghost
name the entry's parameters mention. `Gpu.ReadStorage`'s ghost length
raises the same question.
