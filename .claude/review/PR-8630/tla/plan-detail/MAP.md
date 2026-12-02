# PlanDetail — PR 8630 (CBRD-28184), head 36546d0562

Code: PR head `36546d05622aa19dd5af4066ffec0d59af787620` (merge-base develop `de4bb116e5`),
`src/query/parallel/px_scan/px_scan_trace_handler.cpp` (`trace_handler::add_expr_compile_dump`,
`accumulative_trace_storage::add`), `src/query/parallel/px_scan/px_scan_task.cpp` (the worker inherits
`trace_plan_detail`), `src/query/parallel/px_task_manager.hpp` (the pool thread sets and clears it),
`src/query/query_executor.c` (`qexec_set_xasl_trace_to_session`), `src/session/session.c`
(`session_set_trace_plan_detail`, `session_get_trace_stats`), `src/query/query_dump.c`
(`qdump_print_plan_detail_text` reads the storage, `qdump_print_access_spec_stats_text` frees it). The text-shape
changes (the reason strings, `qdump_print_expr_batch_text`, the JSON keys, `groupby_hash_merge_skip`) are output
formatting with no shared state: checked by the TC answers, not modeled.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | The plan section reads the workers' listing before the statistics free its storage | safety | PR Implementation (`qexec_set_xasl_trace_to_session`), code comment |
| C2 | When a worker took a page, the kept listing is a paged worker's | safety | PR Remarks (self-review: a worker without pages took the plan block), `add_expr_compile_dump` comment |
| C3 | After a traced statement the session's block is that statement's (NULL included) | safety | PR Implementation, `qexec_set_xasl_trace_to_session` comment |
| C4 | A statement without ;plan detail gets no worker listing (a pool thread keeps no flag) | safety | PR Implementation (`px_task_manager.hpp`) |

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `FlagOf` | `px_scan_task.cpp`: `thread_ref.trace_plan_detail = m_parent_thread_p->trace_plan_detail`; `px_task_manager.hpp` sets it with `on_trace` and clears it when the task ends | task start |
| `WorkerEnd` | `trace_handler::add_expr_compile_dump`: no flag -> return; under `m_stats_mutex`, keep when `m_expr_compile_dump.empty () \|\| (!m_expr_compile_dump_paged && paged)`. The first locked check (`!empty && (paged_kept \|\| !paged)` -> return) is an early exit whose condition implies the second refuses too (a kept paged listing stays): one step at the second lock | the decision under one mutex hold |
| `PlanSection` | `qexec_set_xasl_trace_to_session`: `qdump_print_plan_detail_text` (reads `trace_storage->get_expr_compile_dump`) when `trace_plan_detail`, then `session_set_trace_plan_detail (thread_p, plan_detail)` (NULL included) | leader, after the workers joined |
| `Stats` | `qdump_print_stats_text`/`json` -> `qdump_print_access_spec_stats_text` destroys and frees `trace_storage` | leader |
| `NextStmt` | the session's next request | |

## Fault model

| Fault | Modeled as |
|---|---|
| memstream open failure | `plan_detail` stays NULL, the session gets NULL: the block is absent, not stale (not modeled) |
| session state missing | `session_set_trace_plan_detail` frees the block and fails: not modeled |
| interrupt / error of the statement | no trace written (`qexec_set_xasl_trace_to_session` not reached): the previous block stays with the previous statistics, as develop's `trace_stats` |
| concurrent workers | `WorkerEnd` in any order, any worker paged or not |
| lock, latch, crash, DML, vacuum, HA | not applicable: trace text only |

## Properties

`NoUseAfterFree` (C1), `PagedListing` (C2), `SessionFresh` (C3), `NoFlagLeak` (C4), `IndInv`.

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-merge-base` | merge-base `de4bb116e5`: the first worker to end keeps the slot | `PagedListing` | C2 |
| `mutant-stats-first` | the statistics (which free the storage) before the plan section | `NoUseAfterFree` | C1 |
| `mutant-keep-session` | the session's block set only when the statement has one | `SessionFresh` | C3 |
| `mutant-flag-kept` | a pool thread keeps `trace_plan_detail` after its task | `NoFlagLeak` | C4 |

## Witnesses

`witness-paged-wins` (a paged worker's listing kept although a worker without pages ended too).

## Dead expressions

`PlanDetail.tla:70` (the `keep-session` mutant's branch).

## Bounds

S = 2 statements, W = 3 workers; scale S = 3, W = 4. Apalache: `CInit` at the main bounds, one step from any IndInv
state.

## Trace validation

Instrumented build: `36546d0562` + `TLATRACE` (scratch worktree `pr8630-tla`, additions only, script
`.git_ignored_dir/scratch/batch1124/tla/instr8630.py`; one logger in `query_executor.c` shared with
`px_scan_trace_handler.cpp`): `Add` in `add_expr_compile_dump` (the flag's early return, the first locked check, the
decision under the second lock), `Plan` and `Stats` in `qexec_set_xasl_trace_to_session`. optdebug, CS server on a
claimed port (1707, released), 300,000-row table, `parallelism=24`.

| cfg | Run | Result |
|---|---|---|
| `witness-trace-stmts` | `;plan detail` + `PARALLEL(4)`, then `;plan simple` (workers flag 0, no block), `;plan detail` again, then a serial GROUP BY: 20 events | accepted |
| `witness-trace-wide` | `PARALLEL(16)` three times: workers without pages end first and keep the slot, a paged worker takes it over (`paged=1 kept=1`): 54 events | accepted |
| `reject-stats-before-plan` | the statistics before the plan section | refused |
| `reject-paged-not-kept` | the paged worker's take-over logged as not kept | refused |
| `reject-flag-mixed` | a worker of the `;plan simple` statement logged with the flag | refused |

## Counterexamples

None on the head.

## Findings

None.

## Result

- 2026-11-24, `tools/tla/tla-check .claude/review/PR-8630/tla/plan-detail` -> `RESULT: OK` (13 cfgs: main, scale, 4
  mutants rejected, 1 witness, 2 trace runs accepted, 3 corrupted runs refused, Apalache IndInv). Run dir
  `.git_ignored_dir/scratch/tla/plan-detail-20261124-141203-1822929`.
- spec sha256: `PlanDetail.tla` 5afe1ca03af924f2; `PlanDetailTrace.tla` c3e595b2e4f1aa0e; `PlanDetailTraceData.tla` 3a408103a650edcd.
- Engine: `36546d0562` + TLATRACE, optdebug, CS server (port 1707, released). TLAPS 요청 없음.
