# PxScanCteClone — parallel scan workers against the CTE results their clones read

PR #8440 review (CBRD-27351), fix commit `12bc28cd08` on the PR head `351a5892ed`
(worktree `~/dev/cubrid-worktree/pr8440-review`, branch `review/pr8440-px-cte`). Extends
`docs/tla/px-subquery-join/PxCteFirst.tla` (PR #8556, D18): that model proves the order inside
one block (every CTE ends before an aptr that reads it starts, C7); this one takes that order as
the leader's `cte` before `cap` and models what the order did not cover, the XASL clones of a
parallel scan's workers.

## Claim and sources

| Claim | Kind | Sentence | Source |
|---|---|---|---|
| C1 | safety (equivalence) | Every reader of a CTE result, a subquery a worker of a parallel scan runs again or the leader's own reader, reads the whole result the CTE made. | SQL semantics; CBRD-27351 AC "결과 불변"; PR #8440 body, known bugs 1 and 2; PR #8556 design "CTE는 먼저 끝나고 읽는 쪽은 그 결과를 읽는다" (D18) |
| C2 | safety | No worker destroys a list its own clone does not hold (the leader's CTE result). | `px_scan_task.cpp` clone_xasl comment "The worker's own copy on its own heap: it frees it in finalize"; CUBRID rule "a PEEK (borrowed) pointer is never freed" (CLAUDE.md, Engine edits) |
| C3 | safety | A clone back in the XASL cache's pool names its own list, empty, and its CTE has not run. | memory `xasl-clone-pool-shared-by-px-workers` (CBRD-27484: "when a worker mutates its clone, restore it in finalize() unconditionally") |
| C4 | safety (cost) | One execution runs the CTE once (ghost `cteRuns`). | CBRD-27351 AC "lineitem 스캔 1회"; PR #8440 body "본문은 한 번만 실행" |

## Refinement map

| Action | Code site (12bc28cd08) | Protection | One step because |
|---|---|---|---|
| LTake | `qmgr_process_query` -> `xcache_find_xasl_id_for_execute` (leader clone) | xcache entry clone list latch | the pop is one call under the entry's latch |
| LCte | `query_executor.c` `qexec_execute_cte` (via `qexec_execute_ctes_first` or the aptr loop) | leader thread only (no worker exists yet) | the CTE's list and status are written by the leader alone before any scan of it opens |
| LCap | `px_scan.cpp` `manager::next`, first call -> `pre_execution_info::capture_cte_lists` | leader thread, before `push_task` | runs before the first task is pushed (`m_task_started` false); workers read the map only after |
| LJoin | `px_scan.cpp` manager close / `m_worker_manager` wait | leader waits for every task | the scan's `pre_execution_info` and tasks end with it |
| LUse | the leader's other readers of the CTE (hash join build, outer SELECT) | leader thread | reads after the join |
| LClear | `qmgr_process_query` end: `qexec_clear_xasl` of the root, `xcache_retire_clone` | leader thread | one call chain at query end |
| WClone | `px_scan_task.cpp` `task::clone_xasl` (`xcache_find_xasl_id_for_execute` or `stx_map_stream_to_xasl`) | `m_px_lock_mutex` | the clone is private to the worker after the unlock |
| WBind | `task::bind_cte_lists` (called in `initialize` after the precomputed values) | worker-private clone; leader map read-only | the map is complete before the task was pushed |
| WRead | a predicate subquery run again in the worker (`EXECUTE_REGU_VARIABLE_XASL` -> `qexec_execute_mainblock` -> list scan of `ACCESS_SPEC_LIST_ID`) | read-only list pages of a closed list | the leader's list is closed and unchanged until the query ends |
| WFail | any error or interrupt in `initialize` after the clone (`execute` calls `finalize` anyway) | — | `finalize` runs on every return of `initialize` (`px_scan_task.cpp` `execute`) |
| WFin | `task::finalize`: `unbind_cte_lists`, then `qexec_clear_xasl` (2 passes when not a cache clone), then `xcache_retire_clone` / `free_xasl_unpack_info` | worker-private clone | the clone is the worker's until the retire under `m_px_lock_mutex` |

The clear in WFin may or may not reach the CTE node (`\E reach \in BOOLEAN`): `qexec_clear_xasl` starts from the scan block and reaches it only through a regu var's subquery and its list spec (`qexec_clear_regu_var` TYPE_LIST_ID/TYPE_CONSTANT, `qexec_clear_access_spec_list` TARGET_LIST with `XASL_DECACHE_CLONE`); when it reaches it, `qexec_clear_xasl_head` destroys the named list and resets the status.

## Fault table

| Fault | Modeled | Where |
|---|---|---|
| error return | yes | WFail from `cl` (precomputed value error before bind) and `bd`; WClone may fail before any clone |
| interrupt / query cancel | yes | same as WFail (the worker leaves `initialize`/`loop` and `finalize` runs) |
| lock timeout, deadlock | not applicable | no lock in the mapped code |
| conditional latch failure | not applicable | no page latch in the mapped code (list pages are read by the existing list scan) |
| OOM | not modeled | `m_borrowed_ctes.push_back` / `std::map::emplace` throw `std::bad_alloc` like the precomputed-value map beside them; the worker thread dies, as for those |
| crash / kill -9 | not applicable | temp lists only; no durable state |
| spurious wakeup | not applicable | no condition wait in the mapped code |
| concurrent DML, vacuum, checkpoint, HA | not applicable | the CTE result is a temp list of this query |
| nested statement | not applicable | a nested statement gets its own XASL_STATE root (`qexec_execute_query`) |
| clone pool shared across executions | yes | `NE = 2` (scale 3): a clone a worker retired is the next leader's (witness `reuse-worker-clone`) |

## Mutants

| Mutant | Removes | Rejected by |
|---|---|---|
| head | capture and bind (PR head 351a5892) | NoWrongRead (C1) |
| no_unbind | the restore in finalize | NoForeignDestroy (C2), PoolClean (C3) |
| status_kept | the status restore only | PoolClean (C3): when the clear does not reach the CTE the retired clone keeps XASL_SUCCESS and the next leader skips its CTE |
| capture_early | the XASL_SUCCESS check and the order of PxCteFirst C7 (P74: the order is the second protection) | NoWrongRead (C1) |
| worker_runs_cte | the borrow; the worker runs the CTE in its clone | CteOnce (C4) |

With the order kept (main cfg), removing the XASL_SUCCESS check alone survives: every CTE ends before the parallel scan that reads it opens (`PxCteFirst` C7, `qexec_execute_ctes_first`; serial: the CTE is first in the aptr list, `pt_set_aptr`). The check stays as the guard for a parallel scan inside the CTE's own body, which captures while the CTE runs.

## Witnesses

| Witness | Outcome |
|---|---|
| worker-read | a worker bound to the leader's list reads the full result |
| fail-after-bind | a worker fails after the bind and finalize gives the list back |
| reuse-worker-clone | the second execution's leader takes a clone a worker retired |

## Dead expressions (main cfg)

| Line | Expression | Why dead |
|---|---|---|
| PxScanCteClone.tla:77 | LCte, a CTE already XASL_SUCCESS | mutant-only: a clean clone from the pool (C3) never holds a run CTE; fires in status_kept / no_unbind |
| PxScanCteClone.tla:121, PxScanCteClone.tla:122 | WBind, worker runs the CTE | mutant-only (worker_runs_cte) |
| PxScanCteClone.tla:127 | WBind, nothing captured | mutant-only (head): with the order of C7 the capture always finds the leader's CTE run |

## Bounds

Main: NC = 3 clones, NW = 2 workers, NE = 2 executions. Scale: NC = 4, NW = 3, NE = 3. Apalache: IndInv inductive for NC = 3, NW = 2, NE = 2 (role sets fixed).

## Result

- 2026-11-25, `tools/tla/tla-check --workers 4 .claude/review/PR-8440/tla/px-scan-cte-clone` -> `RESULT: OK`, run dir `.git_ignored_dir/scratch/tla/px-scan-cte-clone-20261125-124013-217113`.
- Main: 1814 states / 561 distinct, depth 21. Scale (NC 4, NW 3, NE 3): 99326 / 19240, depth 37. Invariants TypeOK, NoWrongRead, NoForeignDestroy, PoolClean, CteOnce, IndInv.
- Mutants 6 cfgs, all rejected (head, no_unbind x2, status_kept, capture_early, worker_runs_cte). Witnesses 3 reached.
- Apalache `apalache-ind`: IndInv (20 conjuncts) inductive, one step from every IndInv state, NC 3 / NW 2 / NE 2.
- TLAPS 요청 없음.
- Trace validation: build `~/optdebug/CUBRID-pr8440-instr` = `12bc28cd08` + TLATRACE lines (worktree `~/dev/cubrid-worktree/pr8440-tla-instr`, libcubrid sha256 `5f258118e7a555b6`), CS optdebug, one session, the cached plan of `select count-star from t, v2 a where t.k = a.k and (t.k in (select b.k from v2 b) or t.x = -1)` three times (300000 rows each): 18 events, accepted (`witness-trace-ok`, depth 40); the run with the first WBind moved before LCap refused at depth 3 (`reject-bind-before-capture`).
- Not covered: the reader's values (WRead is hidden; the run's row counts carry it), OOM in `push_back` / `emplace`, a parallel scan inside the CTE's own body (capture before the CTE ends: the XASL_SUCCESS check, see Mutants).

```
spec sha256:
075a44498cc94fef9daba56a0395575d11299cfeaf9739ccf6c7786fbf767a41  PxScanCteClone.tla
26286ac08554832e992a37fef61490d7a694c278aef28cb20de4c028da94978a  PxScanCteCloneTrace.tla
03b1d6b5809ebf37c34dc7dc820d3efc1f598a0c4532008a970e0b09bcf0ebbb  PxScanCteCloneTraceData.tla
590a473f1a6aa32608d41bba6d1fc1eb9a006d934fa6d578cddb4ab73a05032a  PxScanCteClone.apalache-ind.cfg
af982227e18fc51b5c93a12f2f49923a7b102aaaebacd98161ed759d44d599d8  PxScanCteClone.cfg
3ab462d55148dd8f3ba560e811be33fe491556bc0277af60d0d7fb57b9964ccd  PxScanCteClone.mutant-capture-early.cfg
2922ab5746824dab8b947d78ec5ea1bff91d14a9ffc81baa6ed62e691965d8aa  PxScanCteClone.mutant-head.cfg
7688e836ae4129e397b8a653632b699059bfe8f7e8b4f3b7109802188054949a  PxScanCteClone.mutant-no-unbind-pool.cfg
62d49a69b15efd84dc9fd9cbf2fdcb03ba833422b7d0715af49ffeef3ffcea67  PxScanCteClone.mutant-no-unbind.cfg
89a4cd309c914eb8b92bb5d6aa400b101d127b6cd1df719a7776450165de93eb  PxScanCteClone.mutant-status-kept.cfg
02f094dc89efc9893385eaaaf5c621f96ce93f71706e8804885690f7c7a6731a  PxScanCteClone.mutant-worker-runs-cte.cfg
8be756ae876a6989293fb541cb156782199720f447419772ed990da667301d24  PxScanCteClone.scale-3w.cfg
5d720344f130d98a587e0451c94f21be457f3e4a27485474efc6aaa58bd438d3  PxScanCteClone.witness-fail-after-bind.cfg
11485b35381ac7fad377f800ab402c72e9b2417a0bcce1bf182ba35a1d09d870  PxScanCteClone.witness-reuse-worker-clone.cfg
97799413ca93b3c00e02e06b46a96a1a8453d3225f9ecd87e5f02036027480cd  PxScanCteClone.witness-worker-read.cfg
7689a9acbd09dd4ed1a12563c754dcfa18ac3c91d6f064f88026c65399d67aa1  PxScanCteCloneTrace.reject-bind-before-capture.cfg
7f4b593c9fda4b9b30cb6465b1b86a38185bb979d241a7da8a49a48575d68a3e  PxScanCteCloneTrace.witness-trace-ok.cfg
767d0f9ecb59cfe2833b21871c4cb12a766942b5c18ad810b9fe4c4c48def508  MAP.md
```
