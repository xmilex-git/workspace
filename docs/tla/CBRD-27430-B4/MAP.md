# CBRD-27430 B4 — one broker in front of several databases; the domain cache of a server that runs many sessions

Code coordinates are re-grounded on `cas-fold-v2` `7d3b5d5b5a` (2026-12-06, map ticket #664, develop `7ccb5bc867` merge); a coordinate that carries its own revision stays at that revision.

Map [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618), ticket
[B4 TLA+ 검증·이식 — 다중 DB 토큰·브로커 재시작 회계·도메인 캐시 세션 라우팅](https://github.com/xmilex-git/workspace/issues/635).

Two models, each standalone:

- `TokenTable` — the broker's token table and slot count (`broker_direct.cpp`) over the sessions of several
  servers (`adoption.cpp`): equal tokens of two databases, the count after a broker restart or a channel's
  death, the query cancel.
- `DomainCache` — the process's domain lists and a session's own (`object_domain.c`,
  `client_session_context`), and the end of a session with its connection (`driver_session.cpp`).

The ticket asked for a model that EXTENDS B1a (`Handoff.tla`). B1a's directory has no `RESULT: OK` (its IndInv's
inductiveness was stopped by a user decision) and its state space is 1.29e8 states for one database, so the B4
claims are checked in models of their own: the wire order of one channel, the channel generations of one database
and the descriptor lifetimes stay B1a's (`TokenTable.tla` header says what is abstracted).

Code: fork branch `cas-fold-v2` (worktree `~/dev/cubrid-worktree/cas-fold-v2`), the B4 commits `c0c4d9214` and
`294a73c1a` on `f9e3e6637`. The checked head is `16916de659`: those two, the merge of develop `25b933925`
(`09ac1b3ae`, no mapped file touched) and the thread-entry fix below.
Old implementation: `cas-merge` @ `cdb9da11e`, B4 commits `7644733f84` … `f6374a89b9` and the fixes the attribution
table assigns (`de53931490`, `0f410d1328`, `d533969e4d`). What B1a, B1b, A4 and A5 had already taken of them
(token multimap, RESYNC survivors, the session's end with its connection, `db_Connect_status`, SHOW metadata) is
not ported again.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | The broker draws a session's token from the values no entry of its table has, whatever the database; the sessions of two databases behind one broker still hold equal tokens after the broker gave a server's channel up (or restarted) and drew, meanwhile, a token a session of that server kept; a database's SESSION_END and its channel's death change that database's entries only, `slots_used` is the size of the table, and a query cancel interrupts no session but one whose port (when the request carries one) and session id (when the request carries one, or the session's driver always sends one) are the request's — also when the token went to another session of that server between the broker's lookup and the server's interrupt. A cancel whose request matches the entries of several sessions is sent to none. | ticket C1; old `516d7d6be7` (token multimap), `f6374a89b9` F3 (never an arbitrary session); develop CBRD-27389 (`bc1a91769`, `broker.c` receiver: session id of a QC/X1 cancel and of an ST probe); user decision 2026-11-18 (a session's token is its thread's kernel id, ADR 0064), superseded 2026-12-07 by ADR 0084 decision 2 (a token no client can guess; the port and session id checks stay; #673); user decision 2026-12-14 (#673 Q1': the broker draws the token from its whole table) |
| C2 | A HANDOFF never carries a token a session already holds on a server the broker has a channel to, dialed to that server process (re-synced): a server is dialed and re-synced by the first connection of its own database after the broker started or its channel died (#675: a lane per database; no scan of every server before a handoff), so the sessions a server not yet re-synced kept may hold the drawn token — the case of C1's equal tokens. | ticket C2; #117 D7 (a re-sync restores the table); #673 (the broker draws the token); #672 D3; #675 round 1 Q3 (orchestrator 2026-12-14: RESYNC per database) and the narrowing of C2 (orchestrator 2026-12-15) |
| C3 | A session ends with its driver connection: its open transaction is rolled back (a prepared one stays for its coordinator), its server session and its workspace are gone when its thread is. A kept session (KEEP_CONNECTION=AUTO) is the exception until it is resumed or expires. | ticket C3; old `dc0876dff7` (cas.c's end of a connection); B1b C1–C8 (kept sessions) |
| C5 | No two live sessions of one server have one token, whichever broker handed them over, or none (DIRECT_CONNECT): the server refuses a HANDOFF whose token one of its sessions has (TOKEN_TAKEN) and the broker draws again; the server draws a DIRECT_CONNECT's token from the values its registry does not have. | user decision 2026-12-14 (#673: "한서버에 브로커가 2개이상 붙어있으면?", answered by the server's TOKEN_TAKEN check and the broker's redraw) |
| C4 | No node of the process's domain lists holds a workspace MOP: a domain that refers to a class MOP is cached in lists of the session whose workspace has the MOP, found there again by that session only, one node per domain, and freed after the workspace. | ticket C4; A1 handover (domain interning of bracket threads); old `bb690ac042`, `f6374a89b9` F1; develop's sub-client lists (`object_domain.c` `tp_Sub_client_domains`, CS mode with MULTI_CONN_TO_A_SERVER) |

C3 is by construction in the code that B1b ported (`driver_session_run`'s `retire`); the model keeps it as the
premise of C4 (a workspace is freed while the server runs) with the mutant that removes it.

## Refinement map (model -> code)

`bd` = `src/broker/broker_direct.cpp`, `ad` = `src/connection/adoption.cpp`, `ds` =
`src/connection/driver_session.cpp`, `od` = `src/object/object_domain.c`, `csc` =
`src/object/client_session_context.cpp`.

### TokenTable

| Model | Code | One step because |
|---|---|---|
| `DStart(d, p)` | `bd:lane_run` → `brd_dispatch_job` takes the job in the lane of its database (#675; `brd_route_job` put it there) | the lane; a lane is one thread: its steps are this model's one dispatcher (two lanes at once: Bounds) |
| `XDial(e)` | a dial outside a job: `bd:no_server_admits` (the receiver, no live channel: every listening server at once, a thread each) and `bd:dial_listening_servers` of `control_broadcast` / `control_status` (broker_changer, broker reset, broker status) → `channel_get_or_dial`: a dial with HELLO and RESYNC (the reader admits the snapshot, `tokens_admit`), a refused connect, or no answer; a dial that finds the channel live is no step | the database's `dial_mutexes` entry; the admissions under `tokens_mutex` (B1a `DGetCh` … `DResync` in one step) |
| `DDial` | `brd_dispatch_job` → `channel_get_or_dial (job's database)`; NULL → `reject_client_no_server` | as `XDial` |
| `DWait`, `DGiveUp` | `bd:brd_wait_for_slot`: `slots_used < max_slots` under `slots_mutex`, or the admission budget ends | under `slots_mutex` |
| `DSendOk(t, sid)` | `bd:tokens_draw` (a random token no entry of the table has, under `tokens_mutex`), `channel_request (HANDOFF)` with it; `ad:handle_handoff` makes the session's thread (`session_thread_run`), registers the session under `t` when `ad:handoff_token_taken` finds no session of the server with it (under `registry_mutex`), and writes HANDOFF_ACK, then lets the thread run; the reader's `tokens_admit` | B1a `DSend`, `SHReg`, `SHAck`, `RRecv` in one step (abstraction); `sid` is what `ad:registry_set_tran_index` records at the session's login |
| `DTaken(t)` | `ad:handle_handoff`: `ad:handoff_token_taken` finds a session (another broker's, a DIRECT_CONNECT's) with the HANDOFF's token: HANDOFF_REJECT TOKEN_TAKEN; `bd:brd_dispatch_job` draws again (`brd.disp.taken`) | the server's check under `registry_mutex`; the dispatch thread's reply wait |
| `OStart(e, t)`, `OEnd(e, t)` | another broker's `handle_handoff` (past the same check), or `ad:handle_direct_connect` (`ad:registry_new_token`: a token the registry does not have), registers a session the traced broker has no entry of; `ad:registry_session_finished` ends it | under `registry_mutex` |
| `DSendNo` | HANDOFF_REJECT, or the request on a channel that died since the dial | reply read by the dispatch thread |
| `DSendDead` | the request fails on a channel whose server is gone: `channel_kill`, the reader's `tokens_drop_for_channel` | B1a `DWait` timeout/dead and `RDrop` in one step |
| `SEnd(e, t)` | `ad:registry_session_finished` writes SESSION_END; `bd:tokens_end` erases the entry of this token **and this channel's generation** | under `tokens_mutex`; the END reaches the broker in the step that sends it (abstraction) |
| `SCrash(e)`, `SRestart(e)`, `Hang(e)` | the server process dies, starts, stops answering (SIGSTOP) | process boundary |
| `RDie(e)` | `bd:channel_reader_run`'s `recv` fails: `tokens_drop_for_channel`; the database's waits are woken (`seat_wake`), its server is dialed again by its next connection (a dial that got no answer leaves the flag alone) | under `tokens_mutex`; the flag after the drop (a dispatch that reads it earlier finds the channel in the map or dials) |
| `Kill(e)` | `bd:channel_kill` after a reply timeout, or the server closes the channel; the same drop, the server's sessions go on | as `RDie` |
| `BRestart` | the broker process ends and starts: `bd:brd_init` (no channel: the first connection makes the receiver dial every listening server) | process boundary |
| `CnLook(t, q, s)` | `bd:brd_token_channel`: the entries of the token whose ip and port match; two matches → NULL | under `tokens_mutex` |
| `CnSend` | `bd:channel_of_token` (the admitting generation's live channel), `channel_send (CANCEL, session_ref_body)`; `ad:handle_cancel` → `binding_is_named_by` (port and session id against the binding the token has now), `logtb_set_tran_index_interrupt` | `channels_mutex`, `send_mutex`; the server's check under the binding's mutex with the pin (B1a `SCancel`) |

Callers of the entry points (code-index `callers`): `brd_dispatch_job` ← `broker.c:dispatch_thr_f`;
`dial_listening_servers` ← `control_broadcast`, `control_status` (the broker's control thread: `XDial` steps);
`no_server_admits` ← `brd_park_client` (the receiver: `XDial` steps);
`brd_cancel`/`brd_status` ← `brd_cancel_reply_async`/`brd_status_reply_async` ← `broker.c:receiver_thr_f`;
`registry_set_tran_index` ← `driver_session_run`; `handle_cancel`, `handle_status` ← `channel_thread_run`.

### DomainCache

| Model | Code | One step because |
|---|---|---|
| `Begin(s)` | `ds:driver_session_run`: `csc_activate`, `db_restart_ex` (the workspace) | the session's thread, inside its bracket (`bracket_mutex`) |
| `Tran(s, x)` | the session's statements | the session's thread |
| `Mop(s, c, a)` | `ws_mop` of a class in the session's workspace | the bracket |
| `ResolveSess(s, c)` | `od:tp_domain_cache` → `tp_domain_cache_for_sub_client` (search with the client's comparator, insert), and `od:tp_domain_find_object` with a MOP (search of the session's list) — both on `csc_current ()->tp_domains` | only the thread that holds the session's bracket reads or writes the session's lists (A4: one bracket holder) |
| `ResolveProc(s, c)` | mutants only: the same domain into `tp_Domains` | — |
| `ResolveOom(s, c)` | no allocation: the lists are arrays of the context | — (the old `f6374a89b9` F1 path does not exist) |
| `FindOid(t, c)` | `od:tp_domain_find_object` with a class OID and no MOP: the walk of `tp_Domains[type]`, lock-free | reads only; the process lists are append-only and never freed |
| `Yield(s)`, `Resume(s)`, `Expire(s)` | `ds`: `registry_auto_finish` (the context stays with its `session_state`), `boot_resume_client` on another thread, `csc_retire_and_delete` from the session-state daemon | B1b's steps; the bracket moves with the context |
| `EndRollback(s)` | `ds` `retire`: `ux_end_tran (ROLLBACK)` unless `is_xa_prepared ()`, `ux_end_session` | the session's thread |
| `WsFinal(s)` | `csc:csc_teardown`: `sm_final` … `ws_final (false)` | inside the bracket |
| `FreeLists(s)` | `csc_teardown`: `tp_free_sub_client_domains ()` after `ws_final` | inside the bracket |

Callers: `tp_domain_cache` and `tp_domain_find_object` are reached from every domain resolution of the parser,
the schema manager, `or_get_domain` (client and server half) and the executor; the routing is by the domain's
content (`tp_domain_list_has_class_mop`) and the thread's bracket, not by the caller. `tp_domain_find_set` takes
the same branch for a set or MIDXKEY domain whose elements hold a MOP (the model's class stands for any such
domain). `tp_free_sub_client_domains` ← `csc_teardown` ← `csc_deactivate` (orphaned context),
`csc_retire_and_delete`.

## Properties

| Property | Model | Kind | Claim |
|---|---|---|---|
| `SlotsMatch`, `TableExact`, `NoOrphan` | TokenTable | invariant | C1 |
| `CancelIsolation` (ghost `wrongCancel`), `NoAmbiguousPick` (ghost `ambPick`) | TokenTable | invariant | C1 |
| `ServerUnique` (ghost `dupReg`) | TokenTable | invariant | C5 |
| `NoDrawTaken` (ghost `drawTaken`) | TokenTable | invariant | C2 |
| `Prompt` | DomainCache | invariant | C3 |
| `NoMopInProcess`, `NoUaf`, `NoForeign`, `OwnDomain`, `Interned` | DomainCache | invariant | C4 |
| `TypeOK`, `IndInv` | both | invariants | — |

Every safety property is a conjunct of its model's `IndInv`.

## Fault model

| Fault | Modeled | How / why not |
|---|---|---|
| error return of a send | yes | `DSendDead`, `DSendNo`; a SESSION_END or CANCEL on a channel that is not in sync is lost |
| server crash / `kill -9`, restart | yes | `SCrash`, `SRestart` (tokens from 1) |
| broker crash / restart | yes | `BRestart` |
| reply timeout, a server that does not answer | yes | `Kill`, `Hang`; a database whose server listens and does not answer is given up (`lost`) and its sessions are outside `NoDrawTaken` until a dial reaches it (bound below) |
| capacity reject | yes | `DSendNo` |
| interrupt / query cancel | yes | `CnLook`, `CnSend` |
| STATUS probe | no | the lookup of a cancel without a port (`brd_status` → `brd_token_channel (NULL, 0)`), no interrupt; its session id check is the cancel's (`binding_is_named_by`) |
| thread creation failure | no | `handle_handoff` rejects (NO_RESOURCES) before anything is registered: `DSendNo` |
| no random bytes | no | `bd:tokens_draw` returns 0 and the dispatcher turns the client away before a HANDOFF (CAS_ER_FREE_SERVER), as when no slot is free: no state of the model changes; the server's `registry_new_token` refuses a DIRECT_CONNECT (NO_RESOURCES) |
| another broker's or a DIRECT_CONNECT's session on a server | yes | `OStart`, `OEnd` (`MaxOther`); the traced broker has no entry of them, the server's TOKEN_TAKEN keeps their tokens apart from its handoffs (`DTaken`) |
| OOM of the session's lists | not applicable | arrays of `client_session_context`; a node is the area allocation of every domain |
| lock timeout, latch, vacuum, checkpoint, HA apply, nested statement | not applicable | no lock, page or snapshot in the mapped code |
| session expiry | yes | `Expire` |
| spurious wakeup | not applicable | `brd_wait_for_slot` and `session_thread_run` wait with predicates |
| concurrent DDL (a class dropped) | no | a dropped class's MOP stays in its workspace until `ws_final`; the node is the session's |

Environment bounds: the broker's client ports of live sessions differ (one TCP peer per connection). The broker
draws a token at random from the values no entry of its table has (#673); the model lets it take any such value,
again at once after the session that had it ended.

## Mutants

| Mutant | cfg | Re-enables | Expected | Claim |
|---|---|---|---|---|
| `no_resync` | `TokenTable.mutant-no-resync` | a dial publishes the channel without the RESYNC (`channel_get_or_dial` skips it): its server's sessions are in no table | `NoDrawTaken` | C2 |
| `map_overwrite` | `TokenTable.mutant-map-overwrite` | a table keyed by the token alone (old code before `516d7d6be7`) | `SlotsMatch` | C1 |
| `end_any_db` | `TokenTable.mutant-end-any-db` | SESSION_END erases an entry with the token whatever channel admitted it (the planted patch takes another channel's entry when there is one: the order of equal keys in the table, newest first in libstdc++, would otherwise decide; #673) | `TableExact` | C1 |
| `drop_all` | `TokenTable.mutant-drop-all` | a channel's death drops every entry | `TableExact` | C1 |
| `cancel_first` | `TokenTable.mutant-cancel-first` | the first of several matching entries (old code before F3; `brd_status`'s accepted F5) | `NoAmbiguousPick` | C1 |
| `no_sid_check` | `TokenTable.mutant-no-sid-check` | the server interrupts by the token alone (the code before this change) | `CancelIsolation` | C1 |
| `no_taken_check` | `TokenTable.mutant-no-taken-check` | the server takes a HANDOFF's token one of its sessions (another broker's, a DIRECT_CONNECT's) has | `ServerUnique` | C5 |
| `no_port_check` | `TokenTable.mutant-no-port-check` | the port compared by the broker's lookup only (`c0c4d9214`) | `CancelIsolation` | C1 |
| `process_list` | `DomainCache.mutant-process-list`, `-uaf`, `-foreign`, `-wrong` | a MOP domain in `tp_Domains` (the code before this change) | `NoMopInProcess`, `NoUaf`, `NoForeign`, `OwnDomain` | C4 |
| `shared_lists` | `DomainCache.mutant-shared-lists` | develop's sub-client lists as they compile under SERVER_MODE (`CUB_THREAD_LOCAL` is empty there: one set of lists) | `OwnDomain` | C4 |
| `no_match` | `DomainCache.mutant-no-match` | the server's "no match for an object domain" in the session's lists | `Interned` | C4 |
| `free_before_ws` | `DomainCache.mutant-free-before-ws` | the lists freed before `ws_final` | `NoUaf` | C4 |
| `gc_teardown` | `DomainCache.mutant-gc-teardown` | the session left to `session_state_timeout` (old code before `dc0876dff7`) | `Prompt` | C3 |

`map_overwrite`, `end_any_db` and `cancel_first` need equal tokens of two databases in the table: since #673 (the
broker draws a token its table does not have) their cfgs run at MaxConn = 3, where a give-up, a draw and a
re-admission make them.

`cancel_first` alone leaves `CancelIsolation` standing: the server's session id check (`ad:binding_is_named_by`)
restores it for a session whose driver sends its id, so the refusal of an ambiguous lookup has its own property
(`NoAmbiguousPick`); for a driver below PROTOCOL_V13 the refusal is the only protection.

Removed (2026-12-13, #706, the principle "a mutant other code masks leaves the model"): `oom_fallback`, the process
lists taken when the session's lists cannot be allocated. The session's lists are arrays of its context, with no
allocation of their own (`src/object/object_domain.c:1920-1921`: `tp_Sub_client_domains` is
`csc_current ()->tp_domains`), so the fallback has no failure to follow; `ResolveOom` (a failed statement caches
nothing) stays.

## Witnesses

| cfg | Outcome reached |
|---|---|
| `TokenTable.witness-collide` | two databases' entries with one token (MaxConn = 3: a channel given up, a draw of a token its server's session kept, the next scan's re-admission) |
| `TokenTable.witness-refused` | an ambiguous cancel refused (MaxConn = 3, the same way) |
| `TokenTable.witness-taken` | a server refuses a HANDOFF's token as TOKEN_TAKEN (ND = 1, another broker's session) |
| `TokenTable.witness-hit` | a cancel interrupts a session |
| `TokenTable.witness-unsynced-collide` | after a broker restart a session of a server not yet re-synced and one of the other database hold one token (C2's excluded case) |
| `TokenTable.witness-given-up` | a server given up while it runs sessions |
| `DomainCache.witness-second-own` | a slot's second session has its own node |
| `DomainCache.witness-both` | two sessions each with a node of one class |
| `DomainCache.witness-kept-with-nodes` | a kept session keeps its nodes |
| `DomainCache.witness-xa-left` | a prepared transaction outlives its session |
| `DomainCache.witness-oid-node` | an OID-only node in the process lists |

## Dead expressions

The lines TLC never evaluated in the pass cfgs (`DomainCache`, `DomainCache.scale-3`, `TokenTable`,
`TokenTable.scale-sid2`, `TokenTable.two-brokers`).

| Expression | Why |
|---|---|
| `DomainCache.tla:120` (`THEN /\ wrongDom' = (wrongDom \/ \E n \in pm : n.a = maddr[s][c] /\ n `) | mutant-only step (`ResolveProc`: `process_list`): a MOP domain goes into the process lists |
| `DomainCache.tla:121` (`/\ UNCHANGED pm`) | mutant-only step (`ResolveProc`: `process_list`): a MOP domain goes into the process lists |
| `DomainCache.tla:122` (`ELSE pm' = pm \cup {PNode(s, c)} /\ UNCHANGED wrongDom`) | mutant-only step (`ResolveProc`: `process_list`): a MOP domain goes into the process lists |
| `DomainCache.tla:123` (`/\ UNCHANGED <<st, ws, inc, tran, maddr, sl, srefs, sfreed, po, uaf, f`) | mutant-only step (`ResolveProc`: `process_list`): a MOP domain goes into the process lists |
| `DomainCache.tla:185` (`/\ sl' = [sl EXCEPT ![s] = ZeroC] /\ sfreed' = [sfreed EXCEPT ![s] = T`) | mutant-only step (`FreeListsEarly`: `free_before_ws`) |
| `DomainCache.tla:186` (`/\ UNCHANGED <<st, ws, inc, tran, maddr, srefs, pm, po, uaf, foreign, `) | mutant-only step (`FreeListsEarly`: `free_before_ws`) |
| `DomainCache.tla:191` (`/\ st' = [st EXCEPT ![s] = "free"]`) | mutant-only step (`EndLeave`: `gc_teardown`) |
| `DomainCache.tla:192` (`/\ UNCHANGED <<ws, inc, tran, maddr, sl, srefs, sfreed, pm, po, uaf, f`) | mutant-only step (`EndLeave`: `gc_teardown`) |
| `DomainCache.tla:196` (`/\ ws' = [ws EXCEPT ![s] = "none"] /\ maddr' = [maddr EXCEPT ![s] = Ze`) | mutant-only step (`Gc`: `gc_teardown`) |
| `DomainCache.tla:197` (`/\ srefs' = [srefs EXCEPT ![s] = {}] /\ tran' = [tran EXCEPT ![s] = "n`) | mutant-only step (`Gc`: `gc_teardown`) |
| `DomainCache.tla:198` (`/\ UNCHANGED <<st, inc, sfreed, pm, po, uaf, foreign, wrongDom, reused`) | mutant-only step (`Gc`: `gc_teardown`) |
| `TokenTable.tla:146` (`/\ IF Mutant = "no_resync" THEN UNCHANGED <<tb, slots>>`) | mutant-only branch (`no_resync`, `mutant-no-resync`) |
| `TokenTable.tla:245` (`THEN \/ \E f \in D : tb[f][t] # 0 /\ tb' = [tb EXCEPT ![f][t] = 0] /\ `) | mutant-only branch of `SEnd` (`end_any_db`) |
| `TokenTable.tla:246` (`\/ (\A f \in D : tb[f][t] = 0) /\ UNCHANGED tb /\ UNCHANGED slots`) | mutant-only branch of `SEnd` (`end_any_db`) |
| `TokenTable.tla:248` (`ELSE UNCHANGED tb /\ UNCHANGED slots`) | unreachable by `TableExact`: `SEnd` needs a live session (`sport[e][t] # 0`) and an in-sync channel's table is its server's sessions (`tb[e] = sport[e]`), so the entry is there. The code keeps the branch as `bd:tokens_end`'s fall-through (the "token unknown" debug line); dead at `scale-sid2` and `two-brokers` too |
| `TokenTable.tla:220` (`/\ taken' = TRUE`) | `DTaken` needs a session of another broker or of a DIRECT_CONNECT (`oth`): none at `MaxOther = 0` (`TokenTable`, `scale-sid2`); reached in `two-brokers` and `witness-taken` |
| `TokenTable.tla:221` (`/\ UNCHANGED <<srv, chn, tb, slots, lost, dsp, can, wrongCancel, drawT`) | as line 220 |
| `TokenTable.tla:278` (`/\ oth' = [oth EXCEPT ![e][t] = TRUE] /\ nother' = nother + 1`) | `OStart`: `MaxOther = 0` in `TokenTable` and `scale-sid2`; reached in `two-brokers`, `witness-taken`, `mutant-no-taken-check` |
| `TokenTable.tla:279` (`/\ dupReg' = (dupReg \/ sport[e][t] # 0)`) | as line 278 |
| `TokenTable.tla:280` (`/\ UNCHANGED <<sport, ssid, up, ans, sinc, chn, tb, slots, lost, dsp, `) | as line 278 |
| `TokenTable.tla:285` (`/\ oth' = [oth EXCEPT ![e][t] = FALSE]`) | `OEnd`: as line 278 |
| `TokenTable.tla:286` (`/\ UNCHANGED <<sport, ssid, up, ans, sinc, chn, tb, slots, lost, dsp, `) | as line 285 |
| `TokenTable.tla:323` (`/\ refused' = TRUE`) | the refusal of an ambiguous cancel: at `MaxConn = 2` the broker's draws leave no token twice in its table (a refusal needs a give-up, a draw and a re-admission); reached in `witness-refused` (`MaxConn = 3`) |
| `TokenTable.tla:324` (`/\ UNCHANGED can /\ UNCHANGED ambPick`) | as line 323 |

## Bounds

- TokenTable main: ND = 2, NT = 2, NP = 2, NSid = 1, MaxConn = 2, one crash, broker restart, kill,
  hang and cancel, MaxOther = 0; scale `scale-sid2`: NSid = 2; `two-brokers` (one server behind two brokers and its
  DIRECT_CONNECTs): ND = 1, MaxOther = 2, the same faults. At MaxConn = 2 no cancel is refused as ambiguous (a
  refusal needs a give-up, a draw and a re-admission: MaxConn = 3, `witness-refused`). Apalache checks `IndInv` for every value of the
  integer constants at `CInit`'s role-set sizes.
- DomainCache main: NS = 2, NC = 2, NA = 2, MaxInc = 2; scale: NS = 3, NA = 3.
- Not in `NoDrawTaken`: the sessions of a server the broker has no channel to, dialed to that server process — after
  the broker started, or the server's channel died or was given up (`lost`), until a connection of its own database
  (or the receiver's dial when no channel at all is live, or broker_changer / reset / status) dials it again (#675).
- Two lanes at once (#675): the model has one dispatcher. Two lanes' draws are disjoint (`drawing`, under
  `tokens_mutex`, holds a drawn token until its HANDOFF is answered), each lane's dial and handoff touch only its own
  database's entries and channel, and another lane's dial is an `XDial` step here; the trace runs hand off one
  connection at a time (`events_token.py` refuses two jobs at once).
- A request without a port from a driver that sends no session id (below PROTOCOL_V13) names its session by
  the token and the client address alone, as it did a CAS by its pid.

## Trace validation

Instrumented build of `294a73c1a` plus the thread-entry fix of `16916de659` (`fold-v2/b4/instrument.py`, diff
`fold-v2/b4/trace/instrumented.diff`: it adds lines, and rewrites three for the knobs below — the
dispatcher's `resync_pending` test, `tp_is_sub_client` and the process-list assert of `tp_domain_cache`), install `~/optdebug/CUBRID-cas-fold-v2-tla4` (libcubrid
`0ee03e97ceaf…`), runs by `fold-v2/b4/trace/run.sh <name> <scenario>` (`B4Jdbc.java`, `B4Cancel.java`,
`forge_cancel.py`), converted by `fold-v2/b4/events_token.py` and `events_domain.py`, cfgs by
`fold-v2/b4/trace/mk.py`. The develop merge `09ac1b3ae` is not in the instrumented tree: it touches no mapped file.

#673 (2026-12-14, the broker draws the token) recorded the token runs again: the token parts of the diff above
(`broker_direct.cpp`, `adoption.cpp`, `tla_trace.h`) on the #673 head, with a broker name on the server's `SAck`,
`SLogin` and `SFin`, a `DTaken` line at the broker's redraw, the trace of one broker only (`CUBRID_TLA_B4_BROKER`),
`CUBRID_TLA_B4_TOKEN_SEQ` (every broker draws 1, 2, 3 ...: two brokers collide on one server) and `CUBRID_TLA_B4_NO_SCAN`
also turning off `no_server_admits`' dial (the dispatcher before B4 dialed the job's database only); install
`~/optdebug/CUBRID-cas-fold-v2-673-tla`, runs by `fold-v2/r673/trace/run.sh <name> <scenario>`, converted by
`fold-v2/r673/events_token.py` (a real token keeps one model token while a live session has it, whatever its
database; a new one is the lowest model token no live session and no entry of the broker's table has; another
broker's or a DIRECT_CONNECT's session is `OStart`/`OEnd`; a dial outside a job is the next scan's dial), cfgs by
`fold-v2/r673/trace/mk.py`, the instrumentation `fold-v2/r673/trace/instrumented.diff` (on `0a58908f34`). `brokers`: broker R673O's two sessions and a thin csql's on one server, then R673T draws
the two tokens they have (`DTaken` twice) and a third; reject `taken-as-ok`: the handoff after the TOKEN_TAKEN logged
with the token another session has.

#675 (2026-12-15, a lane per database, no scan) recorded the token runs again on `e4090f09fe` with the instrumentation
`tools/fold-v2/harness/r675/trace/instrumented.diff` (the token lines of the #673 diff ported, a thread id on every
broker line), install `~/optdebug/CUBRID-cas-fold-v2-675-tla`, runs by `tools/fold-v2/harness/r675/trace/run.sh <name>
<scenario>` (multi, restart, faults, brokers, nosid), converted by `tools/fold-v2/harness/r675/events_token.py` (a dial
on a thread that is not the job's lane is `XDial`; two jobs at once are refused: the runs hand off one connection at a
time), cfgs by `tools/fold-v2/harness/r675/trace/mk.py`. Reject `survivor-uncounted`: the dial that re-syncs the
survivor's server after the restart dropped. The `noscan` run and its cfgs are gone with the scan.

Knobs that restore the behavior before this change (to record the holes, not the code under test):
`CUBRID_TLA_B4_NO_SCAN` (the dispatcher never asks the other servers again; gone with the scan in #675),
`CUBRID_TLA_B4_NO_SID` (a cancel is
not asked for its session id), `CUBRID_TLA_B4_OLD_DOMAIN` (a domain that holds a MOP goes to the process lists).
The run script's own lines (`XHang`, `XUnhang`, `XCrash`) mark the SIGSTOP, SIGCONT and `kill -9` it sends.

Renaming in the converters: a session's token (a thread id in the runs recorded before #673, a drawn value after) becomes the lowest model token no live session of any
server has, a client port the lowest free model port; a session id is 0 (a driver asked for none) or 1, a
request's 0 (none), 1 (the session's) or 2 (another). A client context holds the lowest free slot from its login
to the release of its lists; a class is numbered by its OID in order of appearance; a MOP's address is the lowest
model address no live MOP and no other node holds. Lines of contexts that never logged in, and `FindOid` of
classes no session resolved with a MOP, are dropped. A `Retire` of a kept context is the model's `Expire`. There is
no hidden step.

| Run | Model | Covers |
|---|---|---|
| `multi` | TokenTable | two databases, equal tokens in both tables; `DStart`, `XDial` (before #675 `DScan`, `DScanEnd`), `DDial`, `DWait`, `DSendOk`, `SEnd`; `CnLook`, `CnSend`: a cancel that interrupts its session, a cancel with another session id and a cancel without one that interrupt none |
| `restart` | TokenTable | `BRestart` with a session of the other database open: the receiver's dial (before #675 the scan) re-admits it and the next client waits for its slot (MAX = 1) |
| `faults` | TokenTable | `Hang` (SIGSTOP: a dial without an answer), `Kill`, `RDie`, `SCrash` (`kill -9`), `SRestart`, `DSendNo`, the scans after each |
| `sessions` | DomainCache | `Begin`, `Mop`, `ResolveSess` (insert and found), `FindOid`, `EndRollback`, `WsFinal`, `FreeLists` of two sessions at once; `Yield`, `Resume` |
| `kept-expire` (scenario `expire`) | DomainCache | `Expire`: a kept session whose client stays silent 150 s (`session_state_timeout` = 60) is retired by the session-state daemon, `WsFinal` before `FreeLists` on that thread |
| `nosid` (knob) | TokenTable | accepted only as `Mutant = "no_sid_check"`, ending with `wrongCancel` |
| `olddomain` (knob) | DomainCache | accepted only as `Mutant = "process_list"`, ending with `uaf` (`ResolveProc`; 2 `FindOid` walks read a node of an ended workspace) |

Rejected runs: `nosid-as-correct`, `olddomain-as-correct` (the knob runs under
`Mutant = "none"`), `survivor-uncounted` (the dial that re-syncs the survivor's database dropped), `end-other-db` (a
SESSION_END of one database logged as the other's), `wrong-sid-hit` (a cancel with another session id logged as
an interrupt), `lists-before-ws` (the lists freed before the workspace), `second-node` (a resolve of a cached
domain logged as an insert).

Not reached by a run: `DGiveUp` (the admission budget of a waiting client runs out) and `DSendDead` (a HANDOFF
written to a server that died after its dial) of TokenTable — both leave the table and the count as they are, or
take `RDie`'s drop, which `faults` records; `Tran` with a prepared transaction (`xa`: no XA driver in the smoke)
and `ResolveOom` (the code has no such path, map row) of DomainCache. The HANDOFF rejection by `max_clients` and
the SSL client path of B4 are in no smoke either.

## Counterexamples (correct variant) and their classification

1. *Surviving mutant: `cancel_first` under `CancelIsolation`.* 1.7e7 states without a violation: the server's
   session id check stops the wrong interrupt. Classified as a missing property, not a hole: `NoAmbiguousPick`
   was added and the mutant violates it (`## Mutants`).
2. *Unreachable witness: `held-by-other`* (a job waiting for a slot only other databases' sessions hold) left the
   model with the broker's slot count (#672).

## Findings

| # | Hole | Model | Fix | Runtime |
|---|---|---|---|---|
| H1 | After a broker restart (or a channel's death) the dispatcher dials only the job's database: the sessions another database's server still runs for this broker are in no table, and a client is admitted over `MAX_NUM_APPL_SERVER` | `TokenTable.mutant-no-scan` (`NoOverCap`) | `resync_pending` + `dial_listening_servers` before the slot wait | pre-change build (`f9e3e6637`, release libcubrid `ad7557d6d3b5…`), MAX = 1, a session of `foldv2b` open over a broker restart: the connect to `foldv2s0` waited 0 s and two sessions ran; after the change it waited 11 s (smoke case 2). The instrumented build with `CUBRID_TLA_B4_NO_SCAN=1` gives the same run (`traces/token-noscan.log`), accepted only as `Mutant = "no_scan"` and ending with `overCap` |
| H2 | A domain that holds a class MOP is cached in the process lists: the node outlives the session's workspace, a later lookup of any thread reads the freed MOP (`WS_OID (dom->class_mop)`), and a session whose MOP gets the freed address is handed the dead node | `DomainCache.mutant-process-list*` | the session's lists (develop's sub-client lists under SERVER_MODE, owned by `client_session_context`) | no crash and no wrong answer in 6 sessions on the pre-change build (the freed MOP is read, not written); shown structurally: the instrumented build with `CUBRID_TLA_B4_OLD_DOMAIN=1` logs the process-list insert of a session's MOP node and, after that session's `ws_final`, `tp_domain_find_object` walks reading it (`traces/domain-olddomain.log`, `walked_dead` in `## Trace validation`) |
| H4 | A token is reused (a thread id, before #673; a value drawn again, after): between the broker's lookup (which compares the request's port) and the server's interrupt the session may end and another session of that server get the token; the server interrupted whatever session had the token | `TokenTable.mutant-no-port-check` (`CancelIsolation`), found when the model's tokens were made reusable to fit the recorded runs | the request's port goes to the server (`session_ref_body.client_port`) and `binding_is_named_by` compares it under the binding's mutex | not reproduced: it needs a thread id reused within the cancel's round trip. The same window exists on develop between `broker.c`'s port check and `kill (pid)` |
| H3 | The fold dropped the session id of a QC/X1 cancel and of an ST probe (develop CBRD-27389 checks it in `broker.c` for a CAS): any client of the same address interrupts a session by its token | `TokenTable.mutant-no-sid-check` (`CancelIsolation`) | `session_ref_body` carries the id to the server, `ad:binding_is_named_by` | instrumented build with `CUBRID_TLA_B4_NO_SID=1`: a hand-written cancel with another session id interrupts the statement (`traces/token-nosid.log`, accepted only as the mutant); without the knob the statement runs to its end (smoke case 5) |

#675 (2026-12-15): the scan that fixed H1 is gone. Every dial of a database's server, the receiver's
(`no_server_admits`, one thread per listening database) and the lane's, sends its RESYNC, and a server not yet
re-synced is no longer in C2 (`InSync`); `TokenTable.mutant-no-resync` (`NoDrawTaken`) is H1's mutant now, the slot
cap having left the model with #672. The runtime row above is the pre-change build's and stands.

Not model findings, found by the port's smoke: a broker's rejection after the header's ack was a bare code a
cleartext driver read as a length (JDBC -21112; now the connect reply's frame, -677 for a server that is down);
the 16 MiB request bound refused a 20 MiB bound string (-21003; now 1 GiB); and the B3 refusal code is not one a
JDBC driver goes to its next altHost on (ticket
[세션 수립 거절 응답](https://github.com/xmilex-git/workspace/issues/650)).

Found by the gate of the last head (2026-11-26, optdebug `bccacd98ccff`, login smoke case 2): a fold session's
thread gave its thread entry back to the manager with the session's `private_lru_index` and
`m_is_private_lru_enabled` on it (`ds:driver_session_run`'s `retire`; the code is B1a's). A request worker that
claimed the entry and served a connection without a session failed `assert (thread_ref.private_lru_index == -1)`
(`server_support.c` `css_server_task::execute`); the core shows the worker's entry with index 53 and
`session_p = NULL`. Outside both models (no claim reads a thread entry). Fixed in `16916de659`; the run that
shows it is the tooling scratch `fold-v2/b4/smoke/repro_entry.sh` (40 CS clients so every request-worker core
stops, 8 fold sessions end, a CS client connects): the assert in round 2 before, 3 rounds on both builds and
under the memory check after.

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

Engine fork, `unit_tests/tla_paths/` (cubrid-unit-test `TLA-PATHS.md`; [#706](https://github.com/xmilex-git/workspace/issues/706)).
The path files are `CBRD-27430-B4/<cfg>.path`, the planted defects `CBRD-27430-B4/mutants/<Mutant>.patch`.

### TokenTable

`test_token_table_paths.cpp` runs the broker's code (`broker_direct.cpp`, compiled into the test) in the test's
process, in front of two databases whose servers are stubs of the test on each database's adoption socket (`tt<d>`):
a stub answers HELLO, RESYNC (its live sessions), HANDOFF (with the token the broker drew, which is the path's t:
`bridge_brd_token_source`; TOKEN_TAKEN when a session of the stub or of another broker has it, by the server's own
check `bridge_adoption_token_taken`) and CANCEL (with the server's own check, `bridge_adoption_names`), and sends
SESSION_END when the path ends a session; `OStart`/`OEnd` give the stub a session of another broker. `dp`, the
dispatch thread, runs `brd_dispatch_job` of a job the test queued: `brd.disp.start`, `tok.disp.flagged` (`DStart`,
after the re-sync flag is read and cleared), `tok.scan.done` (the last `DScan`: the scan of every adoption socket),
`brd.disp.channel` (`DDial`), `brd.disp.admitted` (`DWait`), `brd.disp.taken` (`DTaken`: the draw again after
TOKEN_TAKEN) and its return (`DSendOk`, `DSendNo`, `DSendDead`, `DGiveUp`). `cx`, the cancel helper, runs `brd_cancel`: `brd.cancel.looked`, `tok.cancel.found` (`CnLook`) and its
return (`CnSend`). The environment: `SEnd`, `SCrash` (the stub stops listening), `SRestart`, `Hang` (a new
connection's HELLO gets no answer, `chan.reply.expired`), `RDie`, `Kill` (`bridge_brd_kill`), `BRestart`
(`bridge_brd_restart`). Database d is the stub `tt<d>`, port p the client port 41000 + p. Compared after every step,
once the broker's readers applied what the step sent: the token table (`tb`, `bridge_brd_table`, database-major),
`slots_used`, the re-sync flag, the live channels (`bridge_brd_live`), the cancels the servers got and whether one
interrupted a session (`hit`).

Items: the 7 witnesses (`witness-taken` since #673), `TokenTableTrace.witness-trace-multi`, `-faults`, `-restart`,
`-brokers`, the 8 mutant paths (`no-taken-check` since #673: left at its `DSendOk`, the stub's TOKEN_TAKEN sends the
dispatch to `brd.disp.taken`; each other one left on
the build without a patch: `cancel-first` at its `CnLook`, the lookup finds no single entry; `drop-all` at its
`Kill`, `end-any-db` at its `SEnd` and `map-overwrite` at its `DSendOk`, by the table; `no-port-check` and
`no-sid-check` at their `CnSend`, no interrupt; `no-scan` at its `DStart`, the re-sync flag), the rejects
`reject-end-other-db` (`--flip e=2` of event 16: left at its step 17 `SEnd`, the entry of database 1 stays),
`reject-survivor-uncounted` (event 2 `DScan` dropped: left at its `DScanEnd`, the code's scan asked 2 servers),
`reject-wrong-sid-hit` (`--flip hit=1` of event 26: left at its `CnSend`, no interrupt), `reject-noscan-as-correct`
(left at step 2 `DStart`) and `reject-nosid-as-correct` (left at its `CnSend`), `reject-taken-as-ok` (#673: the handoff after a TOKEN_TAKEN with
the token another session has, `ev_t`: left at its `DSendOk`, the stub refuses it again), each with its `_mc` twin.
#673 made the paths again from its runs (2026-12-14) and the test creates its databases directory's parent (an item
run alone in a fresh unit install failed at `brd_init`). No item:
`TokenTableTrace.witness-trace-noscan-mutant` and `-nosid-mutant`, recorded runs of planted builds, which check the
mutants' model.

`mutant-paths` (2026-12-13, engine `wip/706` at `f69d38cf79`): `RESULT: OK`, 7 of 7 killed, each by following its
mutant path to the end.
`mutant-paths` (2026-12-14, #673, engine `wip/673` at `0a58908f34`): `RESULT: OK`, 8 of 8 killed (`end_any_db`'s patch
now takes another channel's entry, see Mutants). The #673 head changed the code eight patches of other specs touch;
they were made again on it (`CBRD-27430-B2` `ack_before_reply`, `no_latest`; `CBRD-27430-B5` `leak_num_conn`,
`no_stop_recheck`, `old_transfer_before_reg`; `CBRD-27430-remote` `double_close`, `leak_seat`, `no_stop_recheck`) and
proven there: SslAck 3/3, ConfigPush 7/7, MasterAdopt 6/6 killed; DirectConnectFd 3 of 5, `no_stop_recheck` and
`old_transfer_before_reg` survive, and survive the same way on the base `95e1b44083` with their old patches (the
stop's wait for finishers does not reach `adopt.stop.finished` at step 10): not of #673.

#675 (2026-12-15, engine `wip/cas-fold-v2-675`): no scan and no re-sync flag. `DStart` ends at `brd.disp.start`;
`XDial` (a dial that is not the job's lane: the receiver's) runs `bridge_brd_dial` on an actor `xd` of its own; the
re-sync flag is no longer compared; `OStart` is refused by the stub when one of its sessions has the token (the
server's own check, which `no_taken_check` removes in the model). Items: the 7 witnesses (`witness-unsynced-collide`
in place of `witness-scan-synced`), the trace witnesses `multi`, `faults`, `restart`, `brokers`, the 8 mutant paths
(`no-resync` in place of `no-scan`) and the rejects `end-other-db` (`--flip e=2` of event 17), `survivor-uncounted`
(event 7 `XDial` dropped), `wrong-sid-hit` (`--flip hit=1` of event 25), `taken-as-ok` (event 11), `nosid-as-correct`,
each with its `_mc` twin: 46 items pass. `mutant-paths` (engine `2917335825`): 8 of 8 killed (`no_resync.patch`
deletes the RESYNC request of a dial). The patches of other specs the #675 code moved were made again on it
(`CBRD-27430-admission` `any_refuse`, `no_dial`; `CBRD-27430-B2` `snap_unlocked`, `ack_before_reply`;
`CBRD-27430-B1a` `no_pin`) and proven there (see `## Result`).

### DomainCache

`test_domain_cache_paths.cpp` boots the server in the test's process on a database of its own (`dcpdb`) and makes
each session of the model a real session of that server, `s<slot>_<n>` (the n-th session of a slot): a thin csql's
direct session (DIRECT_CONNECT on the adoption socket), or, for a session that yields later in the path, a session
the test hands over as the slot's broker (`dcb<slot>`, a channel of its own, so a YIELD_TRY takes only that slot's
session) with KEEP_CONNECTION=AUTO. Class c is the table `dc<c>`, made before the path by a session that ends. The
session's thread runs `driver_session_run`; `Mop` (`db_find_class`), `ResolveSess` (`tp_domain_cache` of an object
domain of the MOP) and the reads of its context and transaction run on that thread while it is parked at
`cancel.req.begun` in a request of the test. `Tran`: a csql insert (active), a csql rollback (none), an insert and
the XA prepare request (xa; the test ends the prepared transaction after the path). `EndRollback`: the tool leaves,
the thread goes to `drv.sess.conn_freed`; `WsFinal` and `FreeLists`: `csc_teardown`'s `dc.ws.final` and
`dc.lists.freed`. `Yield`: YIELD_TRY on the slot's channel, the thread to `drv.sess.conn_freed` and its end, the
context kept; `Resume`: a HANDOFF that presents the driver session the connect reply gave, checked to run in the
context it kept; `Expire`: after `session_state_timeout` (1 s in the test) the thread `x` runs
`bridge_session_remove_expired_sessions` and parks at the teardown's sites. `FindOid`: thread `w`, with no session,
`tp_domain_find_object` by the class OID (and the OID-only domain cached when there is none). Compared after every
step: each session's nodes of each class (`sl`, `bridge_tp_session_nodes`), the process lists' nodes that hold a MOP of a test class
(`pm`, `bridge_tp_process_mop_nodes`, matched by the class OID the domain copied, never through the MOP, which may be
freed; a login's system-class domains are not the model's) and the OID-only nodes (`po`, `bridge_tp_process_oid_node`), the slot's state
(`st`) and transaction (`tran`, from its TDES). Lists that no session owns (`bridge_tp_unowned_nodes`, none in the
server) are compared as slot 1's when it has no live session.

Items: the 5 witnesses, `DomainCacheTrace.witness-trace-sessions`, `DomainCacheTrace.witness-trace-kept-expire`, 7
mutant paths (on their planted builds `free-before-ws` aborts in `area_free` when `ws_final` frees a class's domain
the early free already freed, `process-list-foreign` and `-uaf` assert in `tp_domain_find_object` when a thread with
no session reads a MOP node: each the mutant's own violation, at its step), `DomainCacheTrace.reject-lists-before-ws` (event 66 `FreeLists` moved: left at its step 68, the
thread goes to `dc.ws.final` first), `DomainCacheTrace.reject-second-node` (`--flip ins=1` of event 8: left at its
step 9, the code finds its node), `DomainCacheTrace.reject-olddomain-as-correct` (the planted run as the correct
code's: left at step 4 `ResolveProc`, no MOP node in the process lists), each with its `_mc` twin. No item:
`DomainCacheTrace.witness-trace-olddomain-mutant`, a recorded run of the planted build, which checks the mutant's
model; `DomainCache.mutant-process-list-wrong`, whose step 8 gives a live session's MOP the address of a MOP another
session's `ws_final` freed. A MOP is a `malloc` block (`work_space.c:343`, freed at `:435`) and the two sessions run
on different threads: the address is the allocator's choice, which the test could only force by writing freed
memory (in `witness-trace-sessions` 32 MOPs, no address twice). Probed once on a planted build instead (2026-12-13,
optdebug unit build of the tree committed as `8ddd8114b7`): a probe plant in `ws_free_mop`/`ws_make_mop` keeps a freed MOP's
memory and gives it to the next MOP of its OID, as an allocator may (tooling scratch
`ws-706/probe-process-list-wrong-reuse.patch`). With `process_list` and the probe plant the code follows the path to
the end (the session is handed the dead session's node; log `ws-706/probe-wrong.log`, 13 reuses); with the probe
plant alone it leaves the path at step 5 `ResolveProc`, no MOP node in the process lists (`ws-706/probe-wrong-fixed.log`,
12 reuses). `process_list` itself is killed by `mutant-process-list`, `-foreign` and `-uaf`.

`mutant-paths` (2026-12-13, engine `wip/706` at `8ddd8114b7`): `RESULT: OK`, 7 of 7 killed: `process-list`,
`no-match`, `shared-lists` and `gc-teardown` by following their paths to the end, `free-before-ws`,
`process-list-foreign` and `process-list-uaf` by the fault of the planted build at the mutant's step.

## Result

2026-12-15, after #675 (no scan: `XDial`, C2 narrowed to `InSync` servers, `no_resync`, `witness-unsynced-collide`),
`tools/tla/tla-check docs/tla/CBRD-27430-B4`, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-B4-20261215-125801-988568`:
49 of 50 cfgs PASS, `TokenTable.scale-sid2` stopped at its 3600 s timeout (the host's load; the same spec and cfg
passed in 2383 s, 217,173,150 / 50,813,748 states, depth 23, in run `CBRD-27430-B4-20261215-112850-547511`). Its
timeout is now 7200 s and `--only 'TokenTable.scale-sid2'` ran again: PASS, 217,173,150 / 50,813,748 states, depth 23, 2970 s, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-B4-20261215-145507-2103369` (0 failed). `TokenTable` 100,697,446 / 24,134,060
states, depth 24 (1380 s); `two-brokers` 10,974,044 / 2,510,051, depth 24; `DomainCache` 686,113 / 73,476, depth 27;
`DomainCache.scale-3` 331,355,773 / 24,866,244, depth 39; 16 mutants and 11 witnesses as expected; 8 trace witnesses
accepted (the 4 TokenTable runs recorded again on the #675 build, see Trace validation) and 8 rejects refused; both
Apalache cfgs pass (14 s, 7 s). TLAPS 요청 없음. sha256: `TokenTable.tla` d38476428b55…, `TokenTableTrace.tla`
16aeeb1a39ea…, `TokenTableTraceData.tla` 6932d6ff9a1b…, `DomainCache.tla` 405ade3b35ee…; engine `2917335825` (fork
`cas-fold-v2`), trace build `e4090f09fe` + `tools/fold-v2/harness/r675/trace/instrumented.diff`.

2026-12-14, after #672 (`drawTaken`/`NoDrawTaken`; the broker's slot count left the model with the broker's cap),
`tools/tla/tla-check docs/tla/CBRD-27430-B4`: **`RESULT: OK`**, 51 cfgs PASS, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-B4-20261214-230509-3446110`: `TokenTable` 16,098,090 / 56,796,222 states,
depth 24 (690 s); `scale-sid2` 32,496,442 / 119,593,670, depth 24 (1383 s); `two-brokers` 3,023,226 / 12,130,419,
depth 26; `DomainCache` 73,476 / 686,113, depth 27; the Apalache cfgs of both (19 s, 7 s). TLAPS 요청 없음.

2026-11-26, `tools/tla/tla-check --workers 8 docs/tla/CBRD-27430-B4`: **`RESULT: OK`**, 49 cfgs PASS, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-B4-20261126-172000-2499279` (copy of the verdicts: tooling scratch
`fold-v2/b4/tla-check-record.out`). The Trace validation and Result sections were written after the run; the spec
and cfg files are the run's.

| cfg | Verdict | States (generated / distinct) | Depth |
|---|---|---|---|
| `TokenTable` (the claims' invariants + `IndInv`) | pass | 59,862,886 / 16,826,882 | 24 |
| `TokenTable.scale-sid2` (NSid = 2) | pass | 127,970,078 / 34,412,058 | 24 |
| `DomainCache` (the claims' invariants + `IndInv`) | pass | 686,113 / 73,476 | 27 |
| `DomainCache.scale-3` (NS = 3, NA = 3) | pass | 331,355,773 / 24,866,244 | 39 |
| 16 mutant cfgs (7 TokenTable, 9 DomainCache) | each the expected violation | 73 … 2,182,656 generated | 6 … 15 |
| 11 witness cfgs (6 TokenTable, 5 DomainCache) | each reached | 62 … 264,467 generated | 5 … 13 |
| `TokenTable.apalache-indinv`, `DomainCache.apalache-indinv` | pass: `IndInv /\ Next => IndInv'` | Apalache, 10 s and 9 s | — |
| 5 `witness-trace-*` cfgs of the correct build (`multi`, `restart`, `faults`; `sessions`, `kept-expire`) | accepted (the whole run consumed) | 18 … 237 states | = events + 1 |
| 3 `witness-trace-*-mutant` cfgs (`noscan`, `nosid`; `olddomain`) | accepted as the mutant, ending in its violation | 12 … 40 states | — |
| 8 `reject-*` cfgs | refused | 1 … 66 states | — |

The pass cfgs of `DomainCache` carry `uncovered-ok` lines for its four mutant-only actions (`ResolveProc`,
`FreeListsEarly`, `EndLeave`, `Gc`).

TLAPS: not requested. Engine: `cas-fold-v2` `16916de659` (optdebug libcubrid `bcf4b0adaa30…`, release
`fd6b23dbe002…`); the traces were recorded on an optdebug build of `294a73c1a` plus the instrumentation and the
`16916de659` fix (libcubrid `0ee03e97ceaf…`). Not reached at runtime: `DGiveUp`, `DSendDead`, a prepared (XA)
transaction left by a session's end, the HANDOFF rejection by `max_clients`, the SSL client path. H4 (a thread id
reused within a cancel's round trip) has a model counterexample and no runtime reproduction.

2026-12-13 (#706, after `oom_fallback` left the model and the dead-expression lines were re-grounded):
`tools/tla/tla-check docs/tla/CBRD-27430-B4`, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-B4-20261213-104527-3261448`:
48 cfgs, every TokenTable cfg (26) PASS, the DomainCache cfgs PASS except `DomainCache` and `DomainCache.scale-3`,
which failed only on MAP.md's dead-expression lines (one line off after the removed comment); with the lines
re-grounded, `tools/tla/tla-check --only 'DomainCache*' docs/tla/CBRD-27430-B4`: **0 failed**, 22 cfgs PASS, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-B4-20261213-113830-3620338` (`DomainCache` 686,113 / 73,476 states, depth
27; `DomainCache.scale-3` 331,355,773 / 24,866,244, depth 39). Together: **`RESULT: OK`**, 48 cfgs.
Of the steps not reached at runtime above, the path tests (`## Path tests`) now reach a prepared (XA) transaction
left by a session's end (`DomainCache.witness-xa-left`, through the XA prepare request of a real session); no path
has `DGiveUp` or `DSendDead`.

2026-12-14 (#673, the broker draws the token; TokenTable, TokenTableTrace and their cfgs changed, DomainCache not):
`tools/tla/tla-check --only 'TokenTable*' docs/tla/CBRD-27430-B4`, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-B4-20261214-174903-1342516`: 31 cfgs, 30 PASS; `TokenTable` failed only as
vacuous (`DTaken`, `OStart`, `OEnd` never fire at MaxOther = 0) before its `uncovered-ok` lines, and passed alone after
them, `tools/tla/tla-check --only 'TokenTable' docs/tla/CBRD-27430-B4`, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-B4-20261214-182945-1663599`: **0 failed**. With the DomainCache record of
2026-12-13 above: **`RESULT: OK`**.

| cfg | Verdict | States (generated / distinct) | Depth |
|---|---|---|---|
| `TokenTable` | pass | 56,796,222 / 16,098,090 | 24 |
| `TokenTable.scale-sid2` | pass | 119,593,670 / 32,496,442 | 24 |
| `TokenTable.two-brokers` (one server, this broker and another broker's or DIRECT_CONNECT sessions, MaxOther = 2) | pass | 12,130,419 / 3,023,226 | 26 |
| 8 mutant cfgs (`no-taken-check` new; `cancel-first`, `end-any-db`, `map-overwrite` at MaxConn = 3) | each the expected violation | 246 … 16,845,429 generated | 9 … 17 |
| 7 witness cfgs (`taken` new; `collide`, `refused` at MaxConn = 3) | each reached | 315 … 9,961,569 generated | 9 … 17 |
| `TokenTable.apalache-indinv` | pass: `IndInv /\ Next => IndInv'` | Apalache, 12 s | — |
| 4 `witness-trace-*` cfgs of the correct build (`multi`, `restart`, `faults`, `brokers`) | accepted (the whole run consumed) | 18 … 49 states | = events + 1 |
| 2 `witness-trace-*-mutant` cfgs (`noscan`, `nosid`) | accepted as the mutant, ending in its violation | 12, 28 states | — |
| 6 `reject-*` cfgs (`taken-as-ok` new) | refused | 1 … 26 states | — |

Landed on fork `cas-fold-v2` as `29d7f767cc` (the commit `0a58908f34` rebased on `abf14f4876`, which changes no mapped file; optdebug libcubrid `732f9785713e…`, release `0487a41589d4…`). Spec sha256: `TokenTable.tla` 826deeb1a62a893b…, `TokenTableTrace.tla` db4bc707820fa912…, `TokenTableTraceData.tla`
75da1c552feea468…. TLAPS: not requested. The traces were recorded on the #673 head plus the token instrumentation
(install `~/optdebug/CUBRID-cas-fold-v2-673-tla`; see Trace validation). Comparison runs of the two options of #673 Q1'
(the server draws / the broker draws; claims' invariants only; run dirs `.git_ignored_dir/scratch/tla/server-20261214-163535-817366`, `broker-20261214-163533-816990`, `broker3-20261214-164404-906892`): with the server
drawing, a refusal is reached with no fault (`refused-nofault`, depth 13); with the broker drawing, none at MaxConn = 2
with every fault on, one at MaxConn = 3 (`witness-refused-conn3`, depth 17: a give-up, a draw, a re-admission).
