# CBRD-27430 A6 — Authorization epoch and statement cache invalidation on REVOKE

Replaces the superseded ADR 0048 `sm_touch_class` / `LC_FETCH_CATALOG_VERSION` design with `develop`'s `CBRD-28724` authorization epoch (`#9038`) and `CBRD-28482` statement cache (`#8811`) inside the folded server's in-process sessions.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | No grantee transaction that begins after a `REVOKE` commits runs a kept `stmt_cache` compilation or compiles a new plan on `t`, including after an H1 RR transaction that began before the `REVOKE`, compiled `t` after the `REVOKE` committed, and committed. | `CBRD-28724` (#9038), `CBRD-28482` (#8811), ADR 0048 superseding decision |
| C2 | When no `REVOKE` commits, a grantee session reuses its kept `Au_cache` bits across a commit without redundant recomputation. | `CBRD-28724` (#9038), `network_interface_cl.c:1348-1354` |

Non-blocking property (`REVOKE` takes no `SCH_M_LOCK` on `t`, so an open grantee read transaction does not block `REVOKE`): verified by reachability witness `witness-revoke-while-open` and runtime checks `cbrd_28482` / `cbrd_28724` C3.

## Refinement map (model -> code)

| Model | Code | One step because |
|---|---|---|
| `RUpdate` | `authenticate_grant.cpp:au_revoke_class` -> `heap_update_logical` -> `log_tran_table.c:logtb_mark_auth_modified` | sets `tdes->auth_modified = true` on the revoker's transaction descriptor; no `sm_touch_class` |
| `RCommitMvcc` | `log_manager.c:log_publish_commit` -> `logtb_complete_mvcc` | removes the revoker's MVCCID from active set so new snapshots see the REVOKE |
| `RCommitEpoch` | `log_manager.c:log_publish_commit` -> `logtb_move_auth_epoch_on_commit` | atomic increment of `logtb_Auth_epoch` after `logtb_complete_mvcc` |
| `RAbort` | `log_manager.c:log_abort_local` | clears `tdes->auth_modified` without moving `logtb_Auth_epoch` |
| `SBegin`, `SStmt`, `SNext` | session transaction/statement start; RC calls `db_invalidate_mvcc_snapshot_before_statement`; `db_stmt_cache.cpp:still_holds` fast-path checks `record->auth_version == au_authorization_cache_version()` | session-private |
| `SOtherSnap1`/`2`, `SAuSnap1`/`2` | `log_tran_table.c:logtb_get_mvcc_snapshot` | reads `logtb_Auth_epoch` into `tdes->snapshot_auth_epoch`, then calls `build_mvcc_info` |
| `SLockHint` | `network_interface_cl.c:locator_find_lockhint_class_oids` | acquires `SCH_S`/`IS` (does not conflict with `REVOKE`) and copies `logtb_get_auth_epoch_of_view` into `tm_Tran_auth_epoch` |
| `SAuCheck` | `authenticate_cache.cpp:check_kept` | session-private; clears `check_pending`, keeps `Au_cache` iff `kept_epoch != 0 && kept_epoch == tm_Tran_auth_epoch` |
| `SAuCompute` | `authenticate_cache.cpp:au_compute_privilege` | reads groups/grants through the transaction's MVCC snapshot |
| `SCommit` | `transaction_cl.c:tran_commit` -> `work_space.c:ws_clear_all_hints(committed=true)` -> `authenticate_cache.cpp:keep_for_next_transaction` | sets `check_pending = true`, increments `reset_version`, clears `tm_Tran_auth_epoch`, keeps `Au_cache` and `kept_epoch` |
| `SAbort` | `transaction_cl.c:tran_abort` -> `authenticate_cache.cpp:reset_authorization_caches` | clears `Au_cache`, `kept_epoch = 0`, sets `check_pending = true`, increments `reset_version` |

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `TypeOK` | invariant | variable types | — |
| `NoRevokedRun` | invariant | `~bad` | C1 |
| `NoRedundantRecompute` | invariant | `~badRecompute` | C2 |
| `IndInv` | invariant | inductive strengthening (Apalache `--length=1 --no-deadlock`) | C1–C2 |

## Fault model

| Fault | Modeled | Where / why not |
|---|---|---|
| error return / REVOKE rollback | yes | `RAbort` |
| grantee abort / lock timeout / deadlock | yes | `SAbort` |
| interrupt / cancel | yes | same exit as `RAbort` / `SAbort` |
| OOM | no | fails statement/commit before caching privilege bits |
| crash / `kill -9` | no | `logtb_Auth_epoch` starts at `time(NULL) << 20`, caches are in-memory only |
| concurrent DML | no | DML does not write authorization catalogs |
| vacuum | no | preserves versions visible to active snapshots |
| HA log apply | no | apply runs SQL through `heap_update_logical` (`logtb_mark_auth_modified`) |
| nested statement (SP SQL) | no | RC drops snapshot at statement boundary; same-tx behavior unchanged |
| fairness | — | safety claims only |

## Mutants

| cfg | Defect re-enabled | Expected | Claim |
|---|---|---|---|
| `mutant-epoch-before-mvcc` | `logtb_move_auth_epoch_on_commit` runs before `logtb_complete_mvcc` | `violation NoRevokedRun` | C1 |
| `mutant-build-before-epoch-read` | `build_mvcc_info` runs before reading `logtb_Auth_epoch` | `violation NoRevokedRun` | C1 |
| `mutant-current-epoch-not-snapshot` | `locator_find_lockhint_class_oids` returns live `logtb_Auth_epoch` instead of `snapshot_auth_epoch` (H1) | `violation NoRevokedRun` | C1 |
| `mutant-no-epoch-move` | `logtb_move_auth_epoch_on_commit` skipped | `violation NoRevokedRun` | C1 |
| `mutant-no-version-bump` | `keep_for_next_transaction` does not bump `reset_version` | `violation NoRevokedRun` | C1 |
| `mutant-no-lockhint-epoch` | `locator_find_lockhint_class_oids` leaves `tm_Tran_auth_epoch = 0` | `violation NoRedundantRecompute` | C2 |

## Witnesses

| cfg | Outcome |
|---|---|
| `witness-revoke-while-open` | `REVOKE` commits while a grantee holds `sLock` (C3) |
| `witness-same-tran-then-refused` | pre-`REVOKE` tx succeeds after `REVOKE`, next tx refused |
| `witness-h1-rr-then-refused` | RR tx builds snapshot before `REVOKE`, compiles after `REVOKE`, commits, next tx refused |
| `witness-kept-reused` | second tx reuses kept `Au_cache` + `stmt_cache` when no `REVOKE` |
| `witness-revoke-aborted` | `REVOKE` rolls back |

## Dead expressions

Lines `219,220,233,234,303,304,317,318` (`SOtherSnap1`/`2`, `SAuSnap1`/`2` `THEN` branches): mutant-only (`build-before-epoch-read`), marked with `\* dead-ok: mutant-only branch (build-before-epoch-read)`. Witness ghost branches are gated by `TrackWitness = FALSE` in main/scale/mutant/apalache cfgs and marked with `\* dead-ok: witness-only ghost`.

## Bounds

Main: `NS = 2, MaxStmt = 3, AllowRR = TRUE`. Scale: `NS = 2, MaxStmt = 4`. Apalache: `IndInv` with `--length=1 --no-deadlock`. TLAPS 요청 없음.

## Result

`tools/tla/tla-check --final --workers 4 docs/tla/CBRD-27430-A6` → `RESULT: OK` (17/17 pass, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-A6-20261219-225807-2217316`):

- Main (`RevokeRecompile.cfg`, `NS=2, MaxStmt=3, AllowRR=TRUE, TrackWitness=FALSE`): 4,688,553 / 1,221,428 distinct, depth 42, 60s — `NoRevokedRun` (incl. H1), `NoRedundantRecompute`, `IndInv` all hold.
- Scale (`RevokeRecompile.scale-4stmt.cfg`, `NS=2, MaxStmt=4`): 21,270,945 / 5,487,724 distinct, depth 52, 288s — PASS.
- Apalache (`RevokeRecompile.apalache-indinv.cfg`): `IndInv` PASS (13s).
- Mutants: 6/6 killed (2–3s each).
- Witnesses: 5/5 reached (1–3s each), including `witness-revoke-while-open` and `witness-h1-rr-then-refused`.
- Trace validation: `witness-trace-revoke-while-open` (95/87, depth 28, 1s), `witness-trace-h1-rr-then-refused` (77/73, depth 23, 1s), `reject-stale-grant-after-revoke` (69/65, depth 21, 2s — properly rejected).
