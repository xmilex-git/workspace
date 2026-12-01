# CBRD-28489 — Parallel scan worker init/finalize cleanup and error handoff (`PxScanCleanup`)

Engine read at `origin/develop` `95d0fdc4cc` (`src/query/parallel/px_scan/px_scan_task.cpp`,
`px_scan_result_handler.cpp`, `px_scan.cpp`, `src/heaplayers/lea_heap.c`).
Related: CBRD-28539 (`level == 0` `scan_start_scan` error overwrite, separate ticket).

trace-exempt: design-phase grilling spec for CBRD-28489 before implementation (existing code defects reproduced in JIRA on `ba4bddb8d` and modeled by `mutant-code-*` cfgs)

## Design tree (grilling ledger)

| # | Decision | Status | Where in the model |
|---|---|---|---|
| D1 | `finalize()` NULL-XASL guard on non-clone path: group `hjoin_rtf_unbind_clone`, non-clone 2-pass `qexec_clear_xasl` + `XASL_SET_FLAG(m_xasl, XASL_DECACHE_CLONE)`, and final `qexec_clear_xasl` under `if (m_xasl != nullptr)` | settled (R1 Q1) | `GuardDecacheFlag = "guard"`; `mutant-code-decache-null.cfg` killed |
| D2 | `m_scan_func_ptr` allocation gated by `if constexpr (MERGEABLE_LIST \|\| BUILDVALUE_OPT)` + NULL check + `if (er_errid() == NO_ERROR) er_set(ER_OUT_OF_VIRTUAL_MEMORY)` (because `hl_lea_alloc` under `use_system_malloc=yes` returns NULL without `er_set`) | settled (R1 Q1) | `ScanFuncMode = "guarded_erset"`; `mutant-code-scanfunc-leak.cfg`, `mutant-code-scanfunc-oom.cfg`, `mutant-scanfunc-no-erset.cfg` killed |
| D3 | `XASL_SNAPSHOT` failure handoff included in CBRD-28489: (a) `get_valid_read_spec()`/`read()` checks `m_interrupt_p` and returns `S_ERROR` so leader never hangs when a worker fails in `initialize()`, and (b) `write_finalize()` guards `tl.list_id_header_p != nullptr` after `write_initialize()` OOM | settled (R1 Q2-A) | `SnapshotErrMode = "fix_both"`; `mutant-code-snapshot-hang.cfg` and `mutant-code-snapshot-writefin-null.cfg` killed |
| D4 | Scope boundary with CBRD-28539 (`level == 0` `scan_start_scan` error overwrite when `level > 1`): keep out of CBRD-28489; leave `level` loop body intact | settled (R1 Q3) | CBRD-28539 is Open (sohee jung); Claims locked as C1..C4 |

## Claim and sources

| ID | Claim | Kind | Source |
|---|---|---|---|
| C1 | No worker ever dereferences a NULL `m_xasl` (`XASL_SET_FLAG`), NULL `m_scan_func_ptr` (`m_scan_func_ptr[i]`), or NULL `tl.list_id_header_p` (`write_finalize`). | safety | CBRD-28489 Expected Result 1 & 2; `px_scan_task.cpp:465,690`; `px_scan_result_handler.cpp:535` |
| C2 | `XASL_SNAPSHOT` never allocates `m_scan_func_ptr`, and every worker that reaches `done` has released `m_scan_func_ptr`, `m_xasl_state`, open scans, `tpl_buf`, XASL clone + cache fix, and `m_xasl_unpack_info`. | safety | CBRD-28489 Expected Result 2; `px_scan_task.cpp:460-471,592-598,660-715` |
| C3 | Every worker failure in `initialize()` (including `m_scan_func_ptr` OOM under `use_system_malloc=yes`) moves a non-empty error (`er_errid() != NO_ERROR`) into `m_err_messages` and sets `m_interrupt`, so the leader returns `S_ERROR` with a real error code. | safety | CBRD-28489 Expected Result 2; `px_scan_task.cpp:61-68`; `px_scan.cpp:1987-1991`; `lea_heap.c:330-351` |
| C4 | For every `result_type` (`MERGEABLE_LIST`, `BUILDVALUE_OPT`, `XASL_SNAPSHOT`), when workers finish (normally or after `initialize()` failure), the leader never hangs in `read()` and eventually terminates (`done_ok` or `done_err`). | safety + liveness | CBRD-28489 Expected Result 1 ("질의가 에러로 끝나고, 서버는 계속 동작한다"); `px_scan_result_handler.cpp:558-647,739-750,1492-1509` |

