# `extern "open"` path-byte validity (embedded NUL and empty paths) is unspecified

`docs/spec/01-core.md` §1.6 defines `extern "open"`'s `flags ∈ {0, 1, 2}` and
`mode = 0` as opening "the file named by the `n` path bytes as ISO C `fopen`
mode `"rb"` (`0`), `"wb"` (`1`), or `"ab"` (`2`) does; returns `fd ≥ 0` or
`< 0`", while deleting `docs/findings/bootstrap-filesystem-open-flags.md`, which
also asked which byte paths `extern "open"` accepts.

ISO C `fopen` takes a NUL-terminated `const char *` with no length parameter,
whereas `extern "open"` passes `(path : ptr, n : i64)`. Neither
`docs/spec/01-core.md` §1.6 nor `lemmyi/step.demand` (`exec_extern_call`,
`"open"` branch) specifies what happens on an embedded `0x00` byte or `n = 0`:

- One implementer (as in `bootstrap/lemmy0_fs.h` and `bootstrap/check/lemmy2-fs.sh`
  on `[97, 0, 98, 99]`) rejects embedded NUL bytes and `n = 0` with `-1`.
- Another implementer copying `n` bytes, appending `'\0'`, and calling `fopen`
  silently truncates `[97, 0, 98, 99]` at the first NUL and opens or truncates
  `"a"`, returning `fd ≥ 0`.
- `lemmyi/step.demand` permits both: an execution of `extern "open"` on
  `[97, 0, 98, 99]` (`n = 4`, `flags = 2`, `mode = 0`) with oracle `sys_ret = 5`
  yields `Event.SysOpen([97, 0, 98, 99], 2, 0, 5)` and `Exited(5)`, and
  `lemmyi/check/c99_refinement.demand` runs `extern "open"(null, 0, 0/1/2, 0)`
  with `sys_ret = 4096`.

Candidate resolutions:
1. Require in `docs/spec/01-core.md` §1.6 (and optionally `lemmyi/step.demand`)
   that `n = 0` or any embedded `0x00` byte in the `n` path bytes returns `< 0`.
2. Make `n = 0` and/or embedded `0x00` a *Requires* trap (`Stuck(...)`) in
   `docs/spec/01-core.md` §1.6 and `lemmyi/step.demand`.
3. State that path-byte syntax (empty paths, embedded `0x00`, separators) is
   host-defined and portable callers must pass non-empty, NUL-free paths.
