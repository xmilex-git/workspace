# TxEnd — the execution token, the transaction end in a section, and the PL callback victim (PR 8653 at 802149e07)

R1 is a client request of transaction T that may open a parallel section and sends callbacks to the client;
while the client handles one it sends requests of T (R2). The token makes one request of T run at a time;
a commit from another thread in a section is refused, an abort deferred to R1, and a PL callback that is the
first thread of a deadlock victim leaves the abort to its caller (CBRD-28180).

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | One request of T runs at a time; a request that waits for the client's reply gives the token up. | PR body "실행권 ... 요청은 하나"; JIRA design "Execution token"; `transaction_exec_token.cpp` header |
| C2 | Every request ends: no wait between R1, the client's requests and the section's workers is left (the reply wait, the no-reply callback of CBRD-27782, the worker victim). | PR body "콜백 응답 받기 ... 실행권을 놓는다", "병렬 풀 스레드이면 형제를 기다리는 루프를 건너뛴다"; JIRA A/C |
| C3 | No commit happens while the section's workers run: a commit from another thread is refused with `ER_SP_TCL_DDL_IN_QUERY`. | JIRA Specification Changes 1; `xtran_end_is_refused_or_aborted ()` |
| C4 | No abort happens while the section's workers run: an abort from another thread is deferred to the opener, which aborts after joining them. | JIRA Specification Changes 2; `lock_group_defer_abort ()` |
| C5 | No abort happens while the PL callback's statement (and its system operation) is open. | JIRA (log_abort () assert), CBRD-28180; `tran_defer_abort_to_pl_caller ()` |
| C6 | A deferred abort is done once and not lost: the caller's statement fails on it even if the PL caught the error, and a commit that meets it aborts once. | PR body commits 9, 18, 20, 33; `logtb_fail_if_abort_deferred ()`; `return_error_to_client_internal ()` |

## Refinement map (model -> code)

| Model | Code | One step because |
|---|---|---|
| `R1Begin`, `R2Begin(o)` | `net_server_request ()` -> `logtb_exec_begin ()` -> `tx_exec_token::own ()` | the token's CAS; the wait is the guard `Own` |
| `R1DataYield` / `R1DataResume` | `css_receive_data_from_client_with_timeout ()` reading the rest of R1's own request: `logtb_exec_yield ()` / `logtb_exec_resume ()` | `give_back ()` CAS / `own ()` |
| `R1Open(s)` | `worker_manager::try_reserve_workers ()` -> `lock_group_section_begin ()` | one atomic add |
| `R1Call(k)` | `xs_callback_send ()` / `xs_callback_send_no_receive ()`, `send_data_to_client_no_reply ()` | the send |
| `R1Yield` / `R1Resume` | `css_receive_data_from_client_with_timeout ()`: `logtb_exec_yield ()` / `logtb_exec_resume ()` | token CAS / `own ()` |
| `R1Reply` | the client's reply arrives (environment, after the client handled the callback) | |
| `R1Close` | `worker_manager::release_workers ()`: `wait_workers ()`, `lock_group_section_end ()` | the section count drops after the join |
| `R1End` | `executor::execute ()` / `method_invoke_group` / `compile ()` -> `logtb_fail_if_abort_deferred ()`; `return_error_to_client ()` -> `need_to_abort_tran ()` -> abort; `logtb_exec_end ()` | the request thread's own steps up to the token's release |
| `R2Send`, `ClientDone` | the client's request while handling a callback; its reply | environment |
| `R2Run` | `xtran_server_commit ()` (`xtran_end_is_refused_or_aborted ()`), `xtran_server_abort ()` (`lock_group_defer_abort ()`), `lock_suspend_internal ()` first-victim branch (`thread_is_px_worker ()` / `session_is_pl_callback ()` skip) | the request thread holds the token |
| `R2Rollback` | `xtran_server_abort ()` with no section: `log_abort ()` | |
| `R2Reply` | `return_error_to_client ()` -> `tran_server_unilaterally_abort_tran ()` -> `tran_defer_abort_to_pl_caller ()`; `logtb_exec_end ()` | |
| `R2VictimWait` | before the change: the first victim's loop on `css_count_transaction_worker_threads ()` | mutant only |
| `WEnd` | a pool thread's task ends (`worker_manager::pop_task ()`) | |
| `DoAbort` | `log_abort ()`; `logtb_clear_tdes ()` clears `abort_deferred` | |

