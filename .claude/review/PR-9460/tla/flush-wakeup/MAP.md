# FlushWakeup: the handover of a flush request, and of a stop, to a daemon that falls asleep

Engine: PR 9460 head f258bd4a35 (merge-base f197186658). Written from the code, not from the PR text.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | A flush request that comes while the daemon falls asleep is served without a timeout. No commit waits for the 1 s limit. | CBRD-29299 Description and Acceptance Criteria 1; PR "TO-BE"; comment in `thread_waiter.hpp` |
| C2 | A stop is not lost, also for a daemon with an infinite wait. | PR Implementation, item 4 |
| C3 | The asserts of `goto_sleep`, `awake` and `run` hold when a sleep is skipped while a waker waits for `m_mutex`. | asserts in `thread_waiter.cpp` |
| C4 | A sleep is skipped only for a pending request or a stop. The other daemons get no extra round. | CBRD-29299 Implementation, item 3; PR "모든 데몬이 깨움을 기억하게 하는 방법은 쓰지 않았습니다" |

## Refinement map (model -> code)

| Model | Code | One step because |
|---|---|---|
| `D_top` | `daemon::loop_with_context`, `is_stopped ()` in the `while` | one atomic load |
| `D_exec` | `log_flush_execute`: `BO_IS_SERVER_RESTARTED ()` and `log_Flush_has_been_requested` | `up` only goes to TRUE and only the daemon clears `req`: the two loads commute |
| `D_flush` | `logpb_flush_pages_direct` | under LOG_CS; the append list is taken in it |
| `D_bc` | `log_release_commit_waiters`: broadcast, `req = false` | under `gc_mutex`; a request of a thread without it is as if it came before the broadcast |
| `D_pstop`, `D_setup` | `looper::put_to_sleep`, `is_stopped ()`; `log_get_log_group_commit_interval` | one atomic load each |
| `D_late` | `looper::put_to_sleep`: `period > execution_time` is false, `wait_for (0)` returns at once. A recorded run showed this path; the first model lacked it | no shared access |
| `D_lock`, `D_goto` | `waiter::wait_for` / `wait_inf`, `m_mutex`; `goto_sleep`: `m_status = SLEEPING` | lock; one seq_cst store |
| `D_hwstop`, `D_hwreq` | the `has_work` lambda of `put_to_sleep`; `log_is_flush_requested` | one atomic load each |
| `D_enter`, `D_woke` | `m_condvar.wait_for` / `wait` | release and sleep are atomic; wake, relock and predicate are under `m_mutex` |
| `D_run` | `waiter::run` and the unlock | under `m_mutex` |
| `K_req`, `K_read` | `log_wakeup_log_flush_daemon`: the store; `waiter::wakeup`: the first `m_status` read | one atomic access each |
| `K_lock`, `K_notify` | `waiter::wakeup`: second read, `awake`, unlock; `notify_one` | under `m_mutex`; the notify is after the unlock |
| `C_append` | the commit record goes to the prior list, before `logpb_flush_pages` | one append |
| `C_while`, `C_check`, `C_wait`, `C_woke` | the wait loop of `logpb_flush_pages` | one read of `nxio_lsa`; `gc_mutex`; release and sleep are atomic |
| wakers `Others` | `log_wakeup_log_flush_daemon` from `pgbuf_flush_victim_candidates`, `pgbuf_flush_checkpoint` path, `prior_lsa_wait_if_list_full`, asynchronous commit | no lock held |
| `S_stop`, `S_join` | `daemon::stop_execution` | one atomic exchange; join. `StopNow` is the code step; `S_stop` adds `cnt = MaxC`, which only bounds the search |
| `hw = FALSE` | each looper without `has_work`: all daemons but log-flush | |

Not in the model: `commit_batch.wait_before_drain`. It delays `D_flush` with its own mutex, its own condvar and a bounded wait.
A commit with `log_group_commit_interval_in_msecs` > 0 does not request a flush in its first round; the PR does not touch that path.

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| spurious wakeup of the daemon | `D_spurious`, at most `MaxTO` |
| timeout of the daemon, timeout or spurious wakeup of a commit | `D_timeout`, `C_timeout`, at most `MaxTO`, no fairness: C1 and C2 hold without them |
| flush by another thread | `OtherFlush`, at most `MaxOF`, no fairness |
| store buffer (a plain `m_status`) | `sbuf`, `Drain`; only in `plain_status`: a seq_cst store leaves none |
| error, interrupt, OOM, latch, lock, crash, vacuum, DML, HA, nested statement | not applicable: no mapped function returns an error, allocates after the start, takes a latch, or writes durable state other than the flush |
| fairness | weak, on each thread. The code gives it: finite commits, and each lock is held for finite steps |
| stop | the server stops the flush daemon after its commits (`log_daemons_destroy`); any other daemon at any time |

## Properties

