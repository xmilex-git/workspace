# ExecLifetime — the parallel subquery executors of a cached plan go at the end of every statement

CBRD-28247 (Correct Error, reopened 2026-12-10 after QA comment 4780944; first fix CUBRID/cubrid#8556 `46957b87d`).
Code read on develop `dd84074ab8` (engine worktree `~/dev/cubrid-worktree/cbrd-28247`, branch `cbrd-28247-r2`).

A derived table that holds a WITH clause runs as a job of the parallel subquery executor. At the job's end
`qexec_clear_xasl_for_parallel_aptr ()` resets the CTE's body block to XASL_INITIALIZED and deletes no executor; the
statement-end `qexec_clear_xasl ()` reaches a CTE part only when it is not XASL_INITIALIZED, so the body block's
child executor stays on the cached plan after its root is deleted, and the next execution of the plan uses it
(release: server down; optdebug: a hang or the `push_task` assert). Runtime evidence: an instrumented optdebug of
`dd84074ab8` (`~/optdebug/CUBRID-cbrd-28247-probe`, libcubrid sha256 `fc47973168db…e32e682`) logged at the start of
the second execution of QA's statement one executor left, on XASL id 5 (the CTE body), and nothing in the first.

## Claim and sources

| # | Kind | Claim | Source |
|---|---|---|---|
| C1 | safety | No executor is used or deleted while it is deleted, while a worker uses it, or after its root is gone | the user's decision A (2026-12-10, round 1 Q2): "워커가 쓰는 동안 지워지지 않음"; GLOSSARY 자식 실행기 |
| C2 | safety | No executor is deleted twice | decision A (round 1 Q2): "두 번 지우지 않음" |
| C3 | safety | An execution of a cached plan never finds an executor of an earlier execution on a block | decision A (round 1 Q2): "다음 실행이 옛 실행기를 보지 않음"; CBRD-28247 body h2. 원인 |
| C4 | safety | When a statement ends, whatever route its clear took through the blocks, no block holds an executor and no executor is allocated | decision A: "정리 경로가 어디로 돌든 실행기는 문장 끝에 반드시 사라진다"; GLOSSARY 실행기 수명 |

## Decisions

| # | Decision | Status | Evidence |
|---|---|---|---|
| D0 | Reopen CBRD-28247 and fix it there with another PR; no new issue | settled 2026-12-10 (the user, through the orchestrator) | JIRA Resolved → Handover → Analysis |
| D1 | Decision A: the root owns its child executors' lifetime; option B (only filling the CTE_PROC branch of `qexec_clear_xasl ()`) is not done | settled 2026-12-10 (the user) | `mutant-b`: B holds C1–C3 on today's routes (`b-today` pass) and violates C4 once a route skips a block |
| D2 | A_top: the top block's statement-end `qexec_clear_xasl ()` (`query_executor.c:28111` error end, `28139` normal end) first deletes the root (its destructor stops the workers and waits for them), then deletes every executor left in the tree and NULLs each block's `px_executor`, then walks the tree as before | settled 2026-12-10 (round 1 Q1) | main and scale pass; `mutant-a-root` (the root's own clear deletes its children) violates C4 when the root lands below T and that block's clear is skipped; `mutant-sweep-early` (children before the root's stop and wait) violates C1; `mutant-no-null` violates C2 |
| D3 | C1–C4 are the spec; TLAPS 요청 없음; no unit or path tests; trace validation after the implementation: an instrumented build records QA's statement run twice (a normal end and an error end), the trace spec accepts it and refuses a run with an event removed; runtime smoke of QA's statement on release and optdebug (3 runs or more each), the memory check, and QA's form added to the `cbrd_28247` CTP testcase (`cubrid-tc-author`) | settled 2026-12-10 (round 1 Q3) | — |

## Refinement map (model → code at dd84074ab8)

| Model | Code | One step because |
|---|---|---|
| `rootAt` | `px_query_executor.cpp:390–428 make_parallel_query_executor_recursively` `executor_iter`: pre-order (`xasl_iteration.hpp:147 iterate_xasl_tree`), the first block with two or more job-eligible subqueries gets the root, later ones a child (`new query_executor (executor_p)`) | fixed by the plan's shape |
| `px` | `XASL_NODE::px_executor` (`xasl.h:1523`); NULL at unpack (`stream_to_xasl.c:293`, `2980`) | written by the leader only (Build, FreeRoot, Sweep, Visit); workers read it inside a job, which ends before the root's destructor returns (`px_worker_manager.cpp wait_workers` acquire of `m_active_tasks`) |
| `Build` | `query_executor.c:26677–26722` (only when the top block's `px_executor` is NULL, `26679`) → `make_parallel_query_executor_recursively` (a block whose `px_executor` is not NULL keeps it, `px_query_executor.cpp:393`) | the leader, before any job is queued |
| `RunEnd` | the root's `run_jobs ()` (`query_executor.c:26901–26915`, `px_query_executor.cpp:157–340`): returns when every job ended | leader-only step after the jobs' ends |
| `ErrEnd` | an error in the block (`GOTO_EXIT_ON_ERROR`) while jobs are queued or running → `qexec_execute_query` error end `query_executor.c:28111` | one transition into the end clear; jobs keep running until Stop |
| `EndTop` | `qexec_clear_xasl ()` of the top block from `query_executor.c:28111`/`28139`; `skip` is any route below T (decision A's "어디로 돌든"); today's gate is the CTE branch (`query_executor.c:3178–3200`) | leader-only |
| `Stop` | `~query_executor ()` root branch (`px_query_executor.cpp:87–100`): interrupt, `m_wake_event_p->stop_workers ()`; queued jobs never start | one store of the stop flag under the wake event |
| `FreeRoot` | `release_workers ()` → `wait_workers ()` (spin until `m_active_tasks` is 0), then the root's queue, wake event, interrupt and flags are deleted, `query_executor.c:2833–2837` NULLs the field | the wait is the guard (`\A w : wpc[w] = "idle"`); the frees are leader-only after it |
| `Sweep` | the design (D2): in `qexec_clear_xasl ()` of the top block after the root's deletion, every block's `px_executor` in the tree is deleted and NULLed (a child's destructor frees only its own job count and statistics: `px_query_job.hpp:99 ~join_context` default, `:130 ~trace_context`) | leader-only; no worker runs after FreeRoot |
| `Visit(n)` | `qexec_clear_xasl ()` recursion: `aptr_list` without a status check (`query_executor.c:2866–2870`), CTE parts only when not XASL_INITIALIZED (`3178–3200`); `2833–2837` deletes the block's executor | leader-only, one block at a time |
| `ZStart`, `YStart` | a worker's task pops a job (`px_query_task.cpp` task loop) → `execute_job_internal` → `qexec_execute_mainblock` of the job's block; it uses the queue's executor and the block's own executor (`add_job`, `run_jobs`) | the use of an executor's shared objects is one step per job phase; the model checks the executor and its root are allocated at the use |
| `ZCte` | inside the job: `qexec_execute_ctes_first ()` (`query_executor.c:26252–26266`) → `qexec_execute_mainblock` of P → P's executor `add_job`/`run_jobs` (`26842–26903`) | as above |
| `ZEnd`, `YEnd` | `execute_job_internal` end: `qexec_clear_xasl_for_parallel_aptr ()` (`px_query_task.cpp:~222`) → CTE branch `query_executor.c:3793–3830` resets P; status XASL_INITIALIZED (`3950–3960`); no `px_executor` is deleted in `3374–3863` | the worker's last step of the job; `sub_running_jobs` after it |
| `Done` | the clone goes back to the XASL cache and is handed to the next execution (`xasl_cache.c`) | between statements |

## Properties

| Property | Claim | Kind |
|---|---|---|
| `NoUseAfterFree` (ghost `uaf`, set in `Use` and `DelGhosts`) | C1 | invariant |
| `NoDoubleDelete` (ghost `dbl`) | C2 | invariant |
| `NoOldExecutor` (ghost `sawOld`, set in `Build`) | C3 | invariant |
| `NoneLeftAtEnd` | C4 | invariant |
| `IndInv` | C1–C4 and well-formedness | invariant; inductive by Apalache (`ExecLifetimeInd.apalache-indinv`) |

## Fault model and environment assumptions

| Fault | Modeled | Where / why not |
|---|---|---|
| error return | yes: `ErrEnd` (`MaxFaults` 1; scale 2) | any error of the block after the jobs were queued; the end clear runs with jobs queued or running |
| interrupt / query cancel | yes, as `ErrEnd` | an interrupt ends `run_jobs ()` with ER_INTERRUPTED and takes the same end clear (`query_executor.c:28111`) |
| lock timeout, deadlock victim | not applicable | no lock is taken in the executors' creation or deletion |
| conditional latch failure | not applicable | no page latch in this protocol |
| OOM | not applicable | `new query_executor` has no failure path the change touches; the design deletes only what exists |
| crash / `kill -9` | not applicable | executors are memory of one server process; a crash takes them all |
| spurious wakeup | not applicable | `wait_workers ()` spins on `m_active_tasks`; the job waits of `run_jobs ()` are abstracted to `RunEnd`'s guard |
| concurrent DML, vacuum, checkpoint, HA apply | not applicable | the claims read no data page or version |
| nested statement (SP SQL) | not applicable | a subquery that calls an SP runs inline (`XASL_NO_PARALLEL_SUBQUERY`) and gets no job |
| late executor (WHERE scalar subquery after the root's `run_jobs ()`) | not modeled as its own action | it runs on the leader before the end clear and is a child of the root; the sweep deletes it with the others |
| clone decache (`xasl_cache.c:2859`) | not modeled | after the statement; with D2 the tree holds no executor by then |
| two executions of one clone at once | not applicable | the XASL cache hands a clone to one execution at a time |
| any route of the end clear | yes: `AnyRoute` TRUE in the main cfg (decision A's "어디로 돌든") | `b-today`, `a-root-today` run today's routes only |

No liveness claim; no fairness assumed.

## Mutants

| Cfg | Variant / mutant | Expected | Why it must fail |
|---|---|---|---|
| `mutant-cur` | develop (`cur`), today's routes | `NoUseAfterFree` (C1) | the defect: P's executor stays after its root is deleted and the second execution's job uses it |
| `mutant-cur-old` | develop | `NoOldExecutor` (C3) | the second execution starts with P's old executor |
| `mutant-b` | B (CTE branch filled), any route | `NoneLeftAtEnd` (C4) | a skipped block keeps its executor |
| `mutant-a-root` | the root's deletion deletes its children, any route | `NoneLeftAtEnd` (C4) | the root on D and D's clear skipped: root and children stay |
| `mutant-sweep-early` | A_top deleting the children before the root's stop and wait | `NoUseAfterFree` (C1) | after an error end a worker still runs Z with Z's executor |
| `mutant-no-null` | A_top deleting the children without NULLing the fields | `NoDoubleDelete` (C2) | the walk deletes Z's executor again |

## Witnesses

| Cfg | Outcome reached |
|---|---|
| `witness-cte2` | the second execution's job runs the CTE body with an executor |
| `witness-err-running` | a statement ends on an error while a worker runs a job |
| `witness-skip` | a statement ends after a route that skipped a block |

## Comparison cfgs (options not picked, claims' invariants only)

| Cfg | Result | Meaning |
|---|---|---|
| `b-today` | pass | B satisfies C1–C4 on today's routes |
| `a-root-today` | pass | A_root satisfies C1–C4 on today's routes |

## Dead expressions (pass cfgs)

| Cfg | Line | Expression | Why dead |
|---|---|---|---|
| all pass cfgs | `ExecLifetime.tla:186`, `ExecLifetime.tla:187`, `ExecLifetime.tla:188`, `ExecLifetime.tla:189` | `DelGhosts`'s body | an operator with primed variables: TLC counts it at its call sites (`FreeRoot`, `Sweep`, `Visit`), which fire |
| `ExecLifetime`, `scale-3` | `ExecLifetime.tla:199`, `ExecLifetime.tla:200` | `EndTop`'s non-A_top branch | variants `cur`, `B`, `A_root` only (`mutant-*`, `b-today`, `a-root-today`) |
| `ExecLifetime`, `scale-3` | `ExecLifetime.tla:249`, `ExecLifetime.tla:250`, `ExecLifetime.tla:251`, `ExecLifetime.tla:252`, `ExecLifetime.tla:254`, `ExecLifetime.tla:255`, `ExecLifetime.tla:256` | `Visit` finding an executor on a block | under A_top the sweep has NULLed every field before the walk (C4 at `vT`); fired by `mutant-no-null` and the other variants |
| `b-today`, `a-root-today` | `ExecLifetime.tla:196`, `ExecLifetime.tla:197`, `ExecLifetime.tla:198` | `EndTop`'s A_top branch | A_top only |
| `b-today`, `a-root-today` | `ExecLifetime.tla:232`, `ExecLifetime.tla:233`, `ExecLifetime.tla:234`, `ExecLifetime.tla:235`, `ExecLifetime.tla:236` | `Sweep` | A_top only |
| `a-root-today` | `ExecLifetime.tla:254`, `ExecLifetime.tla:255`, `ExecLifetime.tla:256` | `Visit` deleting a child | A_root deletes the children with the root before the walk reaches them |

## Bounds and limits

- Main: `Execs` 2, `NW` 2, `MaxFaults` 1, root on T or D, any route. Scale: `Execs` 3, `NW` 3, `MaxFaults` 2.
- The tree is fixed to T, D, Z (derived table with WITH, a job), P (the CTE body), Y (a sibling job). More CTEs, a
  recursive part (the same gate, `query_executor.c:3201–3220`) or deeper nesting add blocks reached through a gated
  route; `AnyRoute` covers every such route.
- IndInv's inductiveness is checked by Apalache at `Execs` 2, `NW` 2, `MaxFaults` 1 (the role sets fixed).

## Counterexamples and findings

- H1 (`mutant-cur`, depth 16): Build (exec 1) → ZStart → ZCte → ZEnd (P reset) → YStart → YEnd → RunEnd → EndTop →
  Visit T (root stop, wait, free) → Visit D, Z (Z's executor deleted) → Visit P (gated: P is XASL_INITIALIZED) →
  Done → Build (exec 2: P keeps its executor) → ZStart → ZCte uses P's executor whose root is freed. Every step
  maps to code (table above); reproduced on develop `dd84074ab8` (release: server down on the second run;
  optdebug: the second run hangs; instrumented build: one executor left on XASL id 5). Fixed by D2.

## Trace validation

Implementation: engine branch `cbrd-28247-r2` commit `a79ddee9dc` (`delete_parallel_query_executors ()` in
`px_query_executor.cpp`, called from `qexec_clear_xasl ()` of the top-most XASL). Instrumented scratch worktree
`~/dev/cubrid-worktree/cbrd-28247-tla` (detached at `a79ddee9dc`, added lines only: 131 insertions, 0 deletions),
optdebug install `~/optdebug/CUBRID-cbrd-28247-tla` (libcubrid sha256 `81efd764f890…`), engine-default
conf. Events (`TLATRACE`, one file per run, `seq` taken under one mutex with the write):

| Event | Site | Logged values |
|---|---|---|
| `Build` | end of `make_parallel_query_executor_recursively ()` | execution `k`; executor ids on XASL 0, 1, 5 (`x0`, `x1`, `x5`, an id per executor from a global counter); `n`; `stale` = blocks that held an executor before the walk |
| `ZStart`, `YStart` | `execute_job_internal ()` before the job's block runs (XASL 1, 13) | `x` |
| `ZCte` | `qexec_execute_ctes_first ()` after the CTE ran | `x` |
| `ZEnd`, `YEnd` | `execute_job_internal ()` after `qexec_clear_xasl_for_parallel_aptr ()` | `x`, `err` |
| `RunEnd` | after the top block's `run_jobs ()` returned NO_ERROR | — |
| `ErrEnd` | injected: `CUBRID_TLA_ERR_EXEC=<k>` fails the top block with ER_QPROC_INVALID_XASLNODE before its `run_jobs ()` on execution k | — |
| `EndTop`, `FreeRoot` | `delete_parallel_query_executors ()` before and after deleting the root | root id `e` |
| `Stop` | `~query_executor ()` root branch after `stop_workers ()` | `e` |
| `Sweep` | end of `delete_parallel_query_executors ()` | `n` children deleted |

Hidden (not logged): `Visit`, `Done` (under A_top no executor is left for the walk), and the jobs inside Z and P
(XASL 2, 3, 6, 8), which the model does not have.

| Run | Content | Cfg | Result |
|---|---|---|---|
| `traces/normal-err.log` (`RunNormalErr`) | QA's statement twice in one session (`trace.sql`), the second ended by `CUBRID_TLA_ERR_EXEC=2`; 17 events; ids 1–3 then 4–6, `stale=0` on the second Build, `Sweep n=2` both times | `ExecLifetimeTrace.witness-trace-normal-err` | accepted: every event consumed (`violation TraceNotDone`, depth 23) |
| `traces/no-sweep.log` (`NoSweepRun`) | the same run with the first `Sweep` event removed (develop's end clear) | `ExecLifetimeTrace.reject-no-sweep` | refused at depth 11 (`pass`) |

## Result

2026-12-10, `tools/tla/tla-check docs/tla/CBRD-28247`: **RESULT: OK**, run dir
`.git_ignored_dir/scratch/tla/CBRD-28247-20261210-190738-2600017` (all 17 cfgs PASS).

| cfg | verdict | states (generated/distinct), depth |
|---|---|---|
| ExecLifetime | pass | 12,850 / 6,938, 33 |
| ExecLifetime.scale-3 | pass | 75,576 / 33,006, 49 |
| b-today, a-root-today (comparison) | pass | 2,196 / 1,026, 31 each |
| mutants cur, cur-old, b, a-root, sweep-early, no-null | each violates its expected property (NoUseAfterFree, NoOldExecutor, NoneLeftAtEnd ×2, NoUseAfterFree, NoDoubleDelete) | depth 14, 15, 8, 8, 6, 10 |
| witnesses cte2, err-running, skip | each reached | depth 15, 5, 12 |
| ExecLifetimeTrace.witness-trace-normal-err | run accepted (17 events) | 29 / 27, 23 |
| ExecLifetimeTrace.reject-no-sweep | corrupted run refused | 16 / 15, 11 |
| ExecLifetimeInd.apalache-indinv | IndInv inductive (Apalache, 1,305 s) | |

Spec sha256 (from the run's summary): `ExecLifetime.tla` 9bbd70f459d6…, `ExecLifetimeInd.tla` b8ebda265bbd…,
`ExecLifetimeTrace.tla` e68521a0e1a3…, `ExecLifetimeTraceData.tla` 2e198979e123….
Dead expressions are the lines listed under "Dead expressions" above, each explained there. TLAPS 요청 없음.
Engine sha of the implementation: `a79ddee9dc` (CUBRID/cubrid#9133); trace build: scratch worktree at that sha plus
the instrumentation, libcubrid sha256 81efd764f890….