## Refinement map (model -> code)

| Model | Code (`origin/develop` `95d0fdc4cc`) | One step because |
|---|---|---|
| `WorkerCloneOk` | `px_scan_task.cpp:task::clone_xasl` (`L750-821`) | `m_px_lock_mutex` around cache/unpack, then worker-private `qexec_deep_copy_xasl_state` |
| `WorkerCloneFailEarly` | `px_scan_task.cpp:task::clone_xasl` (`L758-763,776-782`) + `execute` (`L61-65`) | returns before `m_xasl` or backing is set; `m_err_messages` under `m_mutex`, atomic `m_interrupt` |
| `WorkerCloneFailFind` | `px_scan_task.cpp:task::clone_xasl` (`L764-770,783-789`) + `execute` (`L61-65`) | backing held (`m_xasl_clone`/`m_xasl_cache_entry` or `m_xasl_unpack_info`), `m_xasl == nullptr` |
| `WorkerCloneFailState` | `px_scan_task.cpp:task::clone_xasl` (`L809-818`) + `execute` (`L61-65`) | `m_xasl != nullptr`, `m_xasl_state == nullptr`; `er_set` ensures `er_errid() != NO_ERROR` |
| `WorkerOpenScansOk` / `WorkerOpenScansFail` | `px_scan_task.cpp:task::initialize` (`L189-458`) + `execute` (`L61-65`) | worker-private `m_xasl` scan specs |
| `WorkerAllocScanFuncOk` / `WorkerAllocScanFuncOom` | `px_scan_task.cpp:task::initialize` (`L460-471`) + `lea_heap.c:hl_lea_alloc` (`L328-353`) | worker-private heap allocation; `hl_lea_alloc` skips `er_set` when `use_system_malloc=yes` |
| `WorkerInitHandlersOk` / `WorkerInitHandlersFail` | `px_scan_task.cpp:task::initialize` (`L473-577`), `px_scan_result_handler.cpp:write_initialize` (`L244-381,1647-1690`) | worker-private TLS + atomic `m_.list_id_header_index.fetch_add(1)` / mutex `m_.writer_results_mutex` |
| `WorkerLoopDone` | `px_scan_task.cpp:task::loop` (`L1204-1320`) | exits on completion or `m_interrupt != NO_INTERRUPT` |
| `WorkerFinScanFunc` | `px_scan_task.cpp:task::finalize` (`L592-598`) | worker-private `db_private_free_and_init` |
| `WorkerFinHandlers` | `px_scan_task.cpp:task::finalize` (`L618-623,660-667`), `px_scan_result_handler.cpp:write_finalize` (`L406-555,2612-2745`) | `m_result_mutex` (`activeResults--`) or release-store `m_list_closed = true` |
| `WorkerFinXasl` | `px_scan_task.cpp:task::finalize` (`L669-693`) | worker-private `m_xasl_state` and `m_xasl` clear + `XASL_SET_FLAG(m_xasl, XASL_DECACHE_CLONE)` |
| `WorkerFinBacking` | `px_scan_task.cpp:task::finalize` (`L694-715`) + `execute` `done_guard` (`L54-59`) | `m_px_lock_mutex` around retire/unfix/free_unpack + `m_result_mutex` around `signal_worker_done` |
| `LeaderFinish` | `px_scan_result_handler.cpp:read` (`L731-982,1492-1528`), `get_valid_read_spec` (`L558-647`), `px_scan.cpp:manager::next` (`L1919-2007`) | leader exits `read()` when all workers done or interrupted, drains workers, swaps `m_error_messages[0]` |

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `TypeOK` | invariant | domains and bounds of all variables | — |
| `NoNullDeref` | invariant | `~nullDerefXasl /\ ~nullDerefScanFunc /\ ~nullDerefSnapHdr` | C1 |
| `NoScanFuncLeak` | invariant | `~snapAllocScanFunc /\ (\A w : done => ~wScanFuncHeld[w])` | C2 |
| `CleanResources` | invariant | every `done` worker holds no scan_func, state, clone, cache fix, unpack, open scan, or tpl_buf | C2 |
| `ValidErrorReported` | invariant | `~emptyErrMoved /\ ~badLeaderErr` | C3 |
| `NoLeaderHang` | invariant | `(\A w : done) /\ lpc = "read" => LeaderCanFinish` | C4 |
| `LeaderTerminates` | liveness | `<>(lpc \in {"done_ok", "done_err"})` under `FairSpec` | C4 |
| `IndInv` | inductive invariant | implies C1..C4 (`PxScanCleanupInd.apalache-indinv.cfg`) | C1..C4 |