| Name | Kind | Claim |
|---|---|---|
| `NoLostRequest`, `WaiterCovered` | invariant | C1 |
| `CommitsReturn` | liveness | C1 |
| `NoLostStop`, `StopEnds` | invariant, liveness | C2 |
| `AssertsHold` | invariant | C3 |
| `SkipHasReason` | invariant | C4 |
| `IndInv` | inductive invariant, contains each invariant above | C1-C4 |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `no_recheck`, `no_recheck_live` | the merge-base: no `has_work` | `NoLostRequest`; liveness | C1 |
| `plain_status` | the recheck with a non-atomic `m_status` | `NoLostRequest` | C1 |
| `early_recheck` | `has_work` before `goto_sleep` | `NoLostRequest` | C1 |
| `reset_outside_gc` | `req = false` after the unlock of `gc_mutex` | `WaiterCovered` | C1 |
| `no_stop_check`, `no_stop_check_live` | the lambda without `is_stopped ()` | `NoLostStop`; liveness | C2 |
| `no_second_check` | `wakeup` without its second read of `m_status` | `AssertsHold` | C3 |
| `skip_always` | the sleep is skipped with no work | `SkipHasReason` | C4 |

## Witnesses

`window`: a request in the window is seen by the recheck. `stop-window`: the same for a stop. `all-done`: all commits and the stop end.

## Bounds and limits

Main: 2 committers with 2 commits, 1 other waker, 1 timeout, 1 other flush. `scale-3`: 3 committers. `live`: 1 commit each.
Apalache: `IndInv` is inductive for every count of commits, requests, timeouts and flushes, with 3 committers and 2 other wakers.
Liveness holds within the TLC bounds only.

## Trace validation

Build: optdebug of head f258bd4a35 plus TLATRACE lines, `libcubrid.so.11.5` sha256 3511b3b9842e.... The diff is
`../../evidence/tla-instrumentation.diff`. It replaces 10 lines: an atomic access and its event
are one step under a trace lock. Values, order and locks of the code are the same. Delays: `WINDOW` waits between the period decision
and `wait_for`; `HOLD` waits between the first status read of `wakeup` and `m_mutex`. The commit bounds of the trace cfgs are 400.

| cfg | Run | What it covers |
|---|---|---|
| `witness-trace-plain` | 2 sessions, 1 s, no delay | the usual handover, 2 requests in the natural window, a stop of a sleeping daemon |
| `witness-trace-window` | the same, `WINDOW` 3 ms | 100 requests in the window, each seen by the recheck |
| `witness-trace-hold` | the same, `HOLD` 3 ms | 95 wakers that find the sleep already ended (`K_lock` without `awake`) |
| `witness-trace-idle` | 1 s of commits, then 2.5 s idle | `D_timeout` with no work |
| `witness-trace-stopwin` | `WINDOW` 500 ms, stop in it | `D_hwstop` with stop = 1: the daemon does not sleep |
| `witness-trace-async` | `async_commit=yes`, `WINDOW` 1.1 s | `Others`: a request without `gc_mutex`; `D_late` in 3 rounds |
| `witness-trace-norecheck` | the build with `CUBRID_TLA_MUTANT=no_recheck` | mutant `no_recheck` accepts the run; it has commits of 1,004 ms and `C_timeout` |
| `reject-recheck`, `reject-stop` | the recheck reads no request, no stop | refused |
| `reject-drop`, `reject-swap`, `reject-run` | no broadcast event; status read before the request; no wakeup | refused |

`TraceLog` is read through `Log`: TLC evaluates a zero-arity definition one time, but a replaced constant at each use (100 states/s against
100,000 states/s).

Not recorded: `D_spurious` (the operating system decides), `C_timeout` on the head (no kept recording has it; the mutant run has it), and `hw = FALSE` (the trace has the flush daemon only; the unit test
`test_sleep.cpp` runs the infinite wait).

## Result

2026-12-24, `tla-check --final`: `RESULT: OK`, 28 cfgs pass, 0 fail. Summary: `../../evidence/tla-final-summary.txt`. TLAPS 요청 없음.

| cfg | States / distinct | Depth |
|---|---|---|
| `FlushWakeup` | 1,406,186 / 374,886 | 55 |
| `live` | 378,504 / 103,138 | 47 |
| `scale-3` | 4,674,143 / 1,108,236 | 53 |
| `apalache-indinv` | pass | - |

Engine f258bd4a35db2572bd74bdaa2149e99e0dfc6ad8. Trace build optdebug, `libcubrid.so.11.5`
3511b3b9842e9c35845906d6c98952dac276d408cdb4428bef6bd3385b66d3c4.

