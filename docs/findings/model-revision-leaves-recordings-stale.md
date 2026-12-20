# Revising a machine model does not re-validate it

`SPEC.md` §8.5: "A later version of the model is re-validated against
every recording ever made." §8.6: each recording is

```
demand theorem rec_x86_000417 :
   ∃ tape, X86_64.run prog_000417 input_000417 tape = observed_000417
   needs proved
```

and "A model's validation state is then simply its demands: how many
exist, and how many are met."

§10.1: a statement's identity is its proposition, with names resolved to
hashes; a pure `def` is transparent, so its interface is the whole
definition. §10.2: when such a name is rebound, dependents "keep pointing
at the old definition" and are stale.

Evidence: rebind `X86_64.run` to a tighter, wrong model. Every recorded
demand still names the old `run` by hash and is still met by its old
tape. No demand mentions the new model, so its validation state is "none
exist, none unmet"; `lemmy status` shows stale dependents, not
refutations. Re-pointing the demands means changing each, which §8.6
calls a contract change that "is reviewed", for every recording ever
made.

`lemmyc`'s theorem, meanwhile, is stated against whichever `run` its own
definitions reference.

Options: a recording demand is generic over the model and instantiated
for each version automatically; or rebinding a model re-raises every
recording demand against it without review, and a build names the model
hash its validation counts refer to.
