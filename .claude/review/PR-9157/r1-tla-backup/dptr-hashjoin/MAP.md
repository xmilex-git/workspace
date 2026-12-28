# PxDptrHashJoin — PR CUBRID/cubrid#9157 (CBRD-28837) at e32df65203

Review model.  px_scan_checker now lets the outer scan go parallel when a correlated dptr or a
subquery below it holds a hash join; each px_scan worker then runs the dptr's hash join in its
own XASL clone, and the clone goes back to the XASL cache clone pool that every session shares.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C0 | A dptr / subquery hash join with nothing a worker cannot run leaves the outer scan parallel. | JIRA CBRD-28837 Expected Result (Q1-Q3); PR body Purpose |
| C5 | A session variable in the probe keys, a non-PARALLEL_ENABLE SP in the ON condition or build keys, or the outer block's own serial hash join keeps the outer scan serial. | PR body Implementation ("세션 변수·SP·직렬 전용 식 ... 계속 직렬", "바깥 블록 자신의 해시 조인 판정은 그대로"); TC #4977 Cases 8-10 |
| C1 | Every outer row's dptr result reaches the gather exactly once (same answer as the serial run). | JIRA Expected Result values; PR body Remarks (결과가 NL·직렬 판과 같음) |
| C2 | A worker's build state and runtime filter list are freed by the worker that allocated them and never overwritten while allocated; none is left when the leader returns. | PR body ("워커끼리 공유하는 것이 없고"); AGENTS.md (a worker's private allocation is never freed by the leader) |
| C3 | A clone back in the shared pool carries no build state or list of the run that used it. | CBRD-27484 (clone pool shared with other sessions' leaders); px_scan_task.cpp finalize comment |
| C4 | SHOW TRACE of the parallel run reports the dptr's hash build as the serial run does. | CBRD-28345 trace format agreed for HASH BUILD / hash_probe / RUNTIME FILTER; develop serial trace of JIRA Q1. **Scope narrowed: review session judgment (P41)** - its counterexample changes no query result (diagnostic output only), so C4 is not in the head's pass cfgs; it stays checked by `mutant-merge-scan-only` (the head merge, violation expected) and `fix-merge` (candidate fix, pass), and is a Non-blocking review finding. |
| L1 | The query ends. | any query |

## Refinement map (model -> code at e32df65203)

| Model | Code | One step because |
|---|---|---|
| `LDecide` | px_scan_checker.cpp `process_xasl_node_recursive` -> `check<false> (XASL_NODE *)` -> `dptr_subtree_worker_safe_impl`, `check_own_hash_join` | runs once on the leader before any worker exists |
| `Decide(plain)` | `dptr_subtree_worker_safe_impl` scan-level loop: `TARGET_HASH_PROBE` -> `check<false> (probe_key_list)` only; `HASHBUILD_PROC` case no longer gated | decision table |
| `Decide(probeKeySess)` | same loop, `check<false> (specp->s.hash_probe_node.probe_key_list)` sees `SESSION_STATE_ACCESS` | decision table |
| `Decide(onSP)` | `flags \|= check<false> (arg->during_join_pred)` (added by the PR) | decision table |
| `Decide(buildKeySP)` | aptr recursion `dptr_subtree_worker_safe_impl (HASHBUILD, false)` -> `check<false> (arg)` | decision table |
| `Decide(outerNoPHJ)` | `check_own_hash_join`: the block's own `TARGET_HASH_PROBE` with `ACCESS_SPEC_FLAG_NO_PARALLEL_SCAN` | decision table |
| `LSerial` | serial execution, unchanged by the PR | abstract |
| `LJoin` | px_scan leader waits for every worker task | join |
| `WStart(w)` | px_scan_task.cpp `task::clone_xasl` -> `xcache_clone_fixed_entry` | under `m_px_lock_mutex` |
| `WTake(w)` | px_scan input hands the worker its next outer row (leaf/page range) | the dispenser's hand-out is one atomic claim |
| `WBuild(w)` | query_executor.c `qexec_execute_mainblock_internal` on the dptr: `hjoin_prepare_chain_before_aptrs` (stats memset), HASHBUILD aptr: `hjoin_build_start` (`hjoin_build_clear` of the last state, `new HJOIN_BUILD_STATE`), fill, `hjoin_build_end` | clone-private: only this worker reaches the clone |
| `WBuildErr(w)` | `hjoin_build_start` OOM after its clear (state none) or an error while filling; `exit_on_error` of the HASHBUILD block does not clear the state | clone-private |
| `WAttach(w)` | query_hash_join.c `hjoin_prepare_chain_after_aptrs`: `calloc` of `target->rtf_list`, entry pointing at `bs->rtf` | clone-private |
| `WProbe(w)` | the dptr's probe stage scan loop; the dptr result reaches the outer row | clone-private |
| `WProbeErr(w)` | an error in the dptr's scan loop -> `exit_on_error` of `qexec_execute_mainblock_internal`; list and state stay on the clone | clone-private |
| `WRelease(w)` | query_executor.c -> `hjoin_chain_release_rtfs` (copies RTF counters into `proc.hashbuild.stats`, `hjoin_rtf_free_list`) | clone-private |
| `WMerge(w)` | px_scan_task.cpp `task::finalize` -> `trace_storage_for_sibling_xasl::merge_xasl_tree` -> xasl_iteration.cpp `xasl_merge_stats` | under `m_mutex`; at the head it merges `xasl_stats`, `spec_list->s_id.scan_stats`, groupby, sq_cache, memoize, never `proc.hashbuild.stats` or `hash_probe_node.stats` |
| `WRetire(w)` | `task::finalize`: `qexec_clear_xasl` (HASHBUILD -> `hjoin_build_clear`, `hjoin_rtf_free_list`) on the worker thread, then `xcache_retire_clone` | the clear is clone-private; the retire is under `m_px_lock_mutex` |
| `cnt`, `badFree`, `leaked`, `built` | ghosts | |

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `ParallelWhenEligible` | invariant | the plain shape is judged parallel | C0 |
| `SerialWhenBlocked` | invariant | only the plain shape is judged parallel | C5 |
| `ResultEq` | invariant | a run without error gathers every row once | C1 |
| `OwnerFree`, `NoLeakAtJoin` | invariant | no free by a non-owner, no overwrite; nothing left at the join | C2 |
| `PoolClean` | invariant | every pooled clone is clean | C3 |
| `TraceShowsBuild` | invariant | a parallel run that built reports the build in the leader's HASHBUILD stats | C4 |
| `Finishes` | liveness, WF per process (faults unfair) | the leader joins | L1 |
| `IndInv` | inductive invariant (Apalache, NR = 3) | implies C0, C1, C2, C3, C5 (C4 is not in it: the head violates it) | C0-C3, C5 |

## Fault model

| Fault | Modeled as |
|---|---|
| error return | `WBuildErr` (OOM in `hjoin_build_start`, an error while filling), `WScanErr` + `WProbeErr` (an error in the dptr's scan loop, an error between the attach and the loop) |
| interrupt / query cancel | a sibling's error sets `err`; every other worker stops at its next `WTake` (px interrupt checked per outer row) |
| lock timeout, deadlock victim | an error return of the dptr's scans: `WScanErr` |
| conditional latch failure | not applicable: the PR adds no latch; the dptr's scans keep their own latch protocol |
| OOM | `WBuildErr` with the state none (the `new` failed after the clear) |
| crash / kill -9 | not modeled: the build state and lists are process memory, nothing survives |
| spurious wakeup | not applicable: no condition wait in the mapped steps (the join is px_scan's, unchanged) |
| concurrent DML, vacuum | not applicable: the claims are about clone-private state and the checker verdict; the scans' MVCC is unchanged by the PR |
| checkpoint, page flush, replacement | not applicable: no page is held across a mapped step |
| HA log apply | not applicable |
| nested statement (SP SQL) | a non-PARALLEL_ENABLE SP is the `onSP` / `buildKeySP` shape, which the checker keeps serial (C5) |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-base` | merge-base checker: a dptr hash join keeps the outer scan serial (the JIRA defect) | `ParallelWhenEligible` violated | C0 |
| `mutant-no-during` | drop `check<false> (arg->during_join_pred)` in `dptr_subtree_worker_safe_impl` | `SerialWhenBlocked` violated | C5 |
| `mutant-no-probe-key` | drop the probe-key check in the dptr walk and in `sibling_check (ACCESS_SPEC_TYPE *)` (both sites, P74) | `SerialWhenBlocked` violated | C5 |
| `mutant-no-own-hj` | drop `check_own_hash_join` | `SerialWhenBlocked` violated | C5 |
| `mutant-dup-take` | the row hand-out as a load and a store instead of one claim | `ResultEq` violated | C1 |
| `mutant-leader-clears` | the leader frees the workers' clone state after the join | `OwnerFree` violated | C2 |
| `mutant-no-clear-start` | `hjoin_build_start` without its `hjoin_build_clear` | `OwnerFree` violated | C2 |
| `mutant-no-clear-finalize-join` | `task::finalize` without `qexec_clear_xasl` | `NoLeakAtJoin` violated | C2 |
| `mutant-no-clear-finalize-pool` | same | `PoolClean` violated | C3 |
| `mutant-merge-scan-only` | the head's `xasl_merge_stats` (scan and xasl stats only) | `TraceShowsBuild` violated | C4 |

Code mutants (P90, env `CUBRID_TLA_MUTANT` in the instrumented build, TC `cbrd_28837` + `_36_guava/cbrd_28345` by adhoc CTP):

| Code mutant | Run | Result |
|---|---|---|
| none | `sql-20261211T065440Z-1131018` | 5/5 OK |
| `no-during` | `sql-20261211T065500Z-1136414` | `cbrd_28837` NOK: Case 9 (`f_ident` in the ON condition) gets `Error:-21019` and the server leaves a core in a `parallel-query` thread (3.8 GB, container libc: frames not resolvable on the host) -> the outer scan went parallel over a non-PARALLEL_ENABLE SP, as `mutant-no-during` shows |
| `no-probe-key` | `sql-20261211T065520Z-1141736` | 5/5 OK: Case 8's session variable is caught a second time by the dptr root's `check<false> (arg)` -> `sibling_check (XASL_NODE *)` -> `sibling_check (ACCESS_SPEC_TYPE *)` (`TARGET_HASH_PROBE` probe keys, `SESSION_STATE_ACCESS` -> `CANNOT_PARALLEL_SCAN`); the dptr-walk line is kept by the PR's own text ("hash probe 스펙은 probe 키만 검사"), and the model mutant removes both sites (P74, P90) |
| `no-own-hj` | `sql-20261211T065540Z-1146624` | `cbrd_28345_slot_spill_reversal` NOK (Case 4: the outer block's own `no_parallel_hash_join` no longer keeps the driving scan serial) |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-parallel-joined` | a parallel run with a build joined without error |
| `witness-error-joined` | a parallel run joined after a worker's error |
| `witness-rebuild-own` | a worker about to rebuild over its own previous row's state (the clear in `hjoin_build_start`) |
| `PxDptrHashJoinTrace.witness-trace-ok` | `traces/ok.log`: 2 workers, 6 outer rows all on one worker (one leaf), 24 events |
| `PxDptrHashJoinTrace.witness-trace-errprobe` | `traces/errprobe.log`: division by zero in the dptr select list at row 3: `WRelease` then `WProbeErr`, 16 events |
| `PxDptrHashJoinTrace.witness-trace-errbuild` | `traces/errbuild.log`: division by zero in the build key at row 3: `WBuildErr bs=0`, 13 events after the fold |
| `PxDptrHashJoinTrace.reject-attach-before-build` | `ok` with its first `WBuild` and `WAttach` swapped: refused |
| `PxDptrHashJoinTrace.reject-retire-before-merge` | `ok` with the first `WRetire` before the first `WMerge`: refused |

## Dead expressions (pass cfg)

| Line | Why never evaluated |
|---|---|
| PxDptrHashJoin.tla:105 | `LJoin`'s `leader-clears` branch: `mutant-leader-clears` only |
| PxDptrHashJoin.tla:106 | same branch |
| PxDptrHashJoin.tla:131 | `leaked' = TRUE` of `mutant-no-clear-start` only (the head clears in `hjoin_build_start`) |
| PxDptrHashJoin.tla:192 | `WRetire` without the clear: `mutant-no-clear-finalize` and `mutant-leader-clears` only |

## Counterexamples

| cfg | Classification |
|---|---|
| `PxDptrHashJoin` (head, `FixMerge = FALSE`) violated `TraceShowsBuild` before C4 was narrowed (run `dptr-hashjoin-20261211-160607-1258590`, `RESULT: FAILED (1)`) | **Hole H1**, narrowed out of the head pass set by review session judgment (P41), every step maps to code: workers build in their clones (`WBuild`), `WMerge` = `xasl_merge_stats` copies no `proc.hashbuild.stats` / `hash_probe_node.stats`, the leader's HASHBUILD node never ran. Runtime reproduction: JIRA Q1 on the PR optdebug build e32df65203 prints `HASH BUILD #1 (... rows: 0, method: memory)`, no `RUNTIME FILTER` line, `SCAN (hash_probe: #1), (time: 0, readrows: 0, readkeys: 0, rows: 0)`; develop dd84074ab8 (serial) prints `rows: 4`, `RUNTIME FILTER (keys: 4, rows: 500, dropped: 499)`, probe `readrows: 1, rows: 4`; the filter does run in the workers (perf record: `eb_rtf_kid` samples on all 4 worker threads). The trace runs show the same: every `WMerge` logs `hs=0`. Candidate fix `fix-merge` (merge the hash stats under the same mutex) passes. |
| Apalache CTI 1 (`lst = "start"`, `cnt[2] = 1`) | IndInv too weak: `SerialCnt` extended to `lst = "start"` |
| Apalache CTI 2 (`built = FALSE`, `hst[c1] = 1`, `WMerge` with `FixMerge`) | IndInv too weak: `HstBuilt` added |

## Bounds and limits

- TLC: 2 workers, 3 clones, 3 rows, 5 shapes; scale 3 workers, 4 clones, 4 rows; liveness 2 workers, 2 rows.
- Apalache inductive check: role sets and NR = 3 fixed (`Rows = 1..NR` is a function domain, P59).
- The checker is a decision table over five shape classes, not a model of `process_xasl_node_recursive`'s walk.
- Not modeled: the trace merge of other subquery stats, a second statement taking a pooled clone (C3 states the pool's content instead), the leader's own serial run.

## Trace validation

- Build: scratch worktree `~/dev/cubrid-worktree/pr9157-tla` at e32df65203 + 68 added lines (0 removed), optdebug install `~/optdebug/CUBRID-pr9157-tla`.
- Events (`CUBRID_TLA_TRACE=<file>`, `seq` from one atomic under one mutex): `WStart` / `WRetire` in px_scan_task.cpp (`clone_xasl` after `xcache_clone_fixed_entry`, `finalize` before `xcache_retire_clone`, both under `m_px_lock_mutex`, `c` = clone root pointer), `WBuild` after `hjoin_build_end` succeeds, `WAttach` in `hjoin_prepare_chain_after_aptrs` per RTF entry, `WRelease` in `hjoin_chain_release_rtfs` per stage with a list, `WBuildErr` (`bs` = build state still set) / `WProbeErr` at `exit_on_error` of `qexec_execute_mainblock_internal`, `WMerge hs=0` after `merge_xasl_tree`.
- `traces/convert.py` names threads and clones by first appearance and folds the dptr's `WProbeErr` that follows its own HASHBUILD's `WBuildErr` (one failure, two blocks).
- Hidden steps: `LDecide`, `LJoin`, `WTake`, `WProbe`, `WScanErr`.
- Runs on a CS optdebug server (port 1707, `test_mode=yes`), `parallel(2)`, `o.k <= 6`: the 6 outer rows sit in one leaf, so one worker ran them all and the other started and ended with none.

## Result

- 2026-12-11, `tools/tla/tla-check .claude/review/PR-9157/tla/dptr-hashjoin`: **`RESULT: OK`**, 23 PASS, run dir `.git_ignored_dir/scratch/tla/dptr-hashjoin-20261211-161400-1317462`.
- C4 narrowed out of the head's pass cfgs by review session judgment (P41): main `PxDptrHashJoin` pass (32506 states, depth 26), `scale-3-workers` pass (14651228 states, depth 35, 267 s); C4 itself: `mutant-merge-scan-only` (head merge) violation as expected, `fix-merge` pass (32518 states).
- Earlier run before the narrowing: `dptr-hashjoin-20261211-160607-1258590`, `RESULT: FAILED (1)` = the head cfg on `TraceShowsBuild` (hole H1, runtime reproduced).
- Apalache `apalache-indinv` pass (IndInv inductive, NR = 3); TLAPS: 요청 없음.
- Trace build: e32df65203 + TLATRACE (68 added lines), optdebug `~/optdebug/CUBRID-pr9157-tla`; 3 runs accepted, 2 corrupted runs refused.
- sha256 841c94b18cfb72175b30833440b486085bb27053b0361dc1c8ce9c9a325dfc50  PxDptrHashJoin.tla
- sha256 77e9a79d3eef9032441f82031f853f9266c79ff462b1d5964ee5cc7a873c9696  PxDptrHashJoinTrace.tla
- sha256 aa2a8704abab703d68a6660af670a3929d56d595e00dd6fdba59dc990a849030  PxDptrHashJoinTraceData.tla
