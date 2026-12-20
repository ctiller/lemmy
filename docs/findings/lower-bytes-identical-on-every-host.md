# "Identical bytes on every host" against a build key that holds evidence

`SPEC.md` §9.2: "For a given compiler version the bytes are identical on
every host."

§10.4's build key holds, besides "the hash of `lemmyc`", "the state of
each statement a pass was allowed to reason from" and "the passes that
ran, which under `trust := verified` depends on which of the compiler's
own statements are proved". Evidence changes no hash (§8.1) and lives in
a per-store log that hosts exchange only on `pull` (§10.4).

Evidence: hosts A and B hold the same `lemmyc` hash and the same
`global @g = lower @f to X86_64 {…}`. A has pulled a proof of optional
pass P's statement, or of a statement in `@f` that B has only fuzzed.
Under `trust := verified`, or `facts := Proved`, A runs P or reasons
from the statement and B does not. Same compiler version, different
bytes. The deleted finding on the key cited this sentence; the key was
fixed and the sentence was not.

Since a `lower`ed global's bytes are embedded in programs and its
identity is the expression hash alone (§9.2), one program hash also
names different binaries on the two hosts.

Fix when clear: "for a given build key"; or make the bytes a function of
the expression by having `lower` name the pass set and evidence it used.
