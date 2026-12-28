# RunJobsClear — PR 8873 (CBRD-28503): step 6 of run_jobs () clears the interrupt once

Engine sha `f49ec55417562a06cdec728ad607f5ed3fd904d0` (PR head), merge-base `6dc6a97ebf`.
Head variant `Mutant = "none"`; develop's loop is `Mutant = "base"`.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | The root executor's step 6 ends (the server thread returns) even when the query timeout passed and another transaction's interrupt is raised. | JIRA CBRD-28503 Expected Result; PR Purpose TO-BE |
| C2 | When step 6 ends after a failed job (m_interrupt set), the leader's own transaction flag that the jobs raised is clear, unless a raise reached it after the leader's clear. | code comment at run_jobs () step 6 ("clear interrupt before set error"); PR Implementation ("실제로 한 일은 첫 호출의 플래그 지우기") |
| C3 | num_interrupts equals the number of raised flags: the leader's clear decrements it once per flag it clears and never on the timeout branch. | logtb_is_interrupted_tdes () / logtb_set_tran_index_interrupt () contract; PR keeps one call |
| C4 | Without a query timeout, develop's loop and the head's one call leave the same state: the loop clears at most once unless a raise reaches the flag between its calls. | PR Implementation ("루프가 정상으로 끝나던 때도 실제로 한 일은 첫 호출의 플래그 지우기"); PR Remarks ("그 밖의 동작은 같습니다") |

## Refinement map (model -> code)

| Model | Code | One step because |
|---|---|---|
| `flag[t]` | `LOG_TDES::interrupt` of tran `t` | plain int written by `logtb_set_tran_index_interrupt` and `logtb_is_interrupted_tdes`; each write is one step, the paired `num_interrupts` update is an atomic right after it (see the atomicity note below) |
| `num` | `log_Gl.trantable.num_interrupts` | `ATOMIC_INC_32` (HAVE_ATOMIC_BUILTINS) |
| `timedOut` | `tdes->query_timeout > 0 && tdes->query_timeout < log_get_clock_msec ()` | the clock only moves forward; read inside `logtb_is_interrupted_tdes` |
| `mint` | `query_executor::m_interrupt.get_code () != NO_INTERRUPT` | set by `execute_job_internal` before it raises the tran flag |
| `jpc[j]` | one `execute_job_internal ()` call | |
| `LeaderCall` | `logtb_is_interrupted_tran (thread_p, true, &continue_checking, thread_p->tran_index)` -> `logtb_is_interrupted_tdes` (log_tran_table.c) | flag test, clear and decrement run in one call of one thread; the read of `num_interrupts` after the decrement is a separate load that only feeds `cc` (develop only) |
| `LWait` | px_query_executor.cpp `query_executor::run_jobs` steps 4-5 end (`m_join_context.get_running_jobs () == 0`), step 6 reads `m_interrupt` | the running-jobs counter is atomic and the leader reads it last before step 6 |
| `LClear` | px_query_executor.cpp `run_jobs` step 6, `(void) logtb_is_interrupted_tran (...)` once (head) | one call |
| `LLoop` | develop 6dc6a97ebf `run_jobs` step 6, `while (continue_checking && is_interrupt) { is_interrupt = logtb_is_interrupted_tran (...); }` | one loop turn = one call |
| `LEarly` | mutant only: the clear moved before step 4's wait | model invention for the ordering mutant |
| `JDone(j)` | `execute_job_internal`, `err_code == NO_ERROR`, `sub_running_jobs ()` | |
| `JFail(j)` | `execute_job_internal`: the early return when `interrupt_p->get_code () != NO_INTERRUPT`, or `err_code != NO_ERROR` after `qexec_execute_mainblock` (an execution error, or a check that saw the flag or the timeout) | the job decides alone |
| `JRaise(j)` | `execute_job_internal`: `interrupt_p->set_code (...)` then `logtb_set_tran_index_interrupt (cur_thread_p, tran_index, true)` | m_interrupt is set before the flag; both precede `sub_running_jobs ()` |
| `JEnd(j)` | `join_context_p->sub_running_jobs ()` after a failure | |
| `Tick` | the clock passes `tdes->query_timeout` | environment |
| `MeRaise` | `logtb_set_tran_index_interrupt (.., Me, true)` from another thread: `xlogtb_kill_or_interrupt_tran` (KILL QUERY), CAS cancel, `parallel_query::task_manager::handle_error` (px scan / hash join workers inside a job) | one write + atomic inc |
| `MeClear` | a job thread's `logtb_is_interrupted_tran (clear = true)` on Me (`qmgr_is_query_interrupted`, `qmgr_get_old_page`, px scan `task::loop`), or a later request of Me after the query | one call |
| `ORaise(o)` / `OClear(o)` | another transaction's flag raised (KILL QUERY on it) / consumed by its own thread or unset | one write + atomic |
| `cleared`, `killAfterClear`, `lclears` | ghosts: the leader made its clear call; a raise reached Me after it; the leader's clears that consumed a flag | |

