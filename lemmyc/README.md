# Self-Hosted Lemmy Compiler (`lemmyc`) and Proof Checker (`lemmyk`)

`lemmyc/` contains the filesystem-based, self-hosted Lemmy compiler (`lemmyc`),
standalone CIC proof-evidence checker (`lemmyk`), and native Stage-4/5 `lemmyi`
operational-semantics harness (`lemmyi_main.lemmy`). All files under `lemmyc/`
are authored strictly in Bootstrap-Lemmy (zero user-defined `form` declarations)
so Stage-2 `build/lemmy2` compiles them to Core IR without an elaboration
interpreter.

## Modules

- **Frontend**: `ast.lemmy`, `lex.lemmy`, `io.lemmy` (DAG `include` loader and
  CLI parser), `parse.lemmy` (full multi-stratum parser), `forms.lemmy`
  (hygienic `form` expander), `check.lemmy` (type, capability, TCB, provenance,
  place, and well-founded `decreases` checker), `prover.lemmy` (`auto`,
  tactics, CIC proof elaboration, `--deny`, `meets` gates).
- **Lowering & Runtime**: `runtime_core.lemmy` (self-contained Erased Core IR
  RC+COW runtime with persistent AVL `Map`/`Set` and refcounted `ListBuf`),
  `lower_core.lemmy` (pre-erasure proof metadata extraction, Core IR lowering,
  and in-language `lower`), `cli.lemmy`, `main.lemmy`.
- **IR, Optimizer, & Backends**: `ir.lemmy`, `opt.lemmy` (proof-gated `O0`/`O1`/`O2`
  passes), `elf64.lemmy`, `backend_x86_64.lemmy` (direct ELF64 + Linux syscall
  stubs), `backend_aarch64.lemmy`, `backend_spirv.lemmy` (SPIR-V 1.3),
  `backend_wgsl.lemmy` (WGSL), and `models.lemmy`.
- **Evidence & Kernel**: `evidence.lemmy` (LMEV v1 codec + SHA-256 Merkle
  statement hashing), `kernel.lemmy` (independent CIC type checker), and
  `lemmyk_main.lemmy`.
- **Native Coverage Fuzzer**: `fuzz.lemmy` (zero-dependency 64 KiB edge-coverage
  mutation fuzzer using `MAP_SHARED` bitmaps, fork/alarm isolation, SHA-256
  deduplication, and crash/timeout minimization) and `lemmyc/fuzz/` (targets
  `demo`, `lemmyk`, `frontend`, `pipeline`, drivers, and curated seed corpora).
- **Content-Addressed Codebase Store, Daemon, & CLI**: `store.lemmy`
  (§8.1–§8.3 alpha-normalized hashing, presentation sidecars, `.lemmy/manifest`,
  lossless round-trip checkout, semantic 3-way merge & buildable forks, bijective
  inline notes, GFM slugs & `⚓` anchor checking/rewriting), `ipc.lemmy` (`LMD1`
  framed AF_UNIX IPC, PID/lockfile helpers, atomic writes, zero-shell exec),
  `vcs.lemmy` (working-tree scanner, lossless round-trip verifier, zero-shell
  Git runner, `0755` hook installer), `daemon.lemmy` & `lemmyd_main.lemmy`
  (`lemmyd` local daemon with §8.2 `goals [--json]` and `status --evidence`),
  and `lemmy_cli.lemmy` & `lemmy_main.lemmy` (`lemmy` CLI).

## CLI Usage

```sh
./build/lemmyc2 [options] <input.lemmy...> -o <out>
./build/lemmyc2 --fuzz <target.lemmy> [fuzzer options]
```

Key flags: `--target=x86_64|aarch64|spirv|wgsl`, `--standalone`,
`--opt=O0|O1|O2`, `--jobs=N`, `--coverage`, `--fuzz`, `--ptr-width=32|64`,
`--facts=proved|any`, `--trust=verified|mebro`, `--emit-core`,
`--check-demands`, `--verify-evidence`, `--audit-tcb`,
`--deny=unimplemented|sorry|checked|trap|fuzzed`.

## Bootstrap Targets (Stages 3–5)

- `make lemmyk1 lemmyc1` / `make check-stage3`: Stage-3 binaries compiled from
  `lemmyc/` via `build/lemmy2` → `build/lemmy0-fast` → sharded C99 (`-DLEM_FS`).
- `make lemmyk2 lemmyc2 lemmyi2` (`make lemmyc`): Stage-4 native x86_64 ELF64
  binaries compiled directly by `build/lemmyc1 --target=x86_64 --standalone`
  and linked statically (`ld.lld` auto-detected, fallback `$(LD)`, zero C99).
- `make lemmyk3 lemmyc3 lemmyi3`: Stage-5 native x86_64 ELF64 binaries
  recompiled by `build/lemmyc2`.
- `make check-stage45`: Forced-knot gate verifying byte-for-byte identity
  (`lemmyc2 == lemmyc3`, `lemmyk2 == lemmyk3`, `lemmyi2 == lemmyi3`), CIC
  evidence checks, native `lemmyi3` execution alongside `lemmy0-tables`, all 4
  targets, `--emit-core`, `--audit-tcb`, DAG `include`, user `form`s,
  in-language `lower`, and `meets safe`.
- `make check-fuzz`: Native coverage-guided fuzzer suite (deterministic corpus
  replay, `target_demo` 6-byte magic-ladder crash + minimization, timeout
  capture, `lemmyc --fuzz` CLI, `--in-process` mode, and live smoke fuzzing of
  `lemmyk`, `frontend`, and `pipeline`).
- `make fuzz-demo`, `make fuzz-lemmyk`, `make fuzz-frontend`,
  `make fuzz-pipeline`: Run standalone native coverage-guided fuzzers (override
  duration/flags via `FUZZ_ARGS="--time 30"`), saving discoveries under
  `build/fuzz/<target>/`.
- `make lemmyd lemmy`: Native static x86_64 ELF64 binaries (`build/lemmyd` and
  `build/lemmy`) compiled directly by `build/lemmyc2 --target=x86_64 --opt=O2 --standalone`
  and statically linked (zero C99 runtime dependencies).
- `make check-daemon`: Comprehensive E2E verification suite (`lemmyc/check/daemon.sh`)
  covering static ELF & isolation gates, AF_UNIX daemon lifecycle & hardening,
  lossless repo round-trip ingest/checkout/fmt, atomic commits & renames &
  `stale-form` re-expansion, `status --evidence` & tamper detection, `docs ack`
  & notes/GFM slugs, §8.2 `goals [--json]`, 3-way merge & buildable forks, and
  Git hook/pipeline integration.
- Component suites: `make check-lemmyc-kernel`, `make check-lemmyc-backends`,
  `make check-lemmyc-frontend`, `make check-fv`, `make check-daemon`.
