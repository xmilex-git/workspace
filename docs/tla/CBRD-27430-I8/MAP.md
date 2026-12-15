# CBRD-27430 I8 — a fold session's memory limits and the server memory limit (#676)

Map ticket [I8 메모리 상한·예약분·세션 메모리 회수](https://github.com/xmilex-git/workspace/issues/676), part of the
[CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618); it blocks the
[final gate](https://github.com/xmilex-git/workspace/issues/662). On develop a CAS process's size (VmRSS+VmSwap,
`broker_process_size.c` `getsize`) is held to the broker conf's `APPL_SERVER_MAX_SIZE` (the CAS restarts at a safe
point keeping the server session, `cas_dispatch.c` FN_KEEP_SESS) and `APPL_SERVER_MAX_SIZE_HARD_LIMIT` (the broker
kills the CAS within a second, `broker.c` UTS_STATUS_RESTART). The fold has no CAS process: `restart_is_near` is 0
and PSIZE is 0. The server has no memory limit at all.

Module `Memory` (plain TLA+, state-shaped): one step per section the session thread runs at a boundary of its own,
or per adoption / claim under the session's mutex. A design model: the code read is fork `cas-fold-v2`
`799d70c342` (worktree `~/dev/cubrid-worktree/cas-fold-v2-676`, branch `wip/676`), the implementation does not exist
yet.

trace-exempt: design before implementation; the implementation's model refines this one (cubrid-tla step 9) and carries the trace validation.

