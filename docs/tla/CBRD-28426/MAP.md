# PrecompListShare — a parallel scan worker reads the leader's list of an uncorrelated table subquery

CBRD-28426 regression reported 2026-12-02 (sohee jung): with the merge of PR #8782 (develop `2c48c513d8`),
`SELECT SUM(CASE WHEN c IN (SELECT c FROM tb WHERE c < '3') THEN 1 ELSE 0 END) FROM tb` gives 0 on a parallel heap
scan (`gather: buildvalue`); 138000 in SA. Engine code read at `8d9dd2cc1e` (the PR head, same tree as the merge).

trace-exempt: design spec verified before its implementation; the implementation (engine 9adb922d8c) is tied to it by the runtime smoke and TC cbrd_28426 Case 16, not by trace validation (open item); the code variant ("owner_regu") is the engine at 2c48c513d8, its defect confirmed at runtime by the reporter and on develop 8146b890a1

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | Every consumer (regu variable) of an uncorrelated table subquery that a parallel scan worker evaluates reads the list the leader ran for this execution: the statement gives the serial answer. | equivalence | CBRD-28426 body, 2번 "병렬 스캔에서는 리더 스레드가 한 번 실행하고 워커는 그 결과를 읽기만 합니다"; comment 2026-12-02 (SA gives 138000) |
| C2 | The subquery runs once per execution, on the leader; a worker never runs it. | safety (work not redone, cubrid-tla P83: ghost `runs`, `worker_ran`) | CBRD-28426 body 2번 "워커는 ... 부질의를 다시 실행하지 않고"; GLOSSARY "부질의 실행 횟수", "부질의 미리 실행"; `px_scan_task.cpp:155` comment (a worker's scan keeps its page on that ground) |
| C3 | No worker destroys the leader's list. | safety | `px_scan_task.cpp:146` comment "the worker only reads the leader's list" |
| C4 | A clone goes back to the XASL clone pool as it came: every srlist names the clone's own list object, which holds the clone's own list, the subquery's status initial. | safety | `px_scan_task.cpp:684` comment "back to the clone's own list before the clone is cleared and retired to the pool, where a leader may pick it up"; cubrid-tla P70 |

## Refinement map (model -> code)

| Model | Code | One step because |
|---|---|---|
| `LPre` | `query_executor.c:qexec_execute_mainblock_internal` -> `qexec_precompute_subquery` (`EXECUTE_REGU_VARIABLE_XASL` on `precomp_owner_regu`), then `px_scan_pre_execution_info.cpp:capture_precomp_vals` (`m_precomp_lists`) | the leader alone, before any worker starts |
| `WAcquire` | `px_scan_task.cpp:task::clone_xasl` -> `xcache_find_xasl_id_for_execute` | under `m_px_lock_mutex` |
| `WInject` | `px_scan_task.cpp:task::initialize`, the aptr loop (`find_precomp_list`, `clone_subq->status = XASL_SUCCESS`) | the worker's own clone; the leader's list is only read |
| `WInitErr` | `task::execute`: `initialize ()` returns an error, `finalize ()` runs (`px_scan_task.cpp:61-67`) | |
| `WEval` | `query_evaluator.c:eval_pred` (et_alsm arm, `EXECUTE_REGU_VARIABLE_XASL`, `srlist_id->list_id->tuple_cnt`), `eval_some_list_eval` | reads only the worker's clone and the closed leader list (`s_id.is_read_only`) |
| `WEvalDone` | the worker's scan ends | |
| `Restore`, `WFinalize` | `px_scan_task.cpp:task::finalize`, the loop at `:684-696` | the worker's own clone |
| `WClear` | `qexec_clear_xasl` -> `qexec_clear_xasl_head` (`query_executor.c:1825-1829`: `qfile_close_list`, `qfile_destroy_list` of `xasl->list_id`; status reset `:1846-1861`) | the worker's own clone |
| `WRestoreLate` | none: mutant `restore_after_clear` only | |
| `WRetire` | `xcache_retire_clone` | under `m_px_lock_mutex` |
| `LClear` | the leader clears its block after every worker joined | |
| `LNext` | the next execution of the same cached plan | |
| `Consumers`, `Srl` | `xasl_generation.c:pt_make_regu_subquery` builds one regu and one srlist per call (`:10066-10075`); `pt_to_regu_variable_list` copies the regu by value into the list (`:13640`), so copies share the srlist; `pt_to_aggregate_node` compiles the argument twice (`:4742`, `:4745`), two srlists; `precomp_owner_regu` is the last regu built (`:10082`); `aggregate_list->operands = regu_constant_list` (`:4980`), the first, which the buildvalue worker evaluates (`px_scan_result_handler.cpp:2198`) | compile time |
| `content`, `saved` | the clone's `QFILE_LIST_ID` the subquery writes (`xasl->list_id`), the one every srlist of the clone names after unpack (`stream_to_xasl.c:stx_restore_list_id` shares it by offset) | |
| `ptr` | `srlist_id->list_id` of each srlist | |

Compile-side evidence (2026-12-02, optdebug `fdc9af9`, SA, gdb at `xasl_generation.c:10076`): the query compiles one subquery XASL (`0x555556d3bf00`) into two regus (`0x555556d63740` from `pt_to_aggregate_node:4742`, `0x555556d63c78` from `:4745`). Scripts: `.git_ignored_dir/scratch/cbrd28426-casein/`.

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `TypeOK` | invariant | variable types | — |
| `SameAnswer` | invariant | no `wrong_read`, no `read_freed` | C1 |
| `RunsOnce` | invariant | no `worker_ran`, `runs <= 1` | C2 |
| `LeaderListKept` | invariant | no `leader_freed` | C3 |
| `CleanPool` | invariant | no `dirty_pool`; every pooled clone is `Pristine` | C4 |
| `IndInv` | inductive invariant (`TypeOK`, `HoldOK`, `LeaderOK`, `PhaseOK` and the four above), option `list_object`; Apalache cfgs `apalache-indinv` (every conjunct but `PhaseOK`) and `apalache-phase-0..7` (`PhaseOK`, one part per transition index mod 8 of the 19 transitions, cubrid-tla P63; `--no-deadlock`, P89) | implies C1..C4 | C1..C4 |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| error return | `WInitErr`: `initialize ()` fails before it gives the result; `finalize ()` runs. An error inside the scan goes to `finalize ()` the same way as its end (`WEvalDone`) |
| interrupt / query cancel | same path as an error: `finalize ()` |
| lock timeout, deadlock victim | not applicable: no lock in the mapped code |
| conditional latch failure | not applicable: the leader's list is a temp file read with `is_read_only` |
| OOM | the `initialize ()` error |
| crash / `kill -9` | not applicable: temp files only; the clone pool is in memory |
| spurious wakeup | not applicable: no condition wait in the mapped code (the worker join is `LClear`'s guard) |
| concurrent DML | not applicable: the subquery's result is fixed once the leader ran it (READ COMMITTED statement snapshot) |
| vacuum, checkpoint, page flush | not applicable: temp list pages |
| HA log apply | not applicable |
| nested statement (SP SQL) | not applicable: a block with one is not a parallel scan for this subquery (`px_scan_checker.cpp`) |
| clone reuse | two executions (`MaxExec = 2`) over one pool of `NC = NW + 1` clones |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-code-owner-regu` | the engine at `2c48c513d8`: only the owner's srlist names the leader's list | `SameAnswer` violated (5 steps): the worker evaluates consumer 1, whose srlist names the clone's list object, empty and marked executed | C1 |
| `mutant-worker-rerun` | the clone's subquery is not marked executed | `RunsOnce` violated | C2 |
| `mutant-no-restore` | `list_object` without the restore | `LeaderListKept` violated: the clear destroys the leader's list | C3 |
| `mutant-no-restore-pool` | `shared_srlist` without the restore | `CleanPool` violated: the clone retires naming the leader's list | C4 |
| `mutant-restore-after-clear` | `list_object`, restore after the clear | `LeaderListKept` violated | C3 |
| `mutant-restore-unsaved` | `list_object`, `finalize ()` puts back a content `initialize ()` never saved (the `init_err` path) | `CleanPool` violated | C4 |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-all-executed` | both executions end |
| `witness-init-err-done` | a worker whose `initialize ()` failed retired its clone |

## Dead expressions

Mutant-only branches, the option a cfg does not take, and ghosts that flag a violation:

- `PrecompListShare.tla:108`, `PrecompListShare.tla:109`: the `list_object` arm of `WInject`, dead in `opt-shared-srlist`.
- `PrecompListShare.tla:110`, `PrecompListShare.tla:111`: the `owner_regu` / `shared_srlist` arm of `WInject`, dead under `list_object`.
- `PrecompListShare.tla:132`, `PrecompListShare.tla:133`, `PrecompListShare.tla:134`: a worker runs the subquery; only `mutant-worker-rerun` (a violation ghost).
- `PrecompListShare.tla:149`, `PrecompListShare.tla:152`, `PrecompListShare.tla:153`, `PrecompListShare.tla:154`, `PrecompListShare.tla:155`: `Restore`'s arms as called from `WRestoreLate` (mutant `restore_after_clear` only), and the arm of the option the cfg does not take.
- `PrecompListShare.tla:160`: the no-restore arm of `WFinalize`, mutants only.
- `PrecompListShare.tla:169`: the clear destroys the leader's list, a violation ghost (mutants only).
- `PrecompListShare.tla:178`, `PrecompListShare.tla:179`: `WRestoreLate`, mutant only.

## Bounds

`NW = 2` workers, `NC = 3` clones, `NR = 2` consumers, `MaxExec = 2`; scale `NW = 3`, `NC = 4`, `NR = 3`,
`MaxExec = 3`. Apalache: IndInv inductive for `NW = 2`, `NC = 3`, `NR = 2`, every `MaxExec`, with and without the
fault.

## Options (decided: "list_object", round 1 Q1)

| Option | C1 | C2 | C3 | C4 | cfg |
|---|---|---|---|---|---|
| `owner_regu` (the code) | violated | holds | holds | holds | `mutant-code-owner-regu` |
| `list_object` | holds | holds | holds (needs the restore before the clear) | holds (restore only what was saved) | `PrecompListShare.cfg`, `scale-3`, `apalache-indinv` |
| `shared_srlist` | holds | holds | holds | holds (needs the restore) | `opt-shared-srlist` |

## Settled decisions

| Round | Decision |
|---|---|
| 1, Q1 | A worker gives the leader's result to the clone's list object, the one every srlist of the subquery names (`list_object`), not to one regu: every consumer, however compiled, reads it, as every consumer of a scalar subquery reads its one `single_tuple` slot. Server side only (`px_scan_task.cpp`). Consequences fixed by the mutants, not asked: the clone's own content is saved in `initialize ()` and put back in `finalize ()` before `qexec_clear_xasl ()` (`mutant-no-restore`, `mutant-restore-after-clear`), and only when it was saved (`mutant-restore-unsaved`). |
| 1, Q2 | C1..C4 are the claims (user, 2026-12-02: "전부 추천대로"). |
| 1, Q3 | The fix is a follow-up PR under CBRD-28426, on the latest develop, with its TC. |

## Result

- 2026-12-02, `tools/tla/tla-check docs/tla/CBRD-28426/`: `RESULT: OK`, 20 cfgs, run dir `.git_ignored_dir/scratch/tla/CBRD-28426-20261202-161939-633198`.
- TLC: `PrecompListShare` 4219/1876 states depth 32; `scale-3` 1290220/320868 depth 66; `opt-shared-srlist` 4219/1876; 7 mutants violated as expected (`mutant-code-owner-regu`: `SameAnswer` at depth 6); 2 witnesses reached.
- Apalache: `apalache-indinv` 213 s; `apalache-phase-0..7` 274..622 s; IndInv inductive for `NW = 2`, `NC = 3`, `NR = 2`, every `MaxExec`, with and without `init_err`.
- TLAPS 요청 없음.
- spec sha256:
  - `4d2f2631318a8c499c53fae7422000099c21a94b28420fdfe6742765084d7b09  PrecompListShare.tla`
  - `948e5d465beafc33c2822b3d7554458778e5182ee4acb808a41ea8b68b798b76  PrecompListShareInd.tla`
- Engine: the fix is `9adb922d8c` on branch `CBRD-28426-precomp-list` (develop `8146b890a1`); trace-exempt (above). Runtime evidence of the claims: the smoke in `.git_ignored_dir/scratch/cbrd28426-pl/` (develop 0/920 → fix 920/920 on 12 comparisons, also under `MALLOC_CHECK_=3` with `use_system_malloc=yes`) and TC `cbrd_28426` Case 16.