Callers of the protocol entry: `logtb_is_interrupted_tran` has 13 call sites (code-index); only `run_jobs` step 6 looped on `continue_checking` with clear = true. `net_server_wakeup_workers` and `xtran_wait_server_active_trans` call it with clear = false and no loop; `task_manager::clear_interrupt` already calls once. No other loop on `continue_checking` exists in `src/` at the head (`grep -rnE "while *\(.*(continue_check|is_interrupt)" src` prints nothing).

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `TypeOK` | invariant | variable types | — |
| `LeaderFinishes` | liveness, WF on the leader and on each job | `<>(lpc = "done")` | C1 |
| `ClearedAtEnd` | invariant | `lpc = "done" /\ mint => ~flag[Me] \/ killAfterClear` | C2 |
| `NumConsistent` | invariant | `num = Cardinality(Raised)` | C3 |
| `BaseOneClear` | invariant (base, no timeout, no kill) | `lclears <= 1 \/ killAfterClear` | C4 |
| `IndInv` | inductive invariant (Apalache) | TypeOK, NumConsistent, RunningAfterWait, RaisedHasMint, NotClearedBefore, KillAfterClearNeedsClear, DoneMintCleared, LclearsRange, NoEarlyLoop, NoClearsBeforeClear, ClearedAtEnd | C2, C3 |

## Fault model

| Fault | Modeled as |
|---|---|
| error return | `JFail` any time a job runs (execution error, division by zero, OOM of the state copy) |
| interrupt / query cancel | `MeRaise` any time (KILL QUERY, CAS cancel, px worker `handle_error`), `MeClear` by a job's own check; other transactions' `ORaise`/`OClear` any time |
| query timeout | `Tick` once, any time before the leader ends; never un-passes |
| lock timeout, deadlock victim | not applicable: step 6 requests no lock |
| conditional latch failure | not applicable: step 6 fixes no page |
| OOM | covered by `JFail`; step 6 allocates nothing |
| crash / kill -9 | not applicable: step 6 writes nothing durable; the process dies with the loop |
| spurious wakeup | not applicable: step 4's wait on the wake event is abstracted to `LWait`'s guard `Running = {}` (its epoch protocol is outside the diff) |
| concurrent DML, vacuum, checkpoint, page flush, HA log apply, nested statement snapshot | not applicable: the diff touches only the interrupt flag of the transaction |
| non-active transaction branch (`!LOG_ISTRAN_ACTIVE`) | not applicable: the leader's transaction is active while its query runs |

Fairness: weak fairness on the leader (`LeaderStep`) and on each job (`JStep(j)`), provided by the server thread and the px worker pool running the job to its end. The environment (`Tick`, `MeRaise`, `MeClear`, `ORaise`, `OClear`) has no fairness. In the develop loop the stuck turn changes no variable (the timeout branch leaves `flag`, `num`, `cc`, `isInt` as they are), so weak fairness cannot force it out: that is C1's violation, the JIRA defect.

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-base` | develop 6dc6a97ebf: `while (continue_checking && is_interrupt)` loop | liveness (`LeaderFinishes`) | C1 |
| `mutant-noclear` | step 6 drops the call | violation `ClearedAtEnd` | C2 |
| `mutant-early` | the clear runs before step 4 waits for the jobs | violation `ClearedAtEnd` | C2 (the head relies on step 6 running after `running_jobs == 0`) |
| `mutant-baddec` | `logtb_is_interrupted_tdes` decrements `num_interrupts` on the timeout branch | violation `NumConsistent` | C3 |
| `witness-base-late-kill` | develop loop, no timeout: a KILL reaching Me between its two calls is consumed by the second | violation `NotBaseTwoClears` (reached) | C4 (the one case where develop and the head differ without a timeout) |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-done-past-timeout` | head: the leader ends step 6 with `timedOut`, `mint` and another transaction's flag raised (the JIRA condition) |
| `witness-base-late-kill` | develop: `lclears = 2` (a raise between the two calls is eaten) |

## Dead expressions (pass cfgs)

