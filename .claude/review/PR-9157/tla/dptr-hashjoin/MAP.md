# PxDptrHashJoin — PR CUBRID/cubrid#9157 (CBRD-28837) at b965baeaee (r2; r1 at e32df65203)

Review model.  px_scan_checker now lets the outer scan go parallel when a correlated dptr or a
subquery below it holds a hash join; each px_scan worker then runs the dptr's hash join in its
own XASL clone, and the clone goes back to the XASL cache clone pool that every session shares.
r2 adds 44f8dc851c: the worker's merge copies one clone's hash build and probe stats into the leader's
nodes (the greater by build rows, then probe rows; a tie keeps the leader's), and the final clear of a
cached plan resets both, on the leader's tree and on a retiring clone.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C0 | A dptr / subquery hash join with nothing a worker cannot run leaves the outer scan parallel. | JIRA CBRD-28837 Expected Result (Q1-Q3); PR body Purpose |
| C5 | A session variable in the probe keys, a non-PARALLEL_ENABLE SP in the ON condition or build keys, or the outer block's own serial hash join keeps the outer scan serial. | PR body Implementation ("세션 변수·SP·직렬 전용 식 ... 계속 직렬", "바깥 블록 자신의 해시 조인 판정은 그대로"); TC #4977 Cases 8-10 |
| C1 | Every outer row's dptr result reaches the gather exactly once (same answer as the serial run). | JIRA Expected Result values; PR body Remarks (결과가 NL·직렬 판과 같음) |
| C2 | A worker's build state and runtime filter list are freed by the worker that allocated them and never overwritten while allocated; none is left when the leader returns. | PR body ("워커끼리 공유하는 것이 없고"); AGENTS.md (a worker's private allocation is never freed by the leader) |
| C3 | A clone back in the shared pool carries no build state or list of the run that used it. | CBRD-27484 (clone pool shared with other sessions' leaders); px_scan_task.cpp finalize comment |
| C4 | SHOW TRACE of a parallel run without error reports the dptr's hash build as the serial run does. | CBRD-28345 trace format agreed for HASH BUILD / hash_probe / RUNTIME FILTER; r1 review inline 4884447332; commit 44f8dc851c message. (r1: narrowed out of the head's pass cfgs by review session judgment (P41) because the r1 head violated it; r2: back in full, the head merges the stats.) |
| C6 | The trace's hash build and hash probe stats come from one run of one clone, as the serial trace's last run. | commit 44f8dc851c ("Merge them as the last run of one clone, build and probe together"); author reply 4907787563 (`keys <= HASH BUILD rows`, `RUNTIME FILTER rows - dropped = hash_probe readrows`) |
| C7 | The trace of an execution of a cached plan shows no hash stats of an earlier execution, neither from the leader's tree nor from a pooled clone. | commit 44f8dc851c ("clear both at the final clear of a cached plan"); author reply 4907787563 (4 -> 3 rerun) |
| L1 | The query ends. | any query |

## Refinement map (model -> code at b965baeaee)

