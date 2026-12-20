# A demand and what meets it are both "bound to the name"

`SPEC.md` §8.6: "Code may refer to a demanded name before anything meets
it"; a `demand fn` is met when "a body with exactly that interface is
bound to the name"; and meeting "binds a definition to the demanded
name … Neither changes the demand."

§10.2: "A namespace maps names to hashes", one hash per name, and
references are "resolved to hashes" (§10.1). The demand is an object with
its own identity (§10.1 table).

Evidence: `demand fn @parse …` is committed, `@user` calls `@parse`, then
an implementation of `@parse` is committed.

* If the name now maps to the implementation, the demand is no longer
  reachable by name, yet `lemmy status` and `lemmy burndown` (§10.4) must
  keep counting it as met, and a later change to the body's signature
  must be caught as un-meeting it.
* If the name still maps to the demand, `@user` references the demand's
  hash and never the body, so nothing can be built.
* Whether `@user`, committed against the demand, is "rewritten
  automatically" (§10.2) to the body depends on the demand's interface
  hash equalling the function's. §10.1 gives the first as "what it
  demands" and the second as the signature and row; equality is not
  stated.

Options: demands live in their own name space, keyed by the same name;
or a name maps to a pair (demand, definition); and state that a `demand
fn`'s interface hash is the interface hash of a `fn` with that signature.