Not modeled: 2PC attach (`logtb_exec_try_take ()`, reviewed by reading; reached by test14 in the PR's package, not run here); the CAS/ping/shutdown requests that take no token (`net_server_request_runs_alongside ()`); several clients (the token is per transaction index); nested sections opened by R2.

## Properties

| Name | Kind | Claim |
|---|---|---|
| `OneRunner` | invariant | C1 |
| `Ends` | liveness, WF on `Next` without `Terminated` | C2 |
| `NoCommitUnderWorker` | invariant | C3 |
| `NoAbortUnderWorker` | invariant | C4 |
| `NoAbortUnderCallback` | invariant | C5 |
| `AbortedOnce`, `DeferredAbortDone` | invariant | C6 |
| `IndInv` | inductive, Apalache (`apalache-indinv`) | C1, C3-C6 |

## Fault model

| Fault | Modeled as |
|---|---|
| deadlock victim (first thread a PL callback) | `R2Run` outcome `victim` |
| deadlock victim (first thread a pool thread) | `R1Open` with `wVictim` |
| PL catches the error | `R1Reply` `caught` choice |
| PL commit / rollback | `R2Run` outcomes `commit`, `rollback` |
| client sends no request for a callback | `ClientDone` with `reqs = 0` |
| nested SP (CBRD-28180) | constant `Nested` (the caller's wait is not ended by the interrupt) |
| interrupt, killtran, disconnect | not modeled here (LockGroup's `Abort`; disconnect clears the section in `xboot_unregister_client ()`) |
| crash | not modeled: no durable state beyond the abort itself |

Environment assumption: the client sends no ROLLBACK or COMMIT once the statement's transaction is aborted (`R2Begin` offers only `read` then).

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-no-token` | no execution token (merge-base, CBRD-27782) | `OneRunner` | C1 |
| `mutant-no-yield` | the reply wait keeps the token | deadlock | C2 |
| `mutant-pre-change-worker-victim` | a pool thread first victim waits for R1 (merge-base) | deadlock | C2 |
| `mutant-pre-change-callback-victim-nested` | callback victim loops, nested SP (merge-base, CBRD-28180) | deadlock | C2, C5 |
| `mutant-pre-change-callback-victim` | callback victim loops, R1 aborts on the interrupt (merge-base) | `NoAbortUnderCallback` | C5 |
| `mutant-no-commit-refusal` | commit runs in the section (merge-base) | `NoCommitUnderWorker` | C3 |
| `mutant-no-defer-in-section` | rollback aborts in the section (merge-base) | `NoAbortUnderWorker` | C4 |
| `mutant-no-deferred-check` | the statement does not fail on a deferred abort | `DeferredAbortDone` | C6 |
| `mutant-double-abort` | the error reply aborts again after a commit aborted (before commit 20) | `AbortedOnce` | C6 |

## Witnesses

| cfg | Reached |
|---|---|
| `witness-deferred-abort` | a callback victim's abort deferred and done by R1 |
| `witness-commit-refused` | a commit refused in the section |

## Dead expressions (main and scale cfgs)

TLC counts an operator's body at its call sites, so the bodies of `DoAbort` (TxEnd.tla:79, TxEnd.tla:80, TxEnd.tla:81, TxEnd.tla:82), `Take` (TxEnd.tla:92) and `Give` (TxEnd.tla:93) show 0 although aborts and token steps fire (`witness-deferred-abort`, every trace). Mutant-only branches: TxEnd.tla:130 and TxEnd.tla:147 (`no_yield`), TxEnd.tla:215 (`pre_change_callback_victim`), TxEnd.tla:230 and TxEnd.tla:231 (`R2VictimWait`). The record run lists exactly these lines.

## Bounds

Main: 2 callback rounds, 2 client requests per round, 1 data wait, all outcomes and sections. Scale: 3 rounds, 3 requests. Apalache: `CInit` leaves `MaxRounds`, `MaxReqs`, `MaxDataWaits` and `Nested` open.

## Trace validation

Instrumented scratch worktree `pr8653-instr` (802149e07 + TLATRACE lines only), install `~/optdebug/CUBRID-pr8653-instr`, libcubrid sha256 `694bf8df59243697…`. Runs: test4 of the PR's package (200-row parallel scan, parallelism 6, select-list Java SP `T4Sp`), the window from R1's request start to its end around its section.

| Run | Events | Outcome | cfg |
|---|---|---|---|
| read (`t4_rd`) | 1,222 | accepted | `TxEndTrace.witness-trace-read` |
| rollback (`t4_rb`, `pl_transaction_control=yes`) | 980 | accepted | `witness-trace-rollback` |
| commit (`t4_cm`) | 320 | accepted | `witness-trace-commit` |
| victim (`t4_dlk` with session B) | 34 | accepted | `witness-trace-victim` |
| read with an R2 start moved before R1's yield | | refused | `reject-r2-before-yield` |
| victim with the deferral to the caller removed | | refused | `reject-victim-no-defer` |

The trace cfgs offer only reply callbacks: no-reply callbacks are not logged and send no request, and an unbounded hidden no-reply round only multiplies states. One R2 request in the rollback run read more of its own request from the client (an `XYield`/`XResume` pair with no event between); the preprocessor drops such pairs of non-R1 threads (`prep4.py`).

## Result

- 2026-11-24, `tools/tla/tla-check .claude/review/PR-8653/tla/tx-end` -> `RESULT: OK` (21 cfgs). Run dir `.git_ignored_dir/scratch/tla/tx-end-20261124-193746-2814130`. Spec sha256: `TxEnd.tla` 9b7e44317dda16e3; `TxEndTrace.tla` ed058986591a445e; `TxEndTraceData.tla` ca7d3e644766139.
- main 14,536/8,562 states depth 32; nested the same; scale-3-rounds 41,460/22,870 depth 37; `Ends` holds in all three. 9 mutants rejected, 2 witnesses reached, `apalache-indinv` passes (IndInv inductive over every value of the integer constants), 4 trace runs accepted (read 39,837 states depth 2,840; rollback 32,290 / 2,253; commit 10,502 / 729; victim 1,060 / 68), 2 corrupted runs refused.
- Engine: `802149e07` + TLATRACE, optdebug (`~/optdebug/CUBRID-pr8653-instr`, libcubrid sha256 `694bf8df59243697…`). TLAPS 요청 없음.