```
f02e1cbec42bde05897e28227e9712bc4e6abf184cd0a5cfbef76f3461e9d6af  FlushWakeup.tla
86824b3c16dcd0ec0a71e3c155c2c5e36a7a4646445da2400e41d07536f8102c  FlushWakeupTrace.tla
4e5cecfbe00ad1a52ddfcddb09781ea91e3117a8684defe72fd7379769a67e35  FlushWakeupTraceData.tla
6bc6417e5e09f57b3b7a50bf8c404c9ba31ac5992361153fa89159db02dbff35  FlushWakeup.apalache-indinv.cfg
84d3b015bbe5a2701843b8e90d629f892bb08de71b03e9b2b8b90c6ecbb8a7e8  FlushWakeup.cfg
0864eb33bf2690b476512a0dc0090fee31402e266b6ad7eadf82cce373f2406f  FlushWakeup.live.cfg
01596f3f23afce9a0ae9ceea890d669bc75270c26cb9665bf9c127356f2af01a  FlushWakeup.mutant-early_recheck.cfg
a2e7d5a8e914d6de98a9612ccd6e63f85190f4564854376b4a7f932ab6e4f3c3  FlushWakeup.mutant-no_recheck.cfg
97e2ff1615c9012612a37cd9fd0e29153f08632819491d3be3479524ea445213  FlushWakeup.mutant-no_recheck_live.cfg
fcb01d7a9e20dc7f6689e50c5bcf433c31516e4e8d4b7a99051639eb9f8d71c4  FlushWakeup.mutant-no_second_check.cfg
bef1229ead084c5c028e298fefb7a4bb7cfc3472161860761338743488f3e6e7  FlushWakeup.mutant-no_stop_check.cfg
2f47cf570cf132e5d8a33905750dc4bc6dfdee1ce0e4efc576cd314dd4b4558a  FlushWakeup.mutant-no_stop_check_live.cfg
0e4d8ce0022a3fd514c2622515e86b761b52e5b588c9741c1ec774b93017ff7f  FlushWakeup.mutant-plain_status.cfg
40d89976fbc3a2e5c7b35220316ab2ed1cc5af6916c657d641c38476d57515a9  FlushWakeup.mutant-reset_outside_gc.cfg
98fc31b62020d12e4e592b38604c3190b14f0b8df4db7a4b05f3c656137c8e4e  FlushWakeup.mutant-skip_always.cfg
719ad20ca69fde436b4907be56c73330b3ba8e80ff8fa514eb0e0ee058a25611  FlushWakeup.scale-3.cfg
2df0967e42c8d7fcfc4ccaa2fbfa34e9e24d8eb8e1f63c20902dea88fba0dbaf  FlushWakeup.witness-all-done.cfg
ece12faf201a17a8e5d269f64acc96948f31e92a712302610bb7aff411f840b8  FlushWakeup.witness-stop-window.cfg
778e399abde5be4ef88930d9148e22540a85aad7c222d86ab2b963c4bc0cdd93  FlushWakeup.witness-window.cfg
21ed411daef131079a5a80c10879720a5e3c1f02deb1fc3c580155c55e4564fc  FlushWakeupTrace.reject-drop.cfg
12c07731ce38f55f2e86b919727dadecbd2fa57ab3f81c01c0a0301a6aaa1ae9  FlushWakeupTrace.reject-recheck.cfg
15b5a8f6d31d0c101c4b1e4dcc4369f4c4d1b8dda0090689c8f5358d9e68f278  FlushWakeupTrace.reject-run.cfg
a155567b3a547fc29224900f4c55fe5f3347869c20747b24ed2471e2ca320cf1  FlushWakeupTrace.reject-stop.cfg
6e25475b57d8f0241baa8766a1802f1f75fac0945ea6f61ae135cb4018e5e1c7  FlushWakeupTrace.reject-swap.cfg
c2414a8ae0d1e835ab0ad0790772388aa12030c4efb9cebc1c8f17fd9213f3c4  FlushWakeupTrace.witness-trace-async.cfg
681b562ca1b947ff524fc86e10e7a9314c238150f2e7977acccc3859e7484dd2  FlushWakeupTrace.witness-trace-hold.cfg
81cbc7146bc1aebe0a7181b6e96c0d09f584937c0c555d601abca10eada8779a  FlushWakeupTrace.witness-trace-idle.cfg
55787886943d16d628518a9dc7f988e482fb0d4a67f0db6c9811665f0398cdc1  FlushWakeupTrace.witness-trace-norecheck.cfg
ab9c6f1d3a578cc590a5c1b31723f8e3756e4aab821d6f3408c1a31157e86df5  FlushWakeupTrace.witness-trace-plain.cfg
45b35c64047ce39f19326ff3ba028cc7f09a061895cabf4ea361f541699a2aa9  FlushWakeupTrace.witness-trace-stopwin.cfg
ca1569e360057d6c920dd31dde1f26325a3eff4a594ae11df92f5dd2684dd254  FlushWakeupTrace.witness-trace-window.cfg
```