| Line | Why never evaluated |
|---|---|
| RunJobsClear.tla:61, RunJobsClear.tla:62, RunJobsClear.tla:63, RunJobsClear.tla:64, RunJobsClear.tla:65, RunJobsClear.tla:66, RunJobsClear.tla:67, RunJobsClear.tla:68 | `LeaderCall`'s conjuncts as reached through `LEarly` (mutant early) and `LLoop` (mutant base) in the head cfgs, and through `LEarly`/`LClear` in the base cfgs; TLC lists each call site's copy, and the copy under the cfg's own leader action is evaluated (coverage rows `line 61, col 8 to line 65` and `66`-`68` under `LClear`: 8 each) |
| RunJobsClear.tla:74, RunJobsClear.tla:75, RunJobsClear.tla:76 | `LEarly`: mutant "early" only |
| RunJobsClear.tla:90, RunJobsClear.tla:91, RunJobsClear.tla:92, RunJobsClear.tla:93 | line 90's `THEN UNCHANGED` is mutant "noclear" only; in the base cfgs `LClear` is never enabled (LWait goes to "loop") |
| RunJobsClear.tla:100, RunJobsClear.tla:101, RunJobsClear.tla:102, RunJobsClear.tla:103, RunJobsClear.tla:104 | `LLoop`: mutant "base" only |
| RunJobsClear.tla:129, RunJobsClear.tla:130 | `Tick` in the base no-timeout cfgs (`TimeoutPossible = FALSE`) |
| RunJobsClear.tla:134, RunJobsClear.tla:135, RunJobsClear.tla:136, RunJobsClear.tla:137 | `MeRaise` in the base no-timeout cfgs (`KillPossible = FALSE`) |

## Bounds and limits

- TLC: Others = {o1, o2}, Jobs = {j1, j2}; scale Others = {o1, o2, o3}, Jobs = {j1, j2, j3}. Raises and clears are unbounded (flags are booleans).
- Apalache IndInv: one step from any IndInv state, role sets fixed at 2 others and 2 jobs.
- Liveness only within TLC's bounds.
- Not modeled: the `!LOG_ISTRAN_ACTIVE` branch, the pl session interrupt (`session_clear_pl_session_interrupt` after the clear; unchanged by the diff), the error-message swap after the clear, non-root executors (they never clear).
- Atomicity note: `tdes->interrupt` is a plain int written next to an atomic counter; a raise and a clear of the same flag racing could leave `num` off by one. That race exists on develop identically and the diff does not change it; the model takes each flag write with its counter update as one step.

## Trace validation

Instrumented optdebug build of the PR head `f49ec55417` (scratch worktree `PR-8873-instr`, instrumentation adds 95 lines and removes none; `libcubrid.so` sha256 `48239a841b2b207de45729eac617948c12ae88041e7a766ae73a3f8136f69034`). Events: `LStart`/`LWait`/`LClear` in `run_jobs ()` (root executor), `JFail`/`JRaise`/`JEnd` in `execute_job_internal ()`, `Raise`/`Unset` in `logtb_set_tran_index_interrupt ()`, `Clear` in `logtb_is_interrupted_tdes ()`; seq from one atomic fetch-add right after each step. Runs through `just ctp shell` (container, parallelism=4): `tla_a` = the TC `cbrd_28503` scenario, `tla_b` = review-only scenario (C runs the same query without a timeout; dba KILLs u1's open transaction, u1's next statement consumes it, dba KILLs C). `traces/raw-run-*.txt` are the server logs; the segments are cut at the root executor's `LStart` by tools/segment.py (tran indexes -> me/o1, xasl pointers -> j1/j2).

| cfg | Run | Covers |
|---|---|---|
| `witness-trace-control` | tla_a positive control (no timeout) | `JDone`, `LWait` mint=0 |
| `witness-trace-timeout` | tla_a check 3: u1's flag raised before LStart, `setQueryTimeout(1)` | `JFail`, `JRaise`, `JEnd`, `MeClear` by a job, `LWait` mint=1, `LClear` cleared=1, hidden `Tick` |
| `witness-trace-kill` | tla_b | `ORaise`, `OClear`, `MeRaise`, `MeClear`, `JFail`/`JRaise`/`JEnd`, `LWait`, `LClear` |
| `reject-clear-before-wait` | timeout run with LClear and LWait swapped (seq renumbered) | refused at event 8 (depth 9) |
| `reject-cleared-flipped` | timeout run with `LClear cleared=0` while the flag is raised | refused at event 9 (depth 10) |
| `reject-raise-after-end` | timeout run with j1's JRaise after its JEnd (seq renumbered) | refused at event 2 (depth 3) |

