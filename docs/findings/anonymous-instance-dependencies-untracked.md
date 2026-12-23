# Anonymous `instance` dependencies cannot be tracked by `DepEdge` or `sym_iface_changed`

## Contract paths

- `docs/spec/08-codebase-and-bootstrap.md` (§8.1–§8.2)
- `lemmyi/store.demand` (`DepEdge`, `sym_iface_changed`, `classify_commit_conflicts`)

## What is wrong

`docs/spec/08-codebase-and-bootstrap.md` §8.1 assigns every `instance` a transparent interface hash ("what dependents check against"), and §8.2 admits anonymous instances (`instance C[…] { … }`) keyed as `ConflictKey.Anon(file, ord, DeclKind.Instance)` (`sym=_`). However, `lemmyi/store.demand` defines `DepEdge { user_key : ConflictKey, used_sym : Symbol }` and `sym_iface_changed` looks up only `ConflictKey.Named(DeclKind.Demand | DeclKind.Def | DeclKind.Instance, s)`. A dependent therefore cannot record a `DepEdge` to an anonymous `instance`, and modifying or removing an anonymous `instance` never classifies dependents as `read` or `affected` in `classify_commit_conflicts`.

## Evidence

Compiling `lemmyi/store.demand` with `lemmy0d` and calling `lem_fn_sym_iface_changed` on `[DeclObj { key := ConflictKey.Anon("a.lemmy", 0, DeclKind.Instance), id_hash := 1, iface_hash := 1 }]` versus `[..., id_hash := 2, iface_hash := 2]` with `._` returns `false`, and `DepEdge` has no `ConflictKey` field to target `ConflictKey.Anon`.

## Candidate options

1. Key `DepEdge` on a `ConflictKey` (or explicit dependency target) and check interface changes by target key in `classify_commit_conflicts`.
2. Give every `instance` (including anonymous ones) a canonical synthetic `Symbol` derived from its class and canonical static arguments (matching §3.1 global coherence and §8.1 specialization symbol encoding) so it uses `ConflictKey.Named(DeclKind.Instance, sym)`.
3. Specify in §8.1–§8.2 that anonymous instances are tracked via a separate class-coherence key outside `DepEdge` and `sym_iface_changed`.