Decisions. Round 1 (orchestrator 2026-12-15, Q1–Q7 as recommended; ADR 0084 "I8"): scope is the server memory
limit, the two session limits, the session's reclaim and the PSIZE column; session memory = the workspace heap + the
session's parser blocks + the statement cache + the network buffers; the session limits are the broker conf's
`APPL_SERVER_MAX_SIZE` / `_HARD_LIMIT` (0 = no soft limit); the server limit is one new server parameter over
VmRSS+VmSwap sampled every second (0 = none); at the limit only non-DBA new connections and PREPARE / EXECUTE /
EXECUTE_BATCH are refused; the reserve is what the unrefused work uses above the limit; a yielded session gives its
client half back. Round 2 (orchestrator 2026-12-15, Q1–Q5 as recommended): Q1 the session thread checks its own
memory against the hard limit at every server call (`enter_server`) and before its driver reply — no daemon
(options `Memory.mutant-daemon-*.cfg`); Q2 the reclaim (soft, and after a hard-limit failure) is a yield: the reply,
then the driver connection closes, the session becomes a kept session whose client half (handles, workspace,
statement cache) its own thread resets before it can be resumed, and the driver reconnects and prepares again as
after develop's CAS restart — this replaces round 1 Q4's "the connection and the handles stay" (option
`Memory.mutant-inplace.cfg`); Q3 the parameter is `max_server_memory_size`; Q4 two new server errors (the server
limit refusal; the session hard limit stop) and develop's CAS log lines kept in the session's SQL log; Q5 claims
C1–C10.
Implementation round (orchestrator 2026-12-15): Q1 the reset happens only at a reclaim and at a yield of a session over its
soft limit; a seat yield or a broker reset under the limit keeps the client context (round 1 Q7 changed: develop's
CHANGE CLIENT gave the resuming client a warm CAS, `cas_execute.c:592-617` at develop `0e61c6cdb8`); Q2 a
KEEP_CONNECTION=ON session takes the same reclaim, and until #689 lands its connection end ends the session (the
fold's ON rule now) — not modeled apart: it is `Disconnect`.

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `NoRefusedWork` | safety | While the server is at its memory limit, a session outside the DBA group neither connects (adoption or resume) nor starts a PREPARE / EXECUTE / EXECUTE_BATCH. | round 1 Q6; round 2 Q5 |
| C2 | `EndTranOpen` | safety | Commit and rollback are never refused for memory. | round 1 Q6 |
| C3 | `DbaServed`, witness `NotDbaOver` | safety + witness | A DBA session is never refused for memory, and at the limit it still runs statements. | round 1 Q6; principle 7 |
| C4 | `NoOkOverHard` | safety | A statement never ends with success while its session's memory is over the hard limit. | round 1 Q4 (hard); round 2 Q1 |
| C5 | `KillOwnOnly` | safety | A hard-limit stop ends only a statement of the session that went over. | round 2 Q1, Q5 |
| C6 | `ReclaimSafe` | safety | The reclaim runs only outside a transaction (develop's `restart_is_needed` safe point). | round 1 Q4 (soft) |
| C7 | `OneOwner` | safety | A kept session's client half is touched by one thread: its reset ends before another connection can resume it. | round 2 Q2, Q5 |
| C8 | `SoftBack` | liveness | A session at a safe point over its soft limit comes back under it (or ends). | round 1 Q4 (soft); round 2 Q2 |
| C9 | `HardStops` | liveness | A running statement over the hard limit stops. | round 1 Q4 (hard); round 2 Q1 |
| C10 | `KeptBounded`, witness `NotKeptWarm` | safety + witness | A kept session holds no more client-half memory than its soft limit: a reclaimed one holds none once its reset ended, a session yielded under its limit keeps its context warm. | round 1 Q7, **changed by implementation round Q1** (orchestrator 2026-12-15: develop's CHANGE CLIENT left the CAS's workspace warm, so only a reclaim, or a yield over the soft limit, resets) |

C8 and C9 assume only that the session thread's own boundary work proceeds: weak fairness on `Reclaim`, `ResetDone`,
`Check` and `Fail` (and on `DRead`/`DKill` for the daemon option). Code: the session thread runs them at its request
boundary before it reads the next driver request. Nothing is assumed of the driver or the environment (`Connect`,
`StartStmt`, `Grow`, `Yield`, `Disconnect`, `Sample` have no fairness).

## Refinement map

Planned code sites at `799d70c342` (the implementation adds the guarded parts).

| Action / variable | Code site | Protection | One step because |
|---|---|---|---|
| `st`, `tidx` | session registry entry, `conn_entry` tran index (`boot_register_client` / `boot_unregister_client`) | adoption under `m.seat_mutex` (`adoption.cpp` `handle_handoff`) | the session's attach and detach each run in one section of the adopting / retiring thread |
| `Connect(s)` | `adoption.cpp` `handle_handoff` (new connection) and `session.c` `session_claim_kept_context` (resume, `csc_kept` check at :3162 under `state_p->mutex`); the refusal reads the sampled flag there | `m.seat_mutex`; `state_p->mutex` | the claim tests and clears `csc_kept` in one mutex section |
| `over`, `Sample` | a server daemon reading `/proc/self/status` VmRSS+VmSwap every second into one atomic flag | atomic store / load | one store; readers load once per decision |
| `StartStmt(s)` | `cas_dispatch.c` before `server_fn_table` of CAS_FC_PREPARE, _EXECUTE, _PREPARE_AND_EXECUTE, _EXECUTE_BATCH; the due reclaim of the previous boundary has run (`NeedReclaim`) | session thread only | single owner |
| `pin`, `loose`, `Grow(s)` | workspace heap footprint (`quick_fit.c` `db_workspace_heap_size`), parser node / string blocks (`parse_tree.c` block mallocs), statement cache, net buffer; pin = what live srv handles' `DB_SESSION`s hold (`cas_handle.h:123`) and the classes they reference (`work_space.c` `ws_cull_mops` frees only released MOPs) | session thread only | single owner; nobody else writes them |
| `Check(s)` | `network_interface_cl.c` `enter_server` (every depth): session memory > `APPL_SERVER_MAX_SIZE_HARD_LIMIT` → the new hard-limit error | session thread only | single owner |
| `EndOk(s)` | the driver reply of `cas_dispatch.c`; checks once more before replying | session thread only | single owner |
| `Fail(s)` | the error reply: `ux_end_tran (CCI_TRAN_ROLLBACK)` then the reply; `hardAfter` makes the reclaim due | session thread only | single owner |
| `EndTran(s)` | CAS_FC_END_TRAN, no memory guard | session thread only | single owner |
| `Reclaim(s)` | the boundary where develop's `restart_is_needed` returned 1 (`cas_dispatch.c:895` FN_KEEP_SESS): the yield path of `driver_session.cpp` `retire` (`registry_auto_finish`) | session thread only until the publish | the close and the start of the reset happen before anything is published |
| `Yield(s)` | #672 yield for a seat or `cubrid broker reset`, same `retire` path; it resets only when the session is over its soft limit | as above | as above |
| `reset`, `ResetDone(s)` | in `retire`, before `ux_end_session` keeps the session: `hm_srv_handle_table_final`, statement cache clear, workspace reset (destroy + recreate the session's lea heap); then `session.c:933` publishes `csc_kept` under `session_p->mutex` | the publish is the mutex section at :933 | the reset is the old thread's private work; the publish is one mutex section |
| `Disconnect(s)` | `retire` without a yield: rollback, `ux_end_session`, `boot_unregister_client` | session thread only | single owner |
| `dq`, `DRead`, `DKill` | daemon option only (rejected, round 2 Q1): `logtb_set_tran_index_interrupt` on the tran index read earlier | none between the read and the interrupt | two steps: the read and the interrupt are separate sections |
| `ghost` | violation flags | — | — |

## Fault table

| Fault | Where | Modeled / not applicable |
|---|---|---|
| error return | every server call of the statement | modeled as `Check` → `Fail` (the hard-limit error is one error return; other errors take the same reply path and are not this change's) |
| interrupt / query cancel | the statement's loops | not applicable: a cancel ends the statement through the existing path; the hard limit adds no new wait |
| lock timeout, deadlock victim | — | not applicable: no lock is added |
| conditional latch failure | — | not applicable: no page access is added |
| OOM | the reset's heap recreate | not modeled: a failed recreate leaves the session without a workspace heap; the implementation ends the session (as a failed `db_create_workspace_heap` does now) — an implementation-model row |
| crash / `kill -9` | — | not applicable: nothing durable is written |
| spurious wakeup | — | not applicable: no condition wait is added |
| concurrent DML, vacuum, checkpoint, HA apply | — | not applicable: no page or version is read |
| nested statement (SP SQL) | `enter_server` at depth > 1 | covered by `Check` at every depth: a callback's server call fails and the outer statement fails with it |
| server RSS moving with memory no session counts | `Sample` | modeled: the flag flips freely (`Sample` toggles `over` at any step) |
| the driver going away at any boundary | `Disconnect` | modeled |
| broker_changer changing the limits | `cas_server_session_config_apply` at a request boundary | not modeled: the session thread reads its own copy at a boundary; the constants stand for the copy in force |

## Mutants

| Cfg | Claim | Removes | Expected |
|---|---|---|---|
| `Memory.mutant-no-refuse-connect` | C1 | the refusal at adoption / resume | violation `NoRefusedWork` |
| `Memory.mutant-no-refuse-stmt` | C1 | the refusal at PREPARE / EXECUTE dispatch | violation `NoRefusedWork` |
| `Memory.mutant-refuse-commit` | C2 | adds a memory guard to END_TRAN | violation `EndTranOpen` |
| `Memory.mutant-refuse-dba` | C3 | the DBA exception of the refusal | violation `DbaServed` |
| `Memory.mutant-no-end-check` | C4 | the check before the driver reply | violation `NoOkOverHard` |
| `Memory.mutant-daemon-late` | C4 | option R2-Q1 (b), rejected: a statement ends before the daemon looks | violation `NoOkOverHard` |
| `Memory.mutant-daemon-kill` | C5 | option R2-Q1 (b), rejected: a daemon interrupts the tran index it read | violation `KillOwnOnly` |
| `Memory.mutant-reclaim-in-tran` | C6 | the safe-point condition of the reclaim | violation `ReclaimSafe` |
| `Memory.mutant-publish-before-reset` | C7 | the order reset → publish (`csc_kept` set first) | violation `OneOwner` |
| `Memory.mutant-inplace` | C8 | option R2-Q2 (b), rejected: the reclaim keeps the connection and what the handles pin | liveness (`SoftBack`; the session's every later statement fails at the hard check) |
| `Memory.mutant-no-check` | C9 | the self check at `enter_server` | liveness (`HardStops`) |
| `Memory.mutant-keep-on-yield` | C10 | the reset of the client half after a reclaim | violation `KeptBounded` |
| `Memory.mutant-yield-keeps-over` | C10 | the reset of a session that yields over its soft limit | violation `KeptBounded` |

## Witnesses

| Cfg | Outcome |
|---|---|
| `Memory.witness-dbaover` | a DBA session runs a statement while the server is at its limit (C3) |
| `Memory.witness-hardfail` | a statement fails at the hard limit and its transaction is rolled back |
| `Memory.witness-softreclaim` | a session over its soft limit reclaims through the yield |
| `Memory.witness-keptwarm` | a session yielded under its soft limit stays kept with its client half (a warm resume) |
| `Memory.witness-hard-reclaim-nosoft` | with `APPL_SERVER_MAX_SIZE=0` (no soft limit) a hard-limit failure alone brings the reclaim |

## Dead expressions

Sub-expressions the pass cfgs never evaluate:

| Line | Expression | Why it is never evaluated in the pass cfgs |
|---|---|---|
| `Memory.tla:171`, `Memory.tla:172` | `Refuse`'s effect | violation ghost: a DBA refusal is enabled only under `Mutant = "refuse_dba"` (`Memory.mutant-refuse-dba.cfg` fires it) |
| `Memory.tla:198` | `EndTran`'s `tran'` inside `ENABLED EndTran(s)` | not dead: `EndTranOpen` evaluates the action under ENABLED, where TLC reports the primed assignment's nested reference as 0; the action itself fires (coverage of `EndTran` is non-zero) |
| `Memory.tla:214`, `Memory.tla:215`, `Memory.tla:216` | `Reclaim`'s in-place branch | option-only branch: `SoftAction = "inplace"`, rejected in round 2 Q2 (`Memory.mutant-inplace.cfg` fires it) |
| `Memory.tla:261`, `Memory.tla:262` | `DRead`'s effect | option-only branch: `HardCheck = "daemon"`, rejected in round 2 Q1 (`Memory.mutant-daemon-*.cfg` fire it) |
| `Memory.tla:266`, `Memory.tla:268`, `Memory.tla:269`, `Memory.tla:270` | `DKill`'s effect | the same option (`Memory.mutant-daemon-kill.cfg` fires it) |

## Bounds

Main: `S = {s1, s2}`, `Dba = {s2}`, `T = {1, 2}`, `Soft = 1`, `Hard = 2`, `MaxMem = 3`. Scale: three sessions over two
tran indexes, `MaxMem = 4`. `nosoft`: `Soft = 0`. IndInv by Apalache over `Soft ∈ 0..3`, `Hard ∈ 1..4`,
`MaxMem ∈ 2..5` (two sessions, two tran indexes). Liveness only inside the TLC bounds. `EndTranOpen` uses ENABLED,
which Apalache does not take, so it is checked by TLC on every reachable state of the main and scale cfgs and is not
an IndInv conjunct; for `Mutant = "none"` it is the guard of `EndTran` read back.

## Implementation model (MemoryImpl)

`MemoryImpl.tla` is the implementation of fork `wip/676` `71c6cc57df`, one action per section of the code, and refines
`Memory` (`HardCheck = "self"`, `SoftAction = "yield"`) through `M == INSTANCE Memory WITH ...` at its end
(`MemoryImpl.refines.cfg`, `PROPERTY Refines`). The steps the design takes in one and the code in several (the hard
check, the reply, the five sections of a retirement, the claim and its activation) are stuttering steps of `Memory`
except the one named in the last column.

| Action | Code | Protection | Memory step |
|---|---|---|---|
| `Connect(s)` | `driver_session.cpp` `driver_session_run`: a fresh `client_session_context`, `csc_activate`, `db_restart_ex`, `session_adopt_client_context`; the login refusal after `registered = true` (`BOOT_NORMAL_CLIENT_TYPE`, not a utility, not DBA, `session_server_memory_refuses`) | the session thread alone until the session is published | `Connect` |
| `Claim(s)` | `session.c` `session_claim_kept_context` (`csc_kept && ref_count == 0`, then `csc_kept = false`, `ref_count++`); with a context the thread swaps to it, without one (`cold_resume`) `apply_kept_session_id` and a fresh login that `session_check_session` attaches | `state_p->mutex` | `Connect` |
| `Act(s)` | `driver_session.cpp` `csc_activate (ctx)` after the swap: the bracket mutex, held by the old thread until its `csc_deactivate` | `ctx->bracket_mutex` | stutter |
| `BeginStmt(s)` | `cas_dispatch.c` `cas_process_request`: `cas_server_memory_refuses_statement` (PREPARE, EXECUTE, PREPARE_AND_EXECUTE, EXECUTE_BATCH, EXECUTE_ARRAY) and `cas_server_memory_request_begin` arming the hard limit | the session thread alone | `StartStmt` |
| `BeginRel(s)`, `ReplyRel(s)` | END_TRAN: `cas_server_memory_request_begin` gives it hard limit 0; `fn_end_tran` → `ux_end_tran` sets `con_status` out of transaction (`fresh` goes) | the session thread alone | stutter, `EndTran` (stutter when only `fresh` goes) |
| `Grow(s)` | `parse_tree.c` `pt_count_block_bytes`, the workspace heap, the reply buffer (`csc_memory_bytes`) | the session thread alone | `Grow` |
| `Hit(s)` | `network_interface_cl.c` `enter_server`'s self check (`mem_hard_hit`, `logtb_set_tran_index_interrupt`), or `session_memory_hard_take`'s `used > limit` before the reply | the session thread alone | `Check` |
| `ReplyStmt(s)` | `cas_dispatch.c` after `server_fn`: `cas_server_memory_hard_reply` (rollback, -1433, `mem_reclaim_due`), else the request's reply | the session thread alone | `Fail` (hit) or `EndOk` |
| `Reclaim(s)` | `driver_session.cpp` `request_loop`: `connection_is_detachable () && cas_server_memory_reclaim_due ()`, `registry_auto_reclaim`, break | the session thread alone | `Reclaim` |
| `Yield(s)` | `registry_auto_finish` of a yield for a seat or a broker reset; `drop_context = yielded && (reclaim \|\| cas_server_memory_over_soft ())` | the session thread alone | `Yield` |
| `DropBegin(s)` | `session.c` `session_drop_client_context_begin`: `csc_dropping = true` | `state_p->mutex` | stutter |
| `KeepPub(s)` | `session.c` `xsession_end_session` keep (`:1024`): `csc_kept = csc_p != NULL && !csc_dropping` | `state_p->mutex` | stutter |
| `FreeConn(s)` | `driver_session.cpp` retire: `boot_unregister_client`, `css_free_conn` (`ref_count--`, the seat) | `state_p->mutex` (ref), `css_Conn_rule_lock` (seat) | stutter |
| `Deact(s)` | `csc_deactivate`; the daemon's `csc_retire_and_delete` waiting on the bracket mutex of a context it retired goes on | `ctx->bracket_mutex` | stutter |
| `DropEnd(s)` | `session.c` `session_drop_client_context_end` (owned = `csc_dropping && csc_p == ctx`: `csc_p = NULL`, `csc_kept = true`), then `csc_retire_and_delete` of an owned context | `state_p->mutex`, then the bracket | `ResetDone` |
| `Disconnect(s)` | the driver's CON_CLOSE: rollback, `ux_end_session` without keep, the context retired with the session | the session thread alone | `Disconnect` |
| `Expire(s)` | `session.c` the session control daemon: `session_remove_expired_sessions` → `session_state_uninit` → `csc_retire_and_delete` of `csc_p` (waits for the bracket) | `sessions.states_hashmap`, `state_p->mutex`, the bracket | none: checked with `UseExpire = TRUE` against the implementation's invariants only |
| `Sample` | `session.c` `session_server_memory_execute` (the "server-memory" daemon, 1 s) | `session_Server_memory_kb` (atomic) | `Sample` |

`fresh` is the CAS state of a connection, in-transaction from its start (`cas_server_support.cpp:316`, as `cas_common_main.c:136` for a CAS) until an END_TRAN or the rollback of a hard-limit reply (`ux_end_tran (..., true, ...)`): `connection_is_detachable` is false meanwhile, so a session neither reclaims nor yields between its connection and its first END_TRAN.

Implementation invariants: `OneOwner` (C7 on the code: one thread in a context's bracket, a serving thread's context
live, no use after free, no double delete), `KeptBounded` (C10), `CtxOwned`, `NoLeak` (a live context belongs to a
session or a thread), and the claims C1, C2, C4, C6 on the code's steps. Liveness `SoftBack` (C8) and `HardStops` (C9)
under weak fairness of the session thread's own steps (`Hit`, `ReplyStmt`, `Reclaim`, the five retirement sections),
`MemoryImpl.live.cfg`, one session.

| Mutant cfg | Claim | Code defect | Expect |
|---|---|---|---|
| `MemoryImpl.mutant-no-refuse-connect` | C1 | the login refusal | violation `NoRefusedWork` |
| `MemoryImpl.mutant-no-refuse-stmt` | C1 | `cas_server_memory_refuses_statement` | violation `NoRefusedWork` |
| `MemoryImpl.mutant-refuse-commit` | C2 | END_TRAN refused | violation `EndTranOpen` |
| `MemoryImpl.mutant-no-end-check` | C4 | `session_memory_hard_take`'s `used > limit` | violation `NoOkOverHard` |
| `MemoryImpl.mutant-no-check` | C4, C9 | both checks | violation `NoOkOverHard` |
| `MemoryImpl.mutant-reclaim-in-tran` | C6 | `connection_is_detachable` before the reclaim | violation `ReclaimSafe` |
| `MemoryImpl.mutant-yield-keeps-over` | C10 | `cas_server_memory_over_soft` in `drop_context` | violation `KeptBounded` |
| `MemoryImpl.mutant-publish-before-reset` | C7 | `!csc_dropping` in the keep publish: a claim takes the context the retirement then deletes | violation `OneOwner` |
| `MemoryImpl.mutant-delete-unowned` | C7 | the owned test of `session_drop_client_context_end`: a context the daemon retired is deleted again | violation `OneOwner` |

| Witness cfg | Outcome |
|---|---|
| `MemoryImpl.witness-hard-fail` | a hard-limit failure makes the reclaim due |
| `MemoryImpl.witness-cold-resume` | a session reclaimed without its context is claimed, logged in afresh and runs a transaction |
| `MemoryImpl.witness-claim-before-deact` | a claim comes before the old thread left the bracket; the new thread waits for it |
| `MemoryImpl.witness-expired-while-dropping` | the daemon removes the session while its retirement drops the context |
| `MemoryImpl.witness-kept-warm` | a session yielded under its soft limit is kept with its context and memory |
| `MemoryImpl.witness-finished` | every session ends |

Dead expressions of the implementation model:

| Line | Expression | Why |
|---|---|---|
| `MemoryImpl.tla:237` | `BeginRel`'s `req'` inside `ENABLED BeginRel(s)` | not dead: `EndTranOpen` evaluates the action under ENABLED (as `Memory.tla:198`); `BeginRel` fires |
| `MemoryImpl.tla:383`, `MemoryImpl.tla:384`, `MemoryImpl.tla:385`, `MemoryImpl.tla:386`, `MemoryImpl.tla:387`, `MemoryImpl.tla:388`, `MemoryImpl.tla:389`, `MemoryImpl.tla:390` | `Expire`'s effects | dead only in `MemoryImpl.refines` and `MemoryImpl.live` (`UseExpire = FALSE`: `Memory` has no expiry); the main, witness and mutant cfgs fire it |

Over-approximation of the code: `Yield` of a session over its soft limit at a safe point. With fixed limits the code
reclaims right after the reply that took the session over (`request_loop`), before it can yield; the state is reached
when `broker_changer` lowers `APPL_SERVER_MAX_SIZE` under an idle session (the new limit reaches `cas_session_cfg`
with the next copy of the configuration), which is the case `drop_context`'s `cas_server_memory_over_soft ()` serves.

Path tests (fork `unit_tests/tla_paths/test_memory_paths.cpp`, `CBRD-27430-I8/*.path`, `mutants/*.patch`): the server
is booted in-process and each model session is served by session threads that run `cas_process_request` on the
requests the test writes (PREPARE for `BeginStmt`, END_TRAN for `BeginRel`); a unit of the model is 256 MB counted in
the context's parser blocks, the broker limits are `Soft`/`Hard` units and a half. Step sites: `mem.request`
(`cas_server_memory_request_begin`), `mem.refused` (`cas_dispatch.c`), `mem.hit` (`enter_server`), `mem.reply`
(`cas_server_memory_hard_reply`), `csc.retire*`. Found by them and fixed in the code (fork `8da0327495`): the hard
reply's rollback called the server with the limit still armed and raised `mem_hard_hit` and the interrupt again
(`witness-hard-fail`: hit TRUE in the code after the reply, FALSE in the model); `session_memory_hard_take` now
disarms the limit for the rest of the request.

Bounds: `S = {s1, s2}`, `Dba = {s2}`, `T = {1, 2}`, `Soft = 1`, `Hard = 2`, `MaxMem = 3`, `MaxCtx = 3` (a context number
is reused once deleted and referenced by no one). Liveness: one session, `MaxCtx = 2`.

## Result

2026-12-15 (after implementation round Q1), `tools/tla/tla-check docs/tla/CBRD-27430-I8` → `RESULT: OK`; run dir `.git_ignored_dir/scratch/tla/CBRD-27430-I8-20261215-104039-199140` (the earlier `RESULT: OK` run `CBRD-27430-I8-20261215-103135-133639` is superseded: it checked the reset at every yield). TLAPS 요청 없음. Trace validation: trace-exempt (design before implementation). Engine sha read: fork `cas-fold-v2` `799d70c342`.

```
Memory expect=[pass] got=[pass] states=36759/6768 depth=18 2s dead-expr-lines=171,172,198,214,215,216,261,262,266,268,269,270
Memory.live expect=[pass] got=[pass] states=36759/6768 depth=18 3s dead-expr-lines=171,172,214,215,216,261,262,266,268,269,270
Memory.mutant-daemon-kill expect=[violation KillOwnOnly] got=[violation KillOwnOnly] states=17313/4510 depth=12 2s
Memory.mutant-daemon-late expect=[violation NoOkOverHard] got=[violation NoOkOverHard] states=513/224 depth=7 2s
Memory.mutant-inplace expect=[liveness] got=[liveness] states=51961/9826 depth=20 3s
Memory.mutant-keep-on-yield expect=[violation KeptBounded] got=[violation KeptBounded] states=2662/925 depth=9 1s
Memory.mutant-no-check expect=[liveness] got=[liveness] states=18319/3472 depth=16 2s
Memory.mutant-no-end-check expect=[violation NoOkOverHard] got=[violation NoOkOverHard] states=506/225 depth=7 1s
Memory.mutant-no-refuse-connect expect=[violation NoRefusedWork] got=[violation NoRefusedWork] states=243/122 depth=6 1s
Memory.mutant-no-refuse-stmt expect=[violation NoRefusedWork] got=[violation NoRefusedWork] states=252/129 depth=6 1s
Memory.mutant-publish-before-reset expect=[violation OneOwner] got=[violation OneOwner] states=2602/823 depth=9 2s
Memory.mutant-reclaim-in-tran expect=[violation ReclaimSafe] got=[violation ReclaimSafe] states=658/294 depth=7 1s
Memory.mutant-refuse-commit expect=[violation EndTranOpen] got=[violation EndTranOpen] states=184/109 depth=6 1s
Memory.mutant-refuse-dba expect=[violation DbaServed] got=[violation DbaServed] states=108/74 depth=5 2s
Memory.mutant-yield-keeps-over expect=[violation KeptBounded] got=[violation KeptBounded] states=1119/454 depth=8 1s
Memory.nosoft expect=[pass] got=[pass] states=48735/9488 depth=20 3s dead-expr-lines=171,172,198,214,215,216,261,262,266,268,269,270
Memory.scale-3 expect=[pass] got=[pass] states=3723801/578986 depth=29 38s dead-expr-lines=171,172,198,214,215,216,261,262,266,268,269,270
Memory.witness-dbaover expect=[violation NotDbaOver] got=[violation NotDbaOver] states=273/150 depth=6 1s
Memory.witness-hard-reclaim-nosoft expect=[violation NotSoftReclaim] got=[violation NotSoftReclaim] states=2270/797 depth=9 2s
Memory.witness-hardfail expect=[violation NotHardFail] got=[violation NotHardFail] states=1077/434 depth=8 1s
Memory.witness-keptwarm expect=[violation NotKeptWarm] got=[violation NotKeptWarm] states=714/322 depth=7 2s
Memory.witness-softreclaim expect=[violation NotSoftReclaim] got=[violation NotSoftReclaim] states=1170/460 depth=8 1s
Memory.apalache-indinv expect=[pass] got=[pass] apalache 8s
```

```
spec sha256:
3dde43b8801fd43acf2543b6b91de3755ae7468ee32fb93f4941d5fc7d779fb1  Memory.tla
6bc6417e5e09f57b3b7a50bf8c404c9ba31ac5992361153fa89159db02dbff35  Memory.apalache-indinv.cfg
afd003d0a11183e7314e19a1e9bdd69a1c493dd51f2b2bf2b00ccf11547d8b12  Memory.cfg
17bb9523b9042a1df20eb31453337361cddcdc1ecac1b22e5d7fb6225989a8fa  Memory.live.cfg
dc749956a27d8d26bdf6223f39d6b95edbd7beacb5dd06300fa2f3903ef48282  Memory.mutant-daemon-kill.cfg
06244ec7bc97e840cc2e3cdf2c0f78393d84f4d996bb3874eb1998e8742049bd  Memory.mutant-daemon-late.cfg
c4fb435d903789b0ebb071cddde8c26344c2e5f5b2ffa739bc3805e2383f3a01  Memory.mutant-inplace.cfg
d63e13b2cdf8c8a2fca7828603f1f7908c0ecdfb0ad292ac7c2424706b94f205  Memory.mutant-keep-on-yield.cfg
f955b62e2d7ddf950671e2f7ef49140c82d9419849545e928ff28d2970ac85dc  Memory.mutant-no-check.cfg
c2a3299f393fbab3a936b830624affcafe805147e8054f49870ad77fd32b250c  Memory.mutant-no-end-check.cfg
1bc9b0b344ad6d14196abb1a5a05b7f7b4a3942ae03fae760f55f673f8ce6060  Memory.mutant-no-refuse-connect.cfg
96b767c8008bededcd861fe989e4115ca9e816156e5bb60e29b9ccbe702019a7  Memory.mutant-no-refuse-stmt.cfg
d900ffd8ca89b68308225e5231cb3a716f3c6828da666b1dc19311e6a1d0792d  Memory.mutant-publish-before-reset.cfg
6da3869961cd751df913f9fddf2ecc8be3c63a04e9d3ce54e95790c1dc45cb52  Memory.mutant-reclaim-in-tran.cfg
589d93f070b8111b2f882d3c1116f0612f2bf2d970f5683f8b871a601dd3ab1b  Memory.mutant-refuse-commit.cfg
1eb1802600755fcb8951fc1e53c732cd4288b8ed687fa52ba9a23d0dbcfd5ee3  Memory.mutant-refuse-dba.cfg
4135577c9457b5188bc14de69ac7f8e9c8472a279ec737eff39757e78f27f465  Memory.mutant-yield-keeps-over.cfg
3a6e172e6fdc6516df0976e8b1793be5dc500a75400dc555671924f6f8dbc588  Memory.nosoft.cfg
945b94c0c0124b75a4c8dcf0786beb416e88d78199138eb6a09c697a70257ba0  Memory.scale-3.cfg
544480248b571aed2b05cd7f496a969266d39ff2b99ce965c7758c15201cb75b  Memory.witness-dbaover.cfg
b2924a27e3a8a724cca0a4716907ed66331ecfa260895a99cafd59d842156b0e  Memory.witness-hard-reclaim-nosoft.cfg
14ff8582d8b984b57eb787900320c304bce42dbef3a8623d8b797213bdb5e1be  Memory.witness-hardfail.cfg
50922d2a0b3432301b3d9de4bf0083c0f87dddb0dbed9d0643054f12ab76f863  Memory.witness-keptwarm.cfg
14cc12581690727d3f752e3b8cae50b8bef7941c14538b4cef62882ad57dd4da  Memory.witness-softreclaim.cfg
26715a6601e6d603c0861140aa79e5a1677cc76a38b51d640928aa11546195dc  MAP.md
```
