# `lemmyi/check/store.demand` leaves `sym_iface_changed` under-constrained

## Contract paths

- `lemmyi/check/store.demand` (lines 27–70)
- `lemmyi/store.demand` (`sym_iface_changed`, `classify_commit_conflicts`)

## What is wrong

Lines 27–70 of `lemmyi/check/store.demand` leave five blind spots in pinning `sym_iface_changed`:

1. **Symbol filtering:** `.lib` is the only symbol whose `iface_hash` changes and the only `DepEdge.used_sym`.
2. **Non-zero base `iface_hash`:** every `base_decls` entry uses `iface_hash := 0`.
3. **Multi-kind coexistence:** `base_decls` never holds both `Named(Def, .lib)` and `Named(Demand | Instance, .lib)`, though `08-codebase-and-bootstrap.md` §8.2 and lines 73–74 permit both.
4. **`DeclKind.Proof` add/remove:** lines 66–69 check only modification (`0 → 1`), not addition or removal.
5. **Add/remove in `classify_commit_conflicts`:** `(none, some)` and `(some, none)` are checked only against `[]`, never through `classify_commit_conflicts` with sibling entries.

## Evidence

Each `lemmyi/store.demand` (`sym_iface_changed`) mutant passed all 7 demands under `lemmy0 --check-demands --demand-file lemmyi/check/store.demand` (no other `lemmyi/check/` file calls `sym_iface_changed` or `classify_commit_conflicts`):

- ignoring `s` and returning `true` when any `Demand`/`Def`/`Instance` key changed `iface_hash`;
- testing `t.iface_hash ≠ 0` instead of `b.iface_hash ≠ t.iface_hash`;
- short-circuiting to `check_k(DeclKind.Def)` when `Named(Def, s)` exists in `base_ds`;
- flagging `DeclKind.Proof` on `(none, some)` / `(some, none)`;
- requiring `base_ds.length == 0` / `target_ds.length == 0` on add/remove.

## Fix

In `lemmyi/check/store.demand`, add an unrelated changed symbol `.other`, a non-zero unchanged base `iface_hash`, co-located unchanged `Def` with changed `Demand`/`Instance` on `.lib`, `¬sym_iface_changed` on `Proof` add/remove, and add/remove via `classify_commit_conflicts`.
