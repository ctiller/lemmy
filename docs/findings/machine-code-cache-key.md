# Three different cache keys for compiled code

`SPEC.md` §10.4: "Machine code is cached by the hash of the erased body,
so `build` compiles only what has never been compiled for that target."

* §9.3: "Passes run before erasure where they can use proofs", and
  `facts` selects which statements they rely on. Two functions with one
  erased body and different proofs, or one function under `facts := Proved`
  and `Any`, may compile differently but share the §10.4 key.
* `opt`, `trust` and `features` (§9.3) change the output and are not in
  the key.
* §9.2 keys lowered bytes by the expression hash "and the compiler
  version"; §10.4 has no compiler version, so an upgraded `lemmyc` is
  served old code.
* §5.3 keys an instance by "the generic's hash, the normal forms of the
  static arguments, and the target", a third rule; and §6.2 specialises a
  known handler into the callee, so the callee's code depends on its call
  site.

Fix when clear: one key, stated once: the pre-erasure definition (or
instance), target, options, compiler version, and whatever was
specialised in.