## Fault model and environment assumptions

| Fault | Status | Notes |
|---|---|---|
| error return | modeled | `clone_xasl` (3 failure points), `open_scans`, `write_initialize` |
| interrupt / query cancel | modeled | `m_interrupt = "WORKER_ERR"` stops other workers in `loop()` and wakes leader |
| lock timeout, deadlock victim | N/A | no lock requests inside worker `finalize()`; `xcache_find_xasl_id_for_execute` lock failure is covered by `WorkerCloneFailEarly` |
| conditional latch failure | N/A | no conditional latches in init/finalize lifecycle |
| OOM | modeled | `stx_map_stream_to_xasl`, `qexec_deep_copy_xasl_state`, `m_scan_func_ptr` (with and without `use_system_malloc=yes`), `write_initialize` `tpl_buf` |
| crash / `kill -9` | N/A | process-level crash terminates server; in-memory worker private heap |
| spurious wakeup | N/A | all wait loops use `while` + `wait_for(50us)` |
| concurrent DML / vacuum / checkpoint / HA / nested SP | N/A | resource lifecycle is worker-private + leader-worker handoff only |
| Fairness (`FairSpec`) | assumption | weak fairness on every worker's steps and on `LeaderFinish` (OS scheduler + `wait_for(50us)` bounded wait) |

## Mutants

| Cfg | Mutation | Expected violation | Claim |
|---|---|---|---|
| `PxScanCleanup.mutant-code-decache-null.cfg` | `GuardDecacheFlag = "none"` (current code) | `NoNullDeref` | C1 |
| `PxScanCleanup.mutant-code-scanfunc-leak.cfg` | `ScanFuncMode = "code_leak_only"` (current code alloc on `XASL_SNAPSHOT`) | `NoScanFuncLeak` | C2 |
| `PxScanCleanup.mutant-code-scanfunc-oom.cfg` | `ScanFuncMode = "code_oom_only"` (current code missing NULL check) | `NoNullDeref` | C1 |
| `PxScanCleanup.mutant-scanfunc-no-erset.cfg` | `ScanFuncMode = "guarded_no_erset"` (NULL check without `er_set`) | `ValidErrorReported` | C3 |
| `PxScanCleanup.mutant-code-snapshot-hang.cfg` | `SnapshotErrMode = "fix_write_finalize_only"` (`get_valid_read_spec` omits interrupt check, as in current code) | `NoLeaderHang` | C4 |
| `PxScanCleanup.mutant-code-snapshot-writefin-null.cfg` | `SnapshotErrMode = "fix_interrupt_only"` (`write_finalize` asserts `list_id_header_p != nullptr`, as in current code) | `NoNullDeref` | C1 |
| `PxScanCleanup.mutant-skip-free-scanfunc.cfg` | `Mutant = "skip_free_scan_func"` | `CleanResources` | C2 |
| `PxScanCleanup.mutant-skip-retire-clone.cfg` | `Mutant = "skip_retire_clone"` | `CleanResources` | C2 |
| `PxScanCleanup.mutant-skip-free-unpack.cfg` | `Mutant = "skip_free_unpack"` | `CleanResources` | C2 |
| `PxScanCleanup.mutant-skip-signal-done.cfg` | `Mutant = "skip_signal_done"` | `NoLeaderHang` | C4 |

## Witnesses

| Cfg | Reachable outcome |
|---|---|
| `PxScanCleanup.witness-clone-fail-clean.cfg` | non-clone `clone_xasl` fails, worker finalizes cleanly, leader ends with `done_err` |
| `PxScanCleanup.witness-scanfunc-oom-clean.cfg` | `m_scan_func_ptr` OOM under `use_system_malloc=yes`, leader ends with valid `done_err` |
| `PxScanCleanup.witness-snapshot-init-fail-clean.cfg` | `XASL_SNAPSHOT` worker fails in `initialize()`, leader ends cleanly with `done_err` |
| `PxScanCleanup.witness-all-ok.cfg` | all workers succeed, leader ends with `done_ok` |

## Dead expressions