| Model | Code | One step because |
|---|---|---|
| `LDecide` | px_scan_checker.cpp `process_xasl_node_recursive` -> `check<false> (XASL_NODE *)` -> `dptr_subtree_worker_safe_impl`, `check_own_hash_join` | runs once on the leader before any worker exists |
| `Decide(plain)` | `dptr_subtree_worker_safe_impl` scan-level loop: `TARGET_HASH_PROBE` -> `check<false> (probe_key_list)` only; `HASHBUILD_PROC` case no longer gated | decision table |
| `Decide(probeKeySess)` | same loop, `check<false> (specp->s.hash_probe_node.probe_key_list)` sees `SESSION_STATE_ACCESS` | decision table |
| `Decide(onSP)` | `flags \|= check<false> (arg->during_join_pred)` (added by the PR) | decision table |
| `Decide(buildKeySP)` | aptr recursion `dptr_subtree_worker_safe_impl (HASHBUILD, false)` -> `check<false> (arg)` | decision table |
| `Decide(outerNoPHJ)` | `check_own_hash_join`: the block's own `TARGET_HASH_PROBE` with `ACCESS_SPEC_FLAG_NO_PARALLEL_SCAN` | decision table |
| `LSerial` | serial execution: the leader runs every dptr run in its own tree; each run resets the stats (`hjoin_prepare_chain_before_aptrs`, `hjoin_build_start`), so the last run's stay | abstract |
| `LNext` | query_executor.c `qexec_execute_query`: `qexec_clear_xasl (xasl, true, false)` after the trace was read: `hjoin_build_stats_reset` on HASHBUILD_PROC, the probe stats memset after `hjoin_probe_clear` in `qexec_clear_access_spec_list`; then the next execution of the same cache entry | leader-private after the join |
| `LJoin` | px_scan leader waits for every worker task | join |
| `WStart(w)` | px_scan_task.cpp `task::clone_xasl` -> `xcache_clone_fixed_entry` | under `m_px_lock_mutex` |
| `WTake(w)` | px_scan input hands the worker its next outer row (leaf/page range) | the dispenser's hand-out is one atomic claim |
| `WBuild(w)` | query_executor.c `qexec_execute_mainblock_internal` on the dptr: `hjoin_prepare_chain_before_aptrs` (build and probe stats reset), HASHBUILD aptr: `hjoin_build_start` (`hjoin_build_clear` of the last state, `new HJOIN_BUILD_STATE`, `hjoin_build_stats_reset`), fill, `hjoin_build_end` (`st->build_rows`, `rtf_keys`); `hb`/`hbm` = that run, `hp` = 0 | clone-private: only this worker reaches the clone |
| `WBuildErr(w)` | `hjoin_build_start` OOM after its clear (state none) or an error while filling; `exit_on_error` of the HASHBUILD block does not clear the state | clone-private |
| `WAttach(w)` | query_hash_join.c `hjoin_prepare_chain_after_aptrs`: `calloc` of `target->rtf_list`, entry pointing at `bs->rtf` | clone-private |
| `WProbe(w)` | the dptr's probe stage scan loop; the dptr result reaches the outer row | clone-private |
| `WProbeErr(w)` | an error in the dptr's scan loop -> `exit_on_error` of `qexec_execute_mainblock_internal`; list and state stay on the clone | clone-private |
| `WRelease(w)` | query_executor.c after the dptr's scan loop: `hjoin_probe_clear` (writes `hash_probe_node.stats` from the probe state), `hjoin_chain_release_rtfs` (copies RTF counters into `proc.hashbuild.stats`, `hjoin_rtf_free_list`); `hp`/`hpm` = that run | clone-private |
| `WMerge(w)` | px_scan_task.cpp `task::finalize` -> `trace_storage_for_sibling_xasl::merge_xasl_tree` -> xasl_iteration.cpp `xasl_merge_stats` -> `xasl_merge_hash_join_stats` (`xasl_hash_join_stats_greater`: build rows, rtf keys, probe rows, spilled rows, rtf applied, rtf off; the model folds them into a build magnitude then a probe magnitude) | the whole tree walk holds `m_mutex`; the leader reads the stats only after the join |
| `WRetire(w)` | `task::finalize`: `qexec_clear_xasl` (HASHBUILD -> `hjoin_build_clear`, `hjoin_rtf_free_list`, `hjoin_build_stats_reset`; probe spec -> `hjoin_probe_clear`, stats memset) on the worker thread, then `xcache_retire_clone` | the clear is clone-private; the retire is under `m_px_lock_mutex` |
| `cnt`, `badFree`, `leaked`, `built` | ghosts | |

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `ParallelWhenEligible` | invariant | the plain shape is judged parallel | C0 |
| `SerialWhenBlocked` | invariant | only the plain shape is judged parallel | C5 |
| `ResultEq` | invariant | a run without error gathers every row once | C1 |
| `OwnerFree`, `NoLeakAtJoin` | invariant | no free by a non-owner, no overwrite; nothing left at the join | C2 |
| `PoolClean` | invariant | every pooled clone is clean | C3 |
| `TraceShowsBuild` | invariant | a parallel run without error that built reports a build in the leader's HASHBUILD stats | C4 |
| `TracePair` | invariant | after a run without error the leader's build and probe stats hold the same run id | C6 |
| `TraceThisExec` | invariant | after a run without error the leader's stats hold only run ids of this execution | C7 |
| `Finishes` | liveness, WF per process (faults unfair) | the leader joins | L1 |
| `IndInv` | inductive invariant (Apalache, NR = 3, NE = 2) | implies C0-C7 (each property a named conjunct) | C0-C7 |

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
| `mutant-merge-scan-only` | the r1 head's `xasl_merge_stats` (scan and xasl stats only, no `xasl_merge_hash_join_stats`) | `TraceShowsBuild` violated | C4 |
| `mutant-split-pair` | build stats and probe stats each copied by their own comparison | `TracePair` violated | C6 |
| `mutant-no-reset-leader` | `qexec_clear_xasl` of the leader's tree keeps the hash stats | `TraceThisExec` violated (a tie keeps the earlier execution's stats) | C7 |
| `mutant-no-reset-clone` | a retiring clone keeps its hash stats | `TraceThisExec` violated (a clone that takes no row in the next execution merges the earlier one's) | C7 |
| `mutant-no-final-reset` | both resets removed (the code mutant `no-final-reset`) | `TraceThisExec` violated | C7 |

Code mutants of r1 (P90, env `CUBRID_TLA_MUTANT` in the instrumented build of e32df65203, TC `cbrd_28837` + `_36_guava/cbrd_28345` by adhoc CTP):

| Code mutant | Run | Result |
|---|---|---|
| none | `sql-20261211T065440Z-1131018` | 5/5 OK |
| `no-during` | `sql-20261211T065500Z-1136414` | `cbrd_28837` NOK: Case 9 (`f_ident` in the ON condition) gets `Error:-21019` and the server leaves a core in a `parallel-query` thread (3.8 GB, container libc: frames not resolvable on the host) -> the outer scan went parallel over a non-PARALLEL_ENABLE SP, as `mutant-no-during` shows |
| `no-probe-key` | `sql-20261211T065520Z-1141736` | 5/5 OK: Case 8's session variable is caught a second time by the dptr root's `check<false> (arg)` -> `sibling_check (XASL_NODE *)` -> `sibling_check (ACCESS_SPEC_TYPE *)` (`TARGET_HASH_PROBE` probe keys, `SESSION_STATE_ACCESS` -> `CANNOT_PARALLEL_SCAN`); the dptr-walk line is kept by the PR's own text ("hash probe 스펙은 probe 키만 검사"), and the model mutant removes both sites (P74, P90) |
| `no-own-hj` | `sql-20261211T065540Z-1146624` | `cbrd_28345_slot_spill_reversal` NOK (Case 4: the outer block's own `no_parallel_hash_join` no longer keeps the driving scan serial) |

Code mutants of r2 (instrumented build of b965baeaee, `evidence/tla-instrumentation-r2.diff`):

| Code mutant | Run | Result |
|---|---|---|
| `no-final-reset` (both resets skipped) | probe `evidence/p3.sql` on a CS server | first execution `rows: 4`; the next execution of the same plan with no outer row (`o.k <= 0`) prints `rows: 4` and `RUNTIME FILTER (keys: 4 ...)` (head: `rows: 0`, no filter line); after deleting one `i27205` row per k2 it prints `rows: 4` where the serial run prints `rows: 3` (head: 3). Model mutants `no-final-reset`, `no-reset-leader`, `no-reset-clone` violate `TraceThisExec`; the trace of this mutant is accepted with `Mutant = "no-final-reset"` and refused by the head model |
| `merge-scan-only` (r1 head merge) | `just ctp sql _13_issues/_26_2h`, `PR=9157`: `sql-20261214T032806Z-1638248` | 265/266: `cbrd_28837` NOK, 9 differing lines = the 6 `RUNTIME FILTER` lines and Case 5's `method: hybrid` + spill line that TC #4977 0180977fb0 added; `mutant-merge-scan-only` violates `TraceShowsBuild` |
| none | same, `sql-20261214T031852Z-1458049` | 266/266 OK |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-parallel-joined` | a parallel run with a build joined without error |
| `witness-error-joined` | a parallel run joined after a worker's error |
| `witness-rebuild-own` | a worker about to rebuild over its own previous row's state (the clear in `hjoin_build_start`) |
| `witness-second-shown` | the second execution of the cached plan joined in parallel and shows a build |
| `PxDptrHashJoinTrace.witness-trace-ok` | `traces/ok2.log`: 2 workers, two executions of one cached plan (`o.k <= 60`, 4 and 56 rows per worker), `WMerge cp=1` then `cp=0` per execution, `WRetire hz=1`, `LClear hz=1`, 374 events |
| `PxDptrHashJoinTrace.witness-trace-errprobe` | `traces/errprobe.log`: division by zero in the dptr select list at row 3, 16 events |
| `PxDptrHashJoinTrace.witness-trace-errbuild` | `traces/errbuild.log`: division by zero in the build key at row 3: `WBuildErr bs=0`, 13 events after the fold |
| `PxDptrHashJoinTrace.witness-trace-mut-nfr` | `traces/mut-nfr.log`: the same two executions on the code mutant `no-final-reset`: `WRetire hz=0`, `LClear hz=0`, second execution `cp=0` on both workers; accepted by the model with `Mutant = "no-final-reset"` |
| `PxDptrHashJoinTrace.reject-mut-nfr-on-head` | `mut-nfr` against the head model: refused at the first `LClear hz=0` (depth 308) |
| `PxDptrHashJoinTrace.reject-attach-before-build` | `ok2` with w1's first `WBuild` and `WAttach` payloads swapped between their `seq` slots: refused (depth 6) |
| `PxDptrHashJoinTrace.reject-retire-before-merge` | `ok2` with the first `WRetire` payload moved before the first `WMerge`: refused (depth 306) |

## Dead expressions (pass cfg)

| Line | Why never evaluated |
|---|---|
| PxDptrHashJoin.tla:136 | `LJoin`'s `leader-clears` branch: `mutant-leader-clears` only |
| PxDptrHashJoin.tla:137 | same branch |
| PxDptrHashJoin.tla:146 | `LNext` without the leader's reset: `mutant-no-reset-leader` and `mutant-no-final-reset` only (the head resets in `qexec_clear_xasl`) |
| PxDptrHashJoin.tla:174 | `leaked' = TRUE` of `mutant-no-clear-start` only (the head clears in `hjoin_build_start`) |
| PxDptrHashJoin.tla:237 | `WMerge` without the hash stats: `mutant-merge-scan-only` (r1 head) only |
| PxDptrHashJoin.tla:239 | `WMerge` comparing build and probe apart: `mutant-split-pair` only |
| PxDptrHashJoin.tla:240 | same branch |
| PxDptrHashJoin.tla:252 | `WRetire` without the clear: `mutant-no-clear-finalize` and `mutant-leader-clears` only |
| PxDptrHashJoin.tla:259 | `WRetire` without the clone's stats reset: `mutant-no-reset-clone` and `mutant-no-final-reset` only |
| PxDptrHashJoin.tla:127 PxDptrHashJoin.tla:129 PxDptrHashJoin.tla:130 | `LSerial`: dead only in `scale-3-workers-2exec` (plain shape only, always eligible); fires in the main cfg and `scale-3-workers` |
| PxDptrHashJoin.tla:144 PxDptrHashJoin.tla:147 PxDptrHashJoin.tla:148 PxDptrHashJoin.tla:149 PxDptrHashJoin.tla:150 PxDptrHashJoin.tla:151 | `LNext`: dead only in `scale-3-workers` (NE = 1); fires in the main cfg and `scale-3-workers-2exec` |
| PxDptrHashJoin.tla:188 PxDptrHashJoin.tla:189 PxDptrHashJoin.tla:190 PxDptrHashJoin.tla:192 PxDptrHashJoin.tla:193 PxDptrHashJoin.tla:194 | `WBuildErr`: dead only in `scale-3-workers-2exec` (Faults = FALSE); fires in the main cfg and `scale-3-workers` |
| PxDptrHashJoin.tla:209 PxDptrHashJoin.tla:210 PxDptrHashJoin.tla:216 PxDptrHashJoin.tla:217 PxDptrHashJoin.tla:218 | `WScanErr`, `WProbeErr`: dead only in `scale-3-workers-2exec` (Faults = FALSE); fire in the main cfg and `scale-3-workers` |

## Counterexamples

| cfg | Classification |
|---|---|
| r1 `PxDptrHashJoin` violated `TraceShowsBuild` (run `dptr-hashjoin-20261211-160607-1258590`) | Hole H1 of r1 (worker hash stats not merged), runtime reproduced on e32df65203, fixed by 44f8dc851c: the r2 head passes `TraceShowsBuild`; `mutant-merge-scan-only` keeps the r1 merge |
| Apalache CTI 1, 2 of r1 | IndInv too weak then (`SerialCnt`, `HstBuilt`); r2 replaced `HstBuilt` by `StatZero` .. `MergedShown`, and the r2 Apalache check passed on its first run |
| r2 reject cfgs first accepted the real run (483313 states) | model input error: the corrupted logs moved lines without new `seq` and `trace2tla` sorted them back (cubrid-tla P85); rebuilt by swapping payloads, refused |

## Bounds and limits

- TLC: 2 workers, 3 clones, 3 rows, 2 executions, 5 shapes, faults on; scale 3 workers, 4 clones, 3 rows, 1 execution, faults on; scale-2exec 3 workers, 4 clones, 3 rows, 2 executions, plain shape, faults off; liveness 2 workers, 2 clones, 2 rows, 2 executions.
- Apalache inductive check: role sets, NR = 3 and NE = 2 fixed (`Rows = 1..NR` is a function domain, P59).
- The checker is a decision table over five shape classes, not a model of `process_xasl_node_recursive`'s walk.
- The stats comparison is folded into a build magnitude then a probe magnitude in {1, 2}; the real order (build rows, rtf keys, probe rows, spilled rows, rtf applied, rtf off) is a refinement of it. An execution with no outer row is not modeled; a worker that takes no row is, and the runtime probe covers the empty execution.
- Not modeled: the trace merge of other subquery stats, a second statement taking a pooled clone (C3/C7 state the pool's content instead).

## Trace validation

- Build: scratch worktree `~/dev/cubrid-worktree/pr9157-tla` at b965baeaee + `evidence/tla-instrumentation-r2.diff` (r1 events plus r2 fields and code mutants), optdebug install `~/optdebug/CUBRID-pr9157-tla`.
- Events (`CUBRID_TLA_TRACE=<file>`, `seq` from one atomic under one mutex): r1's `WStart`, `WBuild`, `WAttach`, `WRelease`, `WBuildErr`, `WProbeErr`, `WRetire`; `WMerge cp=` (a thread-local flag `xasl_merge_hash_join_stats` sets when it copies, read after `merge_xasl_tree`); `WRetire hz=` and `LClear hz=` (`tla_hj_stats_zero` over the clone's or the leader's tree after `qexec_clear_xasl`: every HASHBUILD `build_rows == 0`, `rtf_keys == -1`, every probe `probe_rows == 0`); `LClear` after `qexec_execute_query`'s final clear, logged only for a tree holding a hash join.
- `traces/convert.py` names threads and clones by first appearance (`p=leader` kept) and folds the dptr's `WProbeErr` that follows its own HASHBUILD's `WBuildErr`.
- Hidden steps: `LDecide`, `LJoin`, `WTake`, `WProbe`, `WScanErr`.
- Runs on a CS optdebug server (port 1713, `test_mode=yes`), `parallel(2)`: `ok2` and `mut-nfr` run `o.k <= 60` twice without `recompile` (NE = 3: two executions and the start of a third); the error runs use r1's `o.k <= 6` queries (NE = 1, the error path logs no `LClear`).

## Result

- 2026-12-14 (r2, head b965baeaee), `tools/tla/tla-check .claude/review/PR-9157/tla/dptr-hashjoin`: **`RESULT: OK`**, 30 PASS, 0 failed, run dir `.git_ignored_dir/scratch/tla/dptr-hashjoin-20261214-135435-2424046`.
- Pass cfgs: main `PxDptrHashJoin` 407719/163148 states, depth 38; `scale-3-workers` 59273426/16905553, depth 30, 1906 s; `scale-3-workers-2exec` 12938835/3952204, depth 60, 308 s; `liveness-finishes` 49362/23454, depth 33.
- Mutants: 14 of 14 violated as expected (`base`, `dup-take`, `leader-clears`, `merge-scan-only`, `no-clear-finalize-join`, `no-clear-finalize-pool`, `no-clear-start`, `no-during`, `no-final-reset`, `no-own-hj`, `no-probe-key`, `no-reset-clone`, `no-reset-leader`, `split-pair`); witnesses 4 of 4 reached.
- Apalache `apalache-indinv` pass (IndInv inductive, NR = 3, NE = 2); TLAPS: 요청 없음.
- Trace build: b965baeaee + `evidence/tla-instrumentation-r2.diff` (TLATRACE + `CUBRID_TLA_MUTANT`), optdebug `~/optdebug/CUBRID-pr9157-tla`; 4 runs accepted (ok 374 events, errprobe, errbuild, code mutant `no-final-reset` by the model mutant), 3 corrupted runs refused (attach-before-build depth 6, retire-before-merge depth 306, `no-final-reset` trace on the head model depth 308).
- The first r2 whole-directory run (`dptr-hashjoin-20261214-123648-1724306`) ended `RESULT: FAILED (2)` with no violation: the two scale cfgs leave actions unfired by their constants (NE = 1; plain shape, no faults); they now carry `uncovered-ok` lines and their dead lines are explained above.
- sha256 20689d31c5ddd5b0842a492331c809394002f3b507e39cd185c218556e166505  PxDptrHashJoin.tla
- sha256 76e1070cb7ec311f9e1a0c5c6c6de2b1ca244e427d31cb6f6c5f2fc037c50ea3  PxDptrHashJoinTrace.tla
- sha256 3e8cf191eb7166bb5ffeea5c1e34900b3827304066c74e72d3ac173e005e6611  PxDptrHashJoinTraceData.tla
- r1 (2026-12-11, head e32df65203): `RESULT: OK` at `dptr-hashjoin-20261211-161400-1317462` with C4 narrowed out (P41); hole H1 runtime reproduced, fixed by 44f8dc851c.
