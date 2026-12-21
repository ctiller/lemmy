# Foreign-call finding cites absent filesystem contracts

`docs/findings/foreign-call-memory-effects-unspecified.md` says
`docs/spec/08-codebase-and-bootstrap.md` §8.4 routes reads through
`extern "C" "lem_fs_read"` and `docs/spec/03-generics-and-effects.md`
§3.4 specifies the buffer mutation of `Fs.Raw.read`.

Neither cited section contains that interface; searching `docs/spec/` and
`docs/SPEC.md` finds neither name. The supplied owner transcript also does
not specify these interfaces. The foreign-call transition in
`lemmyi/step.demand` does lack a memory-effect choice, so that independent
observation remains supported.

Remove the unsupported filesystem paragraph or cite an actual checked-in
contract. A pending design must not be presented as an existing normative
requirement.