All dead expressions in the pass cfgs (`PxScanCleanup`, `PxScanCleanup.live`, `PxScanCleanup.scale-3w`) are mutant-only branches exercised by their corresponding `mutant-*` cfgs:
- `PxScanCleanup.tla:161`, `PxScanCleanup.tla:162`, `PxScanCleanup.tla:166`: `RecordWorkerErr` body when called from the `ScanFuncMode = "code_oom_only"` branch at line 311 (exercised by `mutant-code-scanfunc-oom.cfg`; the live `RecordWorkerErr` calls evaluate normally).
- `PxScanCleanup.tla:308`, `PxScanCleanup.tla:309`, `PxScanCleanup.tla:310`, `PxScanCleanup.tla:312`, `PxScanCleanup.tla:313`: `ScanFuncMode = "code_oom_only"` pre-fix NULL dereference branch (exercised by `mutant-code-scanfunc-oom.cfg`).
- `PxScanCleanup.tla:463`: `GuardDecacheFlag = "none"` pre-fix `XASL_SET_FLAG(m_xasl, XASL_DECACHE_CLONE)` NULL dereference branch (exercised by `mutant-code-decache-null.cfg`).
- `PxScanCleanup.tla:485`: `Mutant = "skip_retire_clone"` branch (exercised by `mutant-skip-retire-clone.cfg`).
- `PxScanCleanup.tla:491`: `Mutant = "skip_free_unpack"` branch (exercised by `mutant-skip-free-unpack.cfg`).

## Bounds

- Main & live: `NW = 2`, all 3 `resultType`s, both `usesClone`, both `hasInnerJoin`, both `useSysMalloc`.
- Scale: `NW = 3`.
- Inductive (`PxScanCleanupInd.apalache-indinv.cfg`): Apalache `IndInv /\ Next => IndInv'` for `NW = 2`.

## Result

- Date: 2026-12-01
- Verdict: `RESULT: OK` (TLAPS 요청 없음)
- Run dir: `.git_ignored_dir/scratch/tla/CBRD-28489-20261201-191420-3147350`
- Engine read: `origin/develop` `95d0fdc4cc` / `63fc2c4a43` (`src/query/parallel/px_scan/` identical)
- Main (`PxScanCleanup.cfg`): `states=104800/42952 depth=20 5s` — PASS
- Liveness (`PxScanCleanup.live.cfg`): `states=104800/42952 depth=20 7s` — PASS
- Scale (`PxScanCleanup.scale-3w.cfg`): `states=5187992/1478208 depth=29 85s` — PASS
- Inductive (`PxScanCleanupInd.apalache-indinv.cfg`): Apalache `35s` — PASS
- Mutants (10/10 killed):
  - `mutant-code-decache-null`: `violation NoNullDeref` (`4734/2741`, depth 5)
  - `mutant-code-scanfunc-leak`: `violation NoScanFuncLeak` (`3505/2120`, depth 4)
  - `mutant-code-scanfunc-oom`: `violation NoNullDeref` (`1548/1104`, depth 4)
  - `mutant-scanfunc-no-erset`: `violation ValidErrorReported` (`1640/1155`, depth 4)
  - `mutant-code-snapshot-hang`: `violation NoLeaderHang` (`57645/25470`, depth 11)
  - `mutant-code-snapshot-writefin-null`: `violation NoNullDeref` (`37281/16897`, depth 8)
  - `mutant-skip-free-scanfunc`: `violation CleanResources` (`54125/23516`, depth 10)
  - `mutant-skip-free-unpack`: `violation CleanResources` (`10843/5680`, depth 6)
  - `mutant-skip-retire-clone`: `violation CleanResources` (`12387/6352`, depth 6)
  - `mutant-skip-signal-done`: `violation NoLeaderHang` (`70065/29635`, depth 11)
- Witnesses (4/4 reached): `witness-all-ok`, `witness-clone-fail-clean`, `witness-scanfunc-oom-clean`, `witness-snapshot-init-fail-clean`
- Spec sha256 (from `summary.txt`):
  - `6b669c1824c191674f6992482d5e796e3a6b1585cd4ed01866a4ff76bff0aac0  PxScanCleanup.tla`
  - `af80a01a4cdf15493f1d6d7b9231b16c0f08935a5964822023fed45cd884091e  PxScanCleanupInd.tla`
  - `08f1c28b462b73c53a10226f95699b66b7e9ceb70f4ae2b019964d49941badae  PxScanCleanup.cfg`
  - `3cd9ae4521c280c40d1d5379f64e0f31a9a425d284f8413a6b1d8b6e5c8251c3  PxScanCleanupInd.apalache-indinv.cfg`
