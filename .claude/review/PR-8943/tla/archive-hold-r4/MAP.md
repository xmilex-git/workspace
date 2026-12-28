# ArchiveHold — PR 8943 (CBRD-28647) round 4: the archive purger names the transaction that keeps log archives and aborts it past a total size of archives

Engine sha `b0ce08a153194a7453c1b98fd0ebb2bede36dce8` (PR head round 4), merge-base `7b1239e7b1`. Round 3's model,
record and holes are in `../archive-hold-r3/` (fd4e24aed7 / 39ec76a28f) and are not part of this check.
Head variant: `Mutant = "none"` (b0ce08a153: the session lookup compares the trid, one checkpoint slot per kind, and
a call that finds no log copier reports the size). Develop is `Mutant = "base"`. 39ec76a28f is the mutants
`nosesstrid` (the session lookup by the index alone, round-3 hole H7) and `oneslot` (one slot for both kinds,
round-3 hole H8); f2e1437476 is the mutants `nostate` and `replonly`.
Granularity: one vacuum block = one log archive; an archive's size is 1, so `Lim` counts archives on disk
(`log_archive_max_total_size` / archive size, rounded down: 40M over 20M volumes is `Lim = 2`, 30M is `Lim = 1`).

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C0 | A transaction that keeps two or more archives beyond `log_max_archives`, more than any other, is named in the server error log unless that changes. | liveness | JIRA CBRD-28647 Specification "알림", AC2; PR Implementation |
| C1 | The server aborts a transaction only while it keeps two or more archives and the archives on disk take more than the limit; vacuum that is merely behind, or that went on since the purger read the page, names nobody. | safety | JIRA Specification `log_archive_max_total_size`, AC5; PR Implementation; code comments at `vacuum_data::blocked_mutex`, `vacuum_get_blocking_mvccid` |
| C2 | With the limit at 0 (default) nothing is aborted. | safety | JIRA Specification (기본값 0), AC1 |
| C3 | The interrupt reaches only the transaction of the client that was seen at the index (a later transaction of the same client is the accepted exception): no other session is touched. | safety | code comment `logtb_abort_tran_holding_archives` NOTE ("the interrupt never reaches a newcomer"); code comment `session::interrupt_if_tran` NOTE (b0ce08a153); JIRA AC6 ("다른 세션은 영향받지 않는다"); JIRA Implementation ("그사이 인덱스를 다른 트랜잭션이 받았거나 ... 아무것도 하지 않는다"); author reply 4850551680 |
| C4 | The shutdown closes only the connection of the client that was seen. | safety | code comment `css_shutdown_conn_by_tran_index_and_client_id` |
| C5 | -1435 is written only when the abort was delivered: the seen client's connection is shut down, or the interrupt reached a loaddb worker transaction. | safety | code comment `logpb_report_tran_holding_archives` ("say that its abort is requested only if it is") |
| C6 | Every transaction the server interrupts by the limit gets -1435, a loaddb worker's included. | safety | JIRA Specification (-1435); PR Implementation (loaddb). Narrowed by review session judgment (cubrid-pr-review P41): a transaction that ended, or whose client left, between R3 and R5 gets none; the user sees its own end |
| C7 | A replication client, an administration utility and a 2PC prepared transaction (prepared since R1 included) are never interrupted. | safety | JIRA Specification ("관리 유틸리티, HA 복제 클라이언트, 2PC prepared 트랜잭션은 알림만"); author replies 4836830713, 4836830950 |
| C9 | With an old write session and a read session that took its snapshot while the write was open, the write session is aborted first; the read session only once the write session is gone. | safety | PR Implementation (`logtb_find_tran_of_oldest_mvccid`); TC PR 5450 scenario C |
| C10 | The same kind of notice (-1433 or -1434) names a transaction again only when its count changes. | safety | comment `logpb_report_tran_holding_archives` NOTE (fd4e24aed7 text: per kind) |
| C11 | When transactions share the oldest MVCCID, its owner is named. | safety | PR Implementation |
| C12 | A transaction holding archives both ways is judged by the larger count. | safety | round-2 author reply 4798424367 |
| C13 | One archive is never named. | safety | PR Implementation |
| C15 | Once a transaction the purger aborted has ended, a checkpoint the purger wakes lets its rollback log go, with no scheduled checkpoint (unless another transaction still needs that log). | liveness (and its safety form `SlotKeepsUndo`) | JIRA Implementation ("중단을 요청하면 체크포인트를 깨우고, 그 트랜잭션이 끝난 것을 다음 삭제 때 보면 한 번 더 깨운다"); PR Implementation; author reply 4836830232 to hgryoo 4836444512; code comment at `logpb_Tran_aborted_for_archives` (b0ce08a153: "One purge may abort one of each ... Another of the same way is not aborted while the first stays"); author reply 4850551902 |
| C16 | With force_remove_log_archives = no and no log copier attached, a call removes no archive and names and aborts nobody, and it writes -1436 when the archives on disk take more than the limit and their count differs from the last -1436. | safety | JIRA Specification ("HA 복제 때문에 남는 아카이브도 -1436"); commit b0ce08a153 message; author reply 4850552130 to review question 4838785549 |