Every action of the refinement map appears in an accepted run except `LEarly` and `LLoop` (mutant only) and `Tick` (hidden: the build logs nothing when the clock passes the deadline; the timeout run's `-4` and `JFail` show it fired).

## Result

- 2026-12-02, `tools/tla/tla-check .claude/review/PR-8873/tla/run-jobs-clear`: `RESULT: OK`, run dir `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/run-jobs-clear-20261202-171824-908843`.
- TLC: main 2340/440 states (depth 12), scale-3 21848/2864 (depth 14), live 2340/440, base-notimeout and base-notimeout-live 660/172.
- Mutants rejected: base (liveness, 347160/84573, depth 2112), noclear and early (ClearedAtEnd), baddec (NumConsistent). Witnesses reached: done-past-timeout, base-late-kill.
- Apalache: `apalache-indinv` passed (IndInv inductive, one step, 2 others and 2 jobs).
- TLAPS 요청 없음.
- Trace validation: 3 runs accepted (control depth 5, timeout depth 11, kill depth 15), 3 corrupted runs refused; build PR head `f49ec55417` optdebug instrumented, `libcubrid.so` sha256 `48239a841b2b207de45729eac617948c12ae88041e7a766ae73a3f8136f69034`.
- Counterexamples on the head variant: none. `witness-base-late-kill` is the one develop/head difference without a timeout (a raise between develop's two calls is eaten by develop, left raised by the head; the transaction's next check consumes it, as on develop's serial path when a KILL arrives after the last check): classified as an intended difference, no finding.

```
spec sha256:
d700b2896814e77a79e2e1a73ad5d5acc029f7124357e1e7d1d4d5f7c62e0a84  RunJobsClear.tla
f22ccbb5ad2a95074e4f95c2814eaa2808ef2d1cea3efb100e776ea6a1b6173d  RunJobsClearTrace.tla
638c50633930e7107b3e1303af0b492f0a4fdad541183cd56ba34a8e278f4fe2  RunJobsClearTraceData.tla
6bc6417e5e09f57b3b7a50bf8c404c9ba31ac5992361153fa89159db02dbff35  RunJobsClear.apalache-indinv.cfg
5f6cb648f189dff1a33b4d8b197397a478b9743ee26bad135859fe8ecede8e37  RunJobsClear.base-notimeout-live.cfg
b264c7c01ca45f70e67867df90c1c3bd29530d5688d8db44da6648afbc53c348  RunJobsClear.base-notimeout.cfg
bc100a0de7c07bf48cf1d2b9473d3dc461223593e9668184a1fd8552a6e3ad85  RunJobsClear.cfg
101984b05df7d88284635c48dfcafacd5edb741dcf33e53bdfa4c4b6a0c521af  RunJobsClear.live.cfg
093d66ec5d4b4ac8f2818a2a1cf08253f4c8f68072789eb0b63ce9ef6e6d98b1  RunJobsClear.mutant-baddec.cfg
161515bee6f8136f86f28910855ea022b9c170170c0be8cb43f3fc11052c16df  RunJobsClear.mutant-base.cfg
1afe94cf669e61e0e78c348ef0b2e4ac249730f04e582be2017d6981ca2f0dbe  RunJobsClear.mutant-early.cfg
30815357ca62e0a361b7ae5f825f2548938c29a57d3c32dd66bb5c0dc94cba44  RunJobsClear.mutant-noclear.cfg
eac11d10d385374b262ad32c6e72e13b7780a096cf08ba91a366a961d5200280  RunJobsClear.scale-3.cfg
9c3d621c3f017ac8d2845a8fe08bc3f659ee73b82d5ff057ca4a088ef6fc81b1  RunJobsClear.witness-base-late-kill.cfg
3ad8e5440d2489f7f767b812b3ec5781c4c48ea7553a7e5be6e262e69b63d63d  RunJobsClear.witness-done-past-timeout.cfg
1dff412108132043a1104c3c551ff7121e0bf414c9502e73e7dd46c952d2eb1e  RunJobsClearTrace.reject-clear-before-wait.cfg
57c9ea3f028014c9914cc015ec402ef6cbf1d7f17e8107a2e2c6c69184b7fc62  RunJobsClearTrace.reject-cleared-flipped.cfg
5280ae1fd983444b8523c21e9a345b67d75b4bb32f7f21736942431f4815f66b  RunJobsClearTrace.reject-raise-after-end.cfg
c5bb96b1b6cf5ee9cbaa8f6da48906bc72c978ecd33671e27ea66eb8e7fee5bc  RunJobsClearTrace.witness-trace-control.cfg
ae49f40ba35023995b940868fb9591fa53e84b0ea6a3d4eca481613df51b9988  RunJobsClearTrace.witness-trace-kill.cfg
2f80b1618b103db72ef79e6924ca27990967005df50b5f929d8e79f365cf8a7e  RunJobsClearTrace.witness-trace-timeout.cfg
22f1dadb90c012c5261215106e5980ca9b5c453d6895e4de3d44953c11c16e79  MAP.md
```
