# The build key omits the evidence state of `lemmyc`'s own passes

`SPEC.md` §10.4: "Anything that could change the bytes is in the key, so a
cached entry is never wrong, only unused." The key lists the definition,
"the state of each statement a pass was allowed to reason from", handlers,
target and options, and "the hash of `lemmyc`".

§9.3: under `trust := verified` "an optional pass that is not yet proved
is skipped". §8.4: "replacing a `🎲` with a proof changes no hash". The
second key item is about statements of the program being compiled (what a
pass reasons *from*), not the pass's own equivalence statement.

Evidence: build `@f` with `--trust=verified` while optional pass P is
fuzzed: P is skipped, bytes B1 are cached. Someone proves P's statement:
`lemmyc`'s hash is unchanged. Build `@f` again with the same options: the
key is identical, so B1 is served, though a fresh build now runs P and
gives B2. Two daemons with different cache histories return different
bytes, against §9.2 "For a given compiler version the bytes are identical
on every host", and the reply's list of "the passes that ran" (§9.3) is
wrong for one of them.

Fix when clear: add to the key the set of passes selected (or the state of
each pass's statements).