## Refinement map (model -> code)

| Model | Code | One step because |
|---|---|---|
| `cl[i]`, `kd[i]`, `tr[i]`, `st[i]` | `tdes->client_id`, `tdes->client` (`kd`: "util" when `BOOT_NORMAL_CLIENT_TYPE` fails and it is not a replication client), `tdes->trid`, `tdes->state` ("act" = TRAN_ACTIVE, "prep" = the 2PC states, "rbk" = any other: rolling back or completing) of tran index `i` | set by `logtb_assign_tran_index` / `logtb_free_tran_index` under TR_TABLE_CS write; `log_complete` gives a new trid (`logtb_get_new_tran_id`, atomic CAS) |
| `cc[i]`, `closing[i]` | the active connection entry whose `get_tran_index ()` is `i`: its `client_id`, `status == CONN_CLOSING` | changed under the active connection anchor; the entry can keep the index after the tdes is freed (trace run torn, R5 after the free) |
| `own[i]` | `tdes->mvccinfo.id` | written by the owner (`logtb_get_current_mvccid`), read racily by the finder |
| `low[i]` | `log_Gl.mvcc_table.m_transaction_lowest_visible_mvccids[i]` | atomic; `build_mvcc_info` sets it only when invalid and keeps it until `log_complete` resets it |
| `hd[i]`, `hs[i]`, `nhs` | archive of `tdes->head_lsa`; ghost: its place in the LSA order of first records (one archive holds several) | `prior_lsa_next_record` sets it on the first record, under the prior list lock (LSAs are strictly ordered) |
| `intr[i]` | `tdes->interrupt` | `logtb_set_tran_index_interrupt`: plain store + atomic counter |
| `inh[i]` | ghost: the snapshot's lowest MVCCID is another active transaction's own MVCCID | |
| `nid`, `nw[a]` | `log_Gl.hdr.mvcc_next_id`; newest MVCCID of the vacuum block(s) of archive `a` | `get_new_mvccid` under `m_new_mvccid_lock` |
| `cur`, `del`, `syscr` | `nxarv_num`, `last_deleted_arv_num + 1`, `last_arv_num_for_syscrashes` (model archive = real + 1) | under LOG_CS |
| `abSlot`, `wk` | `logpb_Tran_aborted_for_archives[kind]` (b0ce08a153: one per kind, `kind = for_snapshot ? 0 : 1` = "s" / "u"; mutant `oneslot`: one); a pending `log_wakeup_checkpoint_daemon` | the purger's own static; the wake is a flag the checkpoint daemon consumes |
| `lft` | `num_arv_left` (archives on disk once this call's are removed): `total_size` / archive size | computed under LOG_CS in P6 |
| `vf` | archive of `vacuum_Data.keep_from_log_pageid` | plain store in `vacuum_update_keep_from_log_pageid` |
| `vc` | the vacuum master cursor (first block not handed out) | master-local |
| `bB`, `bM` | `vacuum_Data.blocked_blockid`, `vacuum_Data.blocked_oldest_visible_mvccid` | written and read only under `vacuum_Data.blocked_mutex` (8319cf1b51) |
| `MStep`/`MStepCut` | `vacuum_master_task::execute`: `update_global_oldest_visible`, the cursor loop, `is_cursor_entry_ready_to_vacuum` | master-local decision; the shared stores are MW12/MW0 |
| `MW12` | the loop's not-ready branch: `std::lock_guard` on `blocked_mutex`, then both stores | one `blocked_mutex` section |
| `MW0` | after the loop when not blocked: under `blocked_mutex`, `blocked_blockid = VACUUM_NULL_LOG_BLOCKID`, `blocked_oldest_visible_mvccid = MVCCID_NULL` | one `blocked_mutex` section |
| `MW1`, `MW2` | mutant `torn` only: the 8d6d83702b stores, MVCCID first, plain | one plain store each |
| `VacDone` | a worker finishes the first block; `vacuum_update_keep_from_log_pageid` | one plain store |
| `Fill`, `Arch`, `Ckpt`, `CkptW` | the load's short transactions; `logpb_archive_active_log` (`nxarv_num++`); `logpb_checkpoint` on its schedule (`Ckpt`) or woken by the purger (`CkptW`): `last_arv_num_for_syscrashes` up to the archive of the oldest `head_lsa` of a transaction still at an index (rolling back included) | `Arch`/`Ckpt`/`CkptW` under LOG_CS |
| `RbStart`, `Prep` | `log_abort_local` sets `TRAN_UNACTIVE_ABORTED` before the undo (an interrupted transaction, or the one of a connection shut down); a 2PC prepare (`TRAN_UNACTIVE_2PC_PREPARE`) | one store of the owner |
| `Arrive`, `LogRec`, `Write`, `Read`, `End`, `Leave`, `ConnClose` | `logtb_assign_tran_index` (an ordinary client with a new client id and its connection; a loaddb worker in `load_task::execute` with the client id of its session, which is registered at another index, and no connection); first log record; first MVCCID; first snapshot; `log_complete`; `logtb_free_tran_index`; `css_free_conn` | each one store of the owner (End: `complete_mvcc` then the new trid; a finder between them sees no MVCCID and the old trid, which holds nothing: the same as after End) |
| `P0` | the slot loop at the top, before every early return (for each kind: `logtb_istran_finished` under TR_TABLE_CS read, the slot cleared, the second `log_wakeup_checkpoint_daemon`), then `vacuum_first_pageid = vacuum_min_log_pageid_to_keep ()` | the slots are the purger's own; each `logtb_istran_finished` is one TR_TABLE_CS section and a transaction that is gone stays gone (trids are not reused), so the loop is one step; one plain load |
| `P13Go`/`P13Skip` | `vacuum_get_blocking_mvccid (vacuum_first_pageid)`: `blocked_mutex.lock ()`, the block compared with the page of P0, the MVCCID copied if equal, `unlock ()` (f2e1437476; 8319cf1b51 had a `std::lock_guard`, same section); `P13Skip` also when two blocks of one archive differ (`"blk"`, trace only) | one `blocked_mutex` section; no return between lock and unlock |
| `P1`, `P2Go`/`P2Skip`, `P3` | mutant `torn` only: the 8d6d83702b loads of the block, of `keep_from_log_pageid` again, of the MVCCID | one plain load each |
| `P4` | `logtb_find_tran_of_oldest_mvccid` (TR_TABLE_CS read) and the `MVCC_ID_PRECEDES` drop | TR_TABLE_CS excludes register/free; the racy MVCCID loads are taken as one scan (fault table) |
| `P5` | `logtb_find_tran_of_smallest_lsa` (TR_TABLE_CS read) | as P4 |
| `P6` | the LOG_CS section: `last_arv_num_wanted`, the two counts, the purge line, `last_deleted_arv_num`, `num_arv_left` | LOG_CS |
| `R1` | `logtb_get_client_of_tran_holding_archives` (TR_TABLE_CS read; `can_abort` = TRAN_ACTIVE and `BOOT_NORMAL_CLIENT_TYPE`) then the dedup and `er_set` of -1433/-1434 | the notification reads only the copy and the reporter's static memory |
| `R3` | `logpb_report_tran_holding_archives`'s size check (`total_size > log_archive_max_total_size`), then `logtb_abort_tran_holding_archives`: `can_abort`, `client_id != -1`, then `TR_TABLE_CS_ENTER_READ_MODE`, the `tdes->trid`/`tdes->client_id`/`tdes->state == TRAN_ACTIVE` check, `logtb_set_tran_index_interrupt (tran_index)`, `TR_TABLE_CS_EXIT` | TR_TABLE_CS read: `logtb_free_tran_index` and `logtb_assign_tran_index` take it in write mode, so no client leaves or takes the index inside; the owner's own `log_complete` (new trid, no TR_TABLE_CS) is the accepted exception of C3 |
| `R4` | mutant `unlocked34` only: the 8d6d83702b interrupt, a later step after an unlocked check | |
| `P6Early` | b0ce08a153, "nocopy": `force_remove_log_archives = no` and `logwr_get_min_copied_fpageid ()` is `NULL_PAGEID` (no copier attached), or `logpb_get_archive_number` of its page is -1: `num_arv_left` under LOG_CS, `LOG_CS_EXIT`, `logpb_report_archives_exceed_max_total_size`, return | LOG_CS; the report reads only the copy and the reporter's static `reported_num_arv` |
| `R5` | `css_shutdown_conn_by_tran_index_and_client_id (tran_index, client_id, 0)` (no wait); if it fails, `cubload::worker_manager_interrupt_session_of_tran (tran_index, trid)`: under `g_wp_mutex`, each session's `m_mutex`, the session whose `m_tran_indexes` holds the index while `log_Gl.trantable.all_tdes[tran_index]->trid == trid` (b0ce08a153) has every index interrupted and `fail (true)`; then -1435, the slot store of its kind and the first `log_wakeup_checkpoint_daemon` if either holds | the anchor section and the session lookup taken as one step after R3 (fault table); what R3 checked under TR_TABLE_CS may change between R3 and R5, which the model keeps apart |
| `SessAt` | the session (its client id) whose worker is at the index at the lookup, with the trid R1 copied still at the index (`tr[i] = Job.t`; mutant `nosesstrid` drops it): `kd = "work"` and `cl` | a worker frees its index (`logtb_free_tran_index`) and then leaves `m_tran_indexes` in one `m_mutex` section (`notify_batch_done_and_register_tran_end`), and registers it after `logtb_assign_tran_index` (`register_tran_start`, an index assigned but not yet registered is not found, and its new trid would not match); its own `log_complete` gives the index a new trid while it stays registered (End), which the lookup reads as "the chosen transaction ended" |
| `PEnd` | the call returns | |

Callers: `logpb_remove_archive_logs_exceed_limit` is called only by `log_remove_log_archive_daemon_task::execute` in SERVER_MODE (one thread; `logpb_archive_active_log` calls it only in SA_MODE), so the static dedup arrays, `reported_num_arv` and `logpb_Tran_aborted_for_archives` have one writer. `vacuum_get_blocking_mvccid` has the one caller. `cubload::worker_manager_interrupt_session_of_tran` and `session::interrupt_if_tran` (fd4e24aed7; the trid argument b0ce08a153) have the one caller each.
Lock order: R3 holds TR_TABLE_CS read while `logtb_set_tran_index_interrupt` takes each worker's `tran_index_lock` and the target's entry lock; develop already nests the same way (`css_change_ha_server_state` holds TR_TABLE_CS write around `logtb_slam_transaction`), and no path found takes TR_TABLE_CS under `tran_index_lock` (`css_internal_request_handler`, `css_server_external_task::execute`, `connection::worker::start_connection_close`, `log_abort_by_tdes` read). `blocked_mutex` is a leaf: nothing is taken inside it. `logtb_abort_tran_holding_archives` and `logtb_get_client_of_tran_holding_archives` are called only from `logpb_report_tran_holding_archives`; `css_shutdown_conn_by_tran_index` (killtran, HA) passes client_id -1 and keeps its old behavior. fd4e24aed7: R5's session lookup runs with no transaction table lock and takes `g_wp_mutex` then a session's `m_mutex`, as `worker_manager_stop_all` already does; a worker holds `m_mutex` while `logtb_free_tran_index` takes TR_TABLE_CS in write mode, and the purger holds no TR_TABLE_CS when it takes `m_mutex` (R3 released it), so no cycle. P0's `logtb_istran_finished` takes TR_TABLE_CS read with no other lock held.

## Properties

| Name | Kind | Claim |
|---|---|---|
| `Named` | liveness | C0 |
| `AbortOnlyHolder` | invariant: at the interrupt the target keeps two or more archives (`Held`) and `cur - del > Lim` | C1 |
| `NoAbortWithoutLimit` | invariant | C2 |
| `NewcomerSafe` | invariant: R3's and R5's interrupts never hit another client (head-newcomer, head-sess; mutants norecheck, unlocked34, nosesstrid) | C3 |
| `ConnOfSeenClient` | invariant | C4 |
| `Notice1435OnlyIfAborted` | invariant | C5 |
| `AbortIsNoticed` | invariant | C6 |
| `NoReplOrPrepared` | invariant | C7 |
| `ReaderAfterWriter` | invariant | C9 |
| `NoDupNotice` | invariant | C10 |
| `OwnerNamed` | invariant | C11 |
| `LargerCount` | invariant | C12 |
| `NotOne` | invariant | C13 |
| `AbortReleased` | liveness (WF purger with "interval", WF `CkptW`, WF `RbStart`, WF end of a rollback, WF leave of a closing client; "ckpt" off) | C15 |
| `SlotKeepsUndo` | invariant: the slot never drops an aborted transaction still at its index with a first record (main, scale-arv, nocopy, head-slot, live-release; mutant oneslot) | C15 |
| P6Early (structure) and the trace obligation (`r36`, `m36` in ArchiveHoldTrace: a call that ends with nobody named or no copier, the limit passed and a count other than the last -1436 must have logged -1436) | safety | C16 |
| `IndInv` | inductive invariant (Apalache) | C4, C5, C7, C11, C12, C13 + well-formedness |

## Fault model

| Fault | Modeled as |
|---|---|
| error return | `R1` finds another trid (the transaction ended), `R3` refuses, `R5` finds no connection: each a modeled branch; `logpb_get_archive_number` failure: not applicable (the code drops the count when it is negative, same as no holder) |
| interrupt / query cancel | `R4` sets `intr`; an interrupted transaction ends (`End`) or its closing client leaves |
| lock timeout, deadlock victim | not applicable: the purger requests no lock |
| conditional latch failure | not applicable: no page latch |
| OOM | not applicable: no allocation |
| crash / `kill -9` | not modeled: the counts and the dedup memory are volatile and rebuilt from scratch; the purge itself is develop's |
| spurious wakeup | not applicable |
| concurrent DML | `Fill` (the load), `Write`/`Read`/`End` of the modeled clients at any step |
| vacuum | `MStep`, `MStepCut` (fault cfg: the job queue full), `MW*`, `VacDone` at any step |
| HA log apply | `kd = "repl"` clients (kinds cfg); the copier bound of an attached copier (`force_remove_log_archives = no`) is not modeled: it only lowers `last_arv_num_wanted`; a call that finds no copier attached is `P6Early` ("nocopy" cfg, and the trace run `nocopy`, where the parameter is set online on a non-HA server: the same branch) |
| nested statement | the catalog-read snapshot release (`logtb_release_catalog_read_snapshot`) clears `low` mid-transaction: not an action of the main spec (it only stops a transaction from holding); the trace replays it as a Tx observation |
| finder scan not atomic | the MVCCID loads of P4 are racy with their owners; taken as one step (the finder result is checked against the observed state in the trace) |
| rollback in progress | `RbStart` (st = "rbk"): the transaction keeps its first record, MVCCID and snapshot until `End`/`Leave`; R1's `can_abort` and R3's recheck refuse it. `tools/normalize3.py` puts the state the run logs only at `log_complete` just before the R1 or R3 that saw it |
| 2PC prepare between R1 and R3 | `Prep` ("prep" cfg); R3's `TRAN_ACTIVE` recheck (mutant `nostate` drops it) |
| R5's two sections | the shutdown (active connection anchor) and the session lookup (`g_wp_mutex`, `m_mutex`) taken as one step after R3; R3 and R5 stay apart, so a client that leaves and a loaddb worker that takes the index between them are explored (H7) |
| checkpoint | `Ckpt` on its schedule (no fairness, off in the C15 cfgs) and `CkptW` when woken (weak fairness) |

Environment assumptions: no fairness on clients, the load, archives or checkpoints; `Arrive` needs the index's previous connection entry gone (`ConnClose`).

## Mutants

| Mutant (cfg) | Removes | Rejected by | Claim |
|---|---|---|---|
| `base` (mutant-base) | the whole report and abort (develop) | `Named` (liveness) | C0 |
| `torn` (mutant-torn) | the `blocked_mutex` pairing (round-1 hole H2) | `AbortOnlyHolder` | C1 |
| `noprec` (mutant-noprec) | the `MVCC_ID_PRECEDES` drop | `AbortOnlyHolder` | C1 |
| `nokeep` (mutant-nokeep) | the block == `vacuum_first_pageid` check | `AbortOnlyHolder` | C1 |
| `nolim` (mutant-nolim) | the size check | `NoAbortWithoutLimit` | C2 |
| `unlocked34` (mutant-unlocked34) | TR_TABLE_CS around the check and the interrupt (round-1 hole H3) | `NewcomerSafe` | C3 |
| `norecheck` (mutant-norecheck) | the trid/client re-check before the interrupt | `NewcomerSafe` | C3 |
| `nocid` (mutant-nocid) | the client id match of the shutdown | `ConnOfSeenClient` | C4 |
| `always1435` (mutant-always1435) | -1435 only on a delivered abort | `Notice1435OnlyIfAborted` | C5 |
| `noworker` (mutant-noworker) | the loaddb session lookup | `AbortIsNoticed` | C6 |
| `noemit` (mutant-noemit) | -1435 | `AbortIsNoticed` | C6 |
| `nogate` (mutant-nogate) | `can_abort` | `NoReplOrPrepared` | C7 |
| `nostate` (mutant-nostate) | R3's `TRAN_ACTIVE` recheck (f2e1437476) | `NoReplOrPrepared` | C7 |
| `replonly` (mutant-replonly) | `BOOT_NORMAL_CLIENT_TYPE` (f2e1437476 kept only replication clients) | `NoReplOrPrepared` | C7 |
| `notie` (mutant-notie-order) | the owner tie-break | `ReaderAfterWriter` | C9 |
| `nodedup` (mutant-nodedup) | the dedup | `NoDupNotice` | C10 |
| `notie` (mutant-notie) | the owner tie-break | `OwnerNamed` | C11 |
| `nomax` (mutant-nomax) | the larger of the two counts | `LargerCount` | C12 |
| `one` (mutant-one) | the "two or more" threshold | `NotOne` | C13 |
| `noslot` (mutant-noslot) | the second checkpoint wake | `AbortReleased` (liveness) | C15 |
| `nosesstrid` (mutant-nosesstrid) | the trid check of the session lookup (39ec76a28f, round-3 hole H7) | `NewcomerSafe` | C3 |
| `oneslot` (mutant-oneslot) | the slot per kind (39ec76a28f, round-3 hole H8) | `SlotKeepsUndo` | C15 |
| trace reject (ArchiveHoldTrace.reject-nocopy-no36) | the -1436 of a call that found no copier (39ec76a28f returned without it) | the PEnd obligation | C16 |

## Witnesses

| cfg | Outcome reached |
|---|---|
| witness-abort-snap / witness-abort-undo | a read session aborted for vacuum (kind s) / a session with only a log record aborted for its rollback (kind u) |
| witness-precdrop / witness-lagskip | the waited-for transaction ended / vacuum merely behind: nobody named |
| witness-reader-later | the read session is aborted after the writer (C9) |

## Holes

| Hole | Claim | State at b0ce08a153 |
|---|---|---|
| H7 (round 3) | C3 | fixed: the session lookup compares the trid under `m_mutex`. Model: head-sess passes `NewcomerSafe`; mutant `nosesstrid` (39ec76a28f) still reaches the round-3 path. Runtime: run `sess` (below) |
| H8 (round 3) | C15 | fixed: one slot per kind. Model: head-slot passes `SlotKeepsUndo` and `AbortReleased`, main / scale-arv / nocopy pass `SlotKeepsUndo`; mutant `oneslot` (39ec76a28f) still reaches the round-3 path. Runtime: runs `slot-big` / `slot1-big` (below) |

| H9 (round 4, runtime) | the PR's "the same as when one batch fails" (PR description, JIRA Implementation) for the loaddb client | not modeled: the claims stop at the server log (C6); the worker's per-row checks and the client's exit status are outside the model. `session::interrupt_if_tran` fails the session with no message (`fail (true)`); the loader returns on `m_session.is_failed ()` without an error (`process_line`, `finish_line`, `flush_records`), so a worker that sees the failure before the interrupt rolls back silently and the client (`ldr_server_load`, exit 3 only with an `error_message`) exits 0. Runtime: the PR's loaddb scenario on the b0ce08a153 CI debug build, 1 of 3 runs exit 0 with no message (2 of 3 `Has been interrupted`, exit 3), the instrumented run `work` the same; a failing batch (duplicate key) and `cubrid killtran` of the worker exit 3 | Blocking (review session judgment, P41) |

No other new hole at b0ce08a153.

Model-only narrowings (review session judgment, P41): C6 (a transaction that ended or left between R3 and R5), C10
(per kind, round 2 H5).

## Dead expressions

Pass cfgs reported `ArchiveHold.tla` lines unevaluated at some call site (record run: see Result;
TLC counts a parameterized operator's body per call site). Each is a branch the cfg
turns off, a mutant-only branch, or the abort path under `Lim = 0`.

| Lines | What | Why dead |
|---|---|---|
| ArchiveHold.tla:185, ArchiveHold.tla:186 | `Arrive`, the loaddb-worker branch | `Kinds` without "work" |
| ArchiveHold.tla:195, ArchiveHold.tla:197, ArchiveHold.tla:198, ArchiveHold.tla:199 | `LogRec` | "log" off (Write sets the first record) |
| ArchiveHold.tla:206, ArchiveHold.tla:207, ArchiveHold.tla:208, ArchiveHold.tla:209, ArchiveHold.tla:210, ArchiveHold.tla:211, ArchiveHold.tla:212, ArchiveHold.tla:213 | `Write` | "write" off |
| ArchiveHold.tla:220, ArchiveHold.tla:221, ArchiveHold.tla:222, ArchiveHold.tla:223 | `Read` | "read" off |
| ArchiveHold.tla:229, ArchiveHold.tla:230, ArchiveHold.tla:231 | `RbStart` | `Lim = 0` (live, nolimit): nothing is interrupted or shut down |
| ArchiveHold.tla:237, ArchiveHold.tla:238, ArchiveHold.tla:239 | `Prep` | "prep" off except the prep cfg |
| ArchiveHold.tla:245, ArchiveHold.tla:246, ArchiveHold.tla:247, ArchiveHold.tla:248, ArchiveHold.tla:249 | `End` | "end" off and nothing interrupted (live, nolimit) |
| ArchiveHold.tla:257, ArchiveHold.tla:258, ArchiveHold.tla:259, ArchiveHold.tla:260, ArchiveHold.tla:261, ArchiveHold.tla:262 | `Leave` | "leave" off and no connection shut down (live, nolimit) |
| ArchiveHold.tla:267, ArchiveHold.tla:268, ArchiveHold.tla:269 | `ConnClose` | no client leaves (live, nolimit) |
| ArchiveHold.tla:277, ArchiveHold.tla:278, ArchiveHold.tla:279 | `Fill` | "fill" off (MaxId = 1 leaves one MVCCID for Write); head-torn and mutant-torn take it |
| ArchiveHold.tla:292, ArchiveHold.tla:294, ArchiveHold.tla:295 | `Ckpt` | "ckpt" off: the path cfgs and the C15 cfgs (live-release, head-slot, mutant-noslot) run with no scheduled checkpoint on purpose |
| ArchiveHold.tla:300, ArchiveHold.tla:301, ArchiveHold.tla:302 | `CkptW` | `Lim = 0` (live, nolimit): no abort wakes the checkpoint |
| ArchiveHold.tla:312, ArchiveHold.tla:314, ArchiveHold.tla:315, ArchiveHold.tla:316, ArchiveHold.tla:317 | `MStepAt` | under `MStepCut` ("cut" off except fault-cut); under `MStep` it runs |
| ArchiveHold.tla:329, ArchiveHold.tla:330, ArchiveHold.tla:331 | `MW12` | no MVCCID in the cfg: vacuum never stops on one |
| ArchiveHold.tla:336, ArchiveHold.tla:337, ArchiveHold.tla:338, ArchiveHold.tla:342, ArchiveHold.tla:343, ArchiveHold.tla:344 | `MW1`, `MW2` | mutant `torn` only |
| ArchiveHold.tla:381 | `P0`, the second wake | no aborted transaction ends while the purger can still run (live, nolimit: no abort; fault-cut, interval: the abort's client never leaves for good) |
| ArchiveHold.tla:390, ArchiveHold.tla:391, ArchiveHold.tla:392 | `P13Go` | the blocked block is never set (no MVCCID) |
| ArchiveHold.tla:407, ArchiveHold.tla:408, ArchiveHold.tla:409, ArchiveHold.tla:413, ArchiveHold.tla:414, ArchiveHold.tla:415, ArchiveHold.tla:420, ArchiveHold.tla:421, ArchiveHold.tla:422, ArchiveHold.tla:423, ArchiveHold.tla:424, ArchiveHold.tla:429, ArchiveHold.tla:430, ArchiveHold.tla:431 | `P1`, `P2Go`, `P2Skip`, `P3` | mutant `torn` only |
| ArchiveHold.tla:445, ArchiveHold.tla:446, ArchiveHold.tla:447 | `P4`, the branches that name a transaction | the vacuum path names nobody when no blocked block is set (cfgs without MVCCIDs) |
| ArchiveHold.tla:481, ArchiveHold.tla:483, ArchiveHold.tla:486 | `P6`, the develop branch and the one-transaction branch | `base` only; one transaction holding both ways needs "write" |
| ArchiveHold.tla:504, ArchiveHold.tla:505, ArchiveHold.tla:506, ArchiveHold.tla:507 | `P6Early` | "nocopy" off except the nocopy cfg (ArchiveHold.nocopy) and the trace cfgs |
| ArchiveHold.tla:521 | `JobDone` | counted per call site: a cfg that never refuses at `R1`/`R3` leaves that call unevaluated |
| ArchiveHold.tla:553, ArchiveHold.tla:554, ArchiveHold.tla:555, ArchiveHold.tla:556, ArchiveHold.tla:557, ArchiveHold.tla:558, ArchiveHold.tla:559, ArchiveHold.tla:560, ArchiveHold.tla:561 | `Interrupt` | counted per call site: under `R4` mutant `unlocked34` only; with `Lim = 0` never |
| ArchiveHold.tla:571, ArchiveHold.tla:572 | `R3`, the unlocked branch and the refusal | the unlocked branch is mutant `unlocked34` only; with `Lim = 0` the size check never passes |
| ArchiveHold.tla:583, ArchiveHold.tla:584, ArchiveHold.tla:585, ArchiveHold.tla:586, ArchiveHold.tla:587 | `R4` | mutant `unlocked34` only |
| ArchiveHold.tla:603, ArchiveHold.tla:604, ArchiveHold.tla:605, ArchiveHold.tla:607, ArchiveHold.tla:609, ArchiveHold.tla:611, ArchiveHold.tla:612 | `Emit1435` | with `Lim = 0` (live, nolimit) nothing is aborted |
| ArchiveHold.tla:621, ArchiveHold.tla:622, ArchiveHold.tla:623, ArchiveHold.tla:625, ArchiveHold.tla:626, ArchiveHold.tla:627, ArchiveHold.tla:630, ArchiveHold.tla:631, ArchiveHold.tla:632, ArchiveHold.tla:633 | `R5` | with `Lim = 0` (live, nolimit) never reached; the session branch needs `Kinds` with "work" |

## Bounds

Main: N = 2, MaxArv = 3, MaxId = 1, MaxCid = 2, MaxTr = 2, L = 0, Lim = 1, every environment action but `fill`, `cut`
and `prep`. Scale (scale-arv): MaxArv = 4. Path cfgs: the constants and environment actions each path needs.
Apalache: IndInv over the main cfg's constants.

## Trace validation

Instrumented scratch worktree `~/dev/cubrid-worktree/pr8943-tla` at b0ce08a153 + `tools/patch4.py` (167 added lines;
patch3.py with its anchors moved, `Wk1`/`Wk2` carrying the slot kind, `P6 early=2` at the two no-copier returns),
optdebug, install `~/optdebug/CUBRID-PR8943-tla4`, `libcubrid.so.11.5` sha256
`68ccfb039edb37fe7b5cf4fb66fb7222fbf1c92783c344175d7d4f2539c64ed9`. Server on port 1703 (claimed), 20M log volumes;
`log_max_archives=1` and `log_archive_max_total_size=40M` (rd, wr), `checkpoint_interval=60min` added (slot),
`log_max_archives=0` and 30M (work, sess), `log_max_archives=1` and 30M with `force_remove_log_archives=no` set online
after three rounds (nocopy). Runs `rd`, `wr`, `work`, `slot`, `nocopy` (`traces/*.log`, normalized by
`tools/normalize4.py`); corrupted runs by `tools/corrupt4.py` (r3's four plus `slot-wake-kind`: the second wake
logged for one kind while both slots' transactions are gone, and `nocopy-no36`: a no-copier call with a new count
and no -1436). Runs `sess` and `slot-big` are the H7/H8 checks of the fix (too long for the trace spec: 129,594 /
63,392 events). Scenario script: `tools/scen4.sh`.

## Result

2026-12-09, round 4 (head b0ce08a153). `RESULT: OK` — `tools/tla/tla-check --workers 8 --heap 16g`, run dir
`.git_ignored_dir/scratch/tla/archive-hold-r4-20261209-144852-1034624` (deleted at cleanup), 54 cfgs, each as expected,
0 failed. Full output `../../evidence-r4/tla-full-r4.txt`. The first r4 record run (-125716) was stopped when the
apalache-indinv cfg hit its 3600 s timeout under host load 68; the timeout was raised to 7200 s and the whole directory
rerun. The round-3 record stays in `../../evidence-r3/tla-full-r3.txt`.

| cfg | states (distinct) | depth | result |
|---|---|---|---|
| main (ArchiveHold) | 12,815,801 | 41 | pass (733 s) |
| scale-arv | 200,629,261 | 55 | pass (20904 s) |
| head-torn / head-newcomer / head-worker | 68,778,139 / 383,432 / 180,178 | 56 / 36 / 38 | pass |
| head-sess (H7 fix) / head-slot (H8 fix) / nocopy (HA no copier) | 5,120,960 / 1,608,358 / 13,452,212 | 39 / 65 / 41 | pass |
| fault-cut / interval / kinds / live / nolimit / prep | 321,415 / 121,031 / 655,442 / 25,398 / 45,242 / 279,158 | 41 / 51 / 38 / 26 / 29 / 38 | pass |
| live-release | 155,618 | 52 | pass (C15 liveness) |
| 22 mutant cfgs | - | - | each rejected by its property |
| 5 witnesses (abort-snap, abort-undo, lagskip, precdrop, reader-later) | - | 11-30 | each reached |
| trace witnesses nocopy / rd / slot / work / wr | 1,198 / 1,575 / 4,560 / 505 / 1,500 | 1147 / 1136 / 1540 / 408 / 1039 | each run accepted |
| 6 reject cfgs | 656 / 279 / 591 / 748 / 330 / 429 | 631 / 270 / 565 / 649 / 319 / 410 | each corrupted run refused |
| apalache-indinv | IndInv inductive over the main cfg's constants | length 1 | pass (1966 s) |

TLAPS 요청 없음. IndInv carries C4, C5, C7, C11, C12, C13 and the well-formedness conjuncts; C1, C2, C3, C6, C9, C10,
C15 and C0 are checked by TLC within the bounds only. The runtime H9 finding (purger-aborted loaddb exits 0) is a
client-side result the model does not carry; nothing in this run contradicts the posted round-4 review.

spec sha256 (summary.txt): `4f14520c...` ArchiveHold.tla, `f6910eb4...` ArchiveHoldInd.tla, `1db68a95...`
ArchiveHoldTrace.tla, `ef962d79...` ArchiveHoldTraceData.tla. Trace build optdebug b0ce08a153 + TLATRACE 167 lines
(`libcubrid.so.11.5` 68ccfb03...; diff kept in `.git_ignored_dir/patches/pr8943-tla-r4-tlatrace-instrumentation-b0ce08a153.diff`,
worktree and install deleted at cleanup). PR 8943 was closed unmerged by its author 2026-12-09 08:38Z.
