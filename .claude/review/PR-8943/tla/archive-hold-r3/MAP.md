# ArchiveHold — PR 8943 (CBRD-28647) round 3: the archive purger names the transaction that keeps log archives and aborts it past a total size of archives

Engine sha `fd4e24aed7554bf2be4b1bae4504cb1c4f974ae1` (PR head round 3; `39ec76a28f` after it only moves the
`LOG_TRAN_CLIENT_NAMES` definition inside `log_impl.h`), merge-base `7b1239e7b1`. Round 2's model and record are in
`../archive-hold/` (f2e1437476) and are not part of this check.
Head variant: `Mutant = "none"`. Develop is `Mutant = "base"`. f2e1437476 is the mutants `nostate` (no `TRAN_ACTIVE`
recheck at R3) and `replonly` (only replication clients kept from an abort). Proposed fixes are the pass variants
`fixsess` (the session lookup also checks the trid) and `slot2` (one checkpoint slot per kind).
Granularity: one vacuum block = one log archive; an archive's size is 1, so `Lim` counts archives on disk
(`log_archive_max_total_size` / archive size, rounded down: 40M over 20M volumes is `Lim = 2`, 30M is `Lim = 1`).

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C0 | A transaction that keeps two or more archives beyond `log_max_archives`, more than any other, is named in the server error log unless that changes. | liveness | JIRA CBRD-28647 Specification "알림", AC2; PR Implementation |
| C1 | The server aborts a transaction only while it keeps two or more archives and the archives on disk take more than the limit; vacuum that is merely behind, or that went on since the purger read the page, names nobody. | safety | JIRA Specification `log_archive_max_total_size`, AC5; PR Implementation; code comments at `vacuum_data::blocked_mutex`, `vacuum_get_blocking_mvccid` |
| C2 | With the limit at 0 (default) nothing is aborted. | safety | JIRA Specification (기본값 0), AC1 |
| C3 | The interrupt reaches only the transaction of the client that was seen at the index (a later transaction of the same client is the accepted exception): no other session is touched. | safety | code comment `logtb_abort_tran_holding_archives` NOTE ("the interrupt never reaches a newcomer"); JIRA AC6 ("다른 세션은 영향받지 않는다"); JIRA Implementation ("그사이 인덱스를 다른 트랜잭션이 받았거나 ... 아무것도 하지 않는다") |
| C4 | The shutdown closes only the connection of the client that was seen. | safety | code comment `css_shutdown_conn_by_tran_index_and_client_id` |
| C5 | -1435 is written only when the abort was delivered: the seen client's connection is shut down, or the interrupt reached a loaddb worker transaction. | safety | code comment `logpb_report_tran_holding_archives` ("say that its abort is requested only if it is") |
| C6 | Every transaction the server interrupts by the limit gets -1435, a loaddb worker's included. | safety | JIRA Specification (-1435); PR Implementation (loaddb). Narrowed by review session judgment (cubrid-pr-review P41): a transaction that ended, or whose client left, between R3 and R5 gets none; the user sees its own end |
| C7 | A replication client, an administration utility and a 2PC prepared transaction (prepared since R1 included) are never interrupted. | safety | JIRA Specification ("관리 유틸리티, HA 복제 클라이언트, 2PC prepared 트랜잭션은 알림만"); author replies 4836830713, 4836830950 |
| C9 | With an old write session and a read session that took its snapshot while the write was open, the write session is aborted first; the read session only once the write session is gone. | safety | PR Implementation (`logtb_find_tran_of_oldest_mvccid`); TC PR 5450 scenario C |
| C10 | The same kind of notice (-1433 or -1434) names a transaction again only when its count changes. | safety | comment `logpb_report_tran_holding_archives` NOTE (fd4e24aed7 text: per kind) |
| C11 | When transactions share the oldest MVCCID, its owner is named. | safety | PR Implementation |
| C12 | A transaction holding archives both ways is judged by the larger count. | safety | round-2 author reply 4798424367 |
| C13 | One archive is never named. | safety | PR Implementation |
| C15 | Once a transaction the purger aborted has ended, a checkpoint the purger wakes lets its rollback log go, with no scheduled checkpoint (unless another transaction still needs that log). | liveness (and its safety form `SlotKeepsUndo`) | JIRA Implementation ("중단을 요청하면 체크포인트를 깨우고, 그 트랜잭션이 끝난 것을 다음 삭제 때 보면 한 번 더 깨운다"); PR Implementation; author reply 4836830232 to hgryoo 4836444512; code comment at `logpb_Tran_aborted_for_archives` |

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
| `abSlot`, `wk` | `logpb_Tran_aborted_for_archives` (variant `slot2`: one per kind); a pending `log_wakeup_checkpoint_daemon` | the purger's own static; the wake is a flag the checkpoint daemon consumes |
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
| `P0` | the slot check at the top (`logtb_istran_finished` under TR_TABLE_CS read, then the second `log_wakeup_checkpoint_daemon`), then `vacuum_first_pageid = vacuum_min_log_pageid_to_keep ()` | the slot is the purger's own; one plain load |
| `P13Go`/`P13Skip` | `vacuum_get_blocking_mvccid (vacuum_first_pageid)`: `blocked_mutex.lock ()`, the block compared with the page of P0, the MVCCID copied if equal, `unlock ()` (f2e1437476; 8319cf1b51 had a `std::lock_guard`, same section); `P13Skip` also when two blocks of one archive differ (`"blk"`, trace only) | one `blocked_mutex` section; no return between lock and unlock |
| `P1`, `P2Go`/`P2Skip`, `P3` | mutant `torn` only: the 8d6d83702b loads of the block, of `keep_from_log_pageid` again, of the MVCCID | one plain load each |
| `P4` | `logtb_find_tran_of_oldest_mvccid` (TR_TABLE_CS read) and the `MVCC_ID_PRECEDES` drop | TR_TABLE_CS excludes register/free; the racy MVCCID loads are taken as one scan (fault table) |
| `P5` | `logtb_find_tran_of_smallest_lsa` (TR_TABLE_CS read) | as P4 |
| `P6` | the LOG_CS section: `last_arv_num_wanted`, the two counts, the purge line, `last_deleted_arv_num`, `num_arv_left` | LOG_CS |
| `R1` | `logtb_get_client_of_tran_holding_archives` (TR_TABLE_CS read; `can_abort` = TRAN_ACTIVE and `BOOT_NORMAL_CLIENT_TYPE`) then the dedup and `er_set` of -1433/-1434 | the notification reads only the copy and the reporter's static memory |
| `R3` | `logpb_report_tran_holding_archives`'s size check (`total_size > log_archive_max_total_size`), then `logtb_abort_tran_holding_archives`: `can_abort`, `client_id != -1`, then `TR_TABLE_CS_ENTER_READ_MODE`, the `tdes->trid`/`tdes->client_id`/`tdes->state == TRAN_ACTIVE` check, `logtb_set_tran_index_interrupt (tran_index)`, `TR_TABLE_CS_EXIT` | TR_TABLE_CS read: `logtb_free_tran_index` and `logtb_assign_tran_index` take it in write mode, so no client leaves or takes the index inside; the owner's own `log_complete` (new trid, no TR_TABLE_CS) is the accepted exception of C3 |
| `R4` | mutant `unlocked34` only: the 8d6d83702b interrupt, a later step after an unlocked check | |
| `R5` | `css_shutdown_conn_by_tran_index_and_client_id (tran_index, client_id, 0)` (no wait); if it fails, `cubload::worker_manager_interrupt_session_of_tran (tran_index)`: under `g_wp_mutex`, each session's `m_mutex`, the session whose `m_tran_indexes` holds the index has every index interrupted and `fail (true)`; then -1435, the slot store and the first `log_wakeup_checkpoint_daemon` if either holds | the anchor section and the session lookup taken as one step after R3 (fault table); what R3 checked under TR_TABLE_CS may change between R3 and R5, which the model keeps apart |
| `SessAt` | the session (its client id) whose worker is at the index at the lookup: `kd = "work"` and `cl` | a worker frees its index and leaves `m_tran_indexes` under `m_mutex` (`notify_batch_done_and_register_tran_end`), and registers it after `logtb_assign_tran_index` (`register_tran_start`) |
| `PEnd` | the call returns | |

Callers: `logpb_remove_archive_logs_exceed_limit` is called only by `log_remove_log_archive_daemon_task::execute` in SERVER_MODE (one thread; `logpb_archive_active_log` calls it only in SA_MODE), so the static dedup arrays, `reported_num_arv` and `logpb_Tran_aborted_for_archives` have one writer. `vacuum_get_blocking_mvccid` has the one caller. `cubload::worker_manager_interrupt_session_of_tran` and `session::interrupt_if_tran` (new in fd4e24aed7) have the one caller each.
Lock order: R3 holds TR_TABLE_CS read while `logtb_set_tran_index_interrupt` takes each worker's `tran_index_lock` and the target's entry lock; develop already nests the same way (`css_change_ha_server_state` holds TR_TABLE_CS write around `logtb_slam_transaction`), and no path found takes TR_TABLE_CS under `tran_index_lock` (`css_internal_request_handler`, `css_server_external_task::execute`, `connection::worker::start_connection_close`, `log_abort_by_tdes` read). `blocked_mutex` is a leaf: nothing is taken inside it. `logtb_abort_tran_holding_archives` and `logtb_get_client_of_tran_holding_archives` are called only from `logpb_report_tran_holding_archives`; `css_shutdown_conn_by_tran_index` (killtran, HA) passes client_id -1 and keeps its old behavior. fd4e24aed7: R5's session lookup runs with no transaction table lock and takes `g_wp_mutex` then a session's `m_mutex`, as `worker_manager_stop_all` already does; a worker holds `m_mutex` while `logtb_free_tran_index` takes TR_TABLE_CS in write mode, and the purger holds no TR_TABLE_CS when it takes `m_mutex` (R3 released it), so no cycle. P0's `logtb_istran_finished` takes TR_TABLE_CS read with no other lock held.

## Properties

| Name | Kind | Claim |
|---|---|---|
| `Named` | liveness | C0 |
| `AbortOnlyHolder` | invariant: at the interrupt the target keeps two or more archives (`Held`) and `cur - del > Lim` | C1 |
| `NoAbortWithoutLimit` | invariant | C2 |
| `NewcomerSafe` | invariant: R3's and R5's interrupts never hit another client | C3 |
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
| `SlotKeepsUndo` | invariant: the slot never drops an aborted transaction still at its index with a first record | C15 |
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
| HA log apply | `kd = "repl"` clients (kinds cfg); the copier bound (`force_remove_log_archives = no`) is not modeled: it only lowers `last_arv_num_wanted` |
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

## Witnesses

| cfg | Outcome reached |
|---|---|
| witness-abort-snap / witness-abort-undo | a read session aborted for vacuum (kind s) / a session with only a log record aborted for its rollback (kind u) |
| witness-precdrop / witness-lagskip | the waited-for transaction ended / vacuum merely behind: nobody named |
| witness-reader-later | the read session is aborted after the writer (C9) |
| witness-sess-newcomer | head counterexample H7 (C3), below |
| witness-slot-overwrite | head counterexample H8 (C15), below |

## Holes

| Hole | Claim | Path | Runtime | Classification |
|---|---|---|---|---|
| H7 | C3 | witness-sess-newcomer, depth 20 (N = 2): client 1 at index 1 keeps 2 archives; R1 copies it, R3 checks and interrupts it under TR_TABLE_CS; client 1 leaves and its connection entry goes; a loaddb worker of session 2 takes index 1; R5: no connection of client 1 at index 1, the session lookup finds session 2's worker at index 1 and interrupts session 2 | reproduced: run `sess` (60 s delay before the lookup): A's worker index 2 freed at seq 16203, B's worker (client 213) took it at seq 16268, the lookup (seq 119439) interrupted B's 8 worker indices; B `Has been interrupted` after 2,758,000 of 3,000,000 rows; -1435 names A | Blocking (wrong session aborted; JIRA AC6). Variant `fixsess` (trid check under `m_mutex`) passes |
| H8 | C15 | witness-slot-overwrite, depth 21: X writes a record with no MVCCID (savepoint), then W writes; vacuum stops at W's MVCCID; one call aborts W (snapshot job, slot = W) then X (undo job, slot = X), while W still rolls back | reproduced: runs `slot-big` / `slot1-big` (checkpoint_interval 60 min, W 2,000,000 rows): with X, `last_arv_num_for_syscrashes` stays 0 for 5 calls after W ended, archives 11 -> 15, -1436 x 5; without X, back to 1 archive at the second call after W ended | Blocking (the PR's stated second wake does not happen for W). Variant `slot2` passes `SlotKeepsUndo` and `AbortReleased` |

Model-only narrowings (review session judgment, P41): C6 (a transaction that ended or left between R3 and R5), C10
(per kind, round 2 H5).

## Dead expressions

Pass cfgs reported `ArchiveHold.tla` lines unevaluated at some call site (record run `archive-hold-r3-20261208-183955-1722420`,
see Result; TLC counts a parameterized operator's body per call site). Each is a branch the cfg
turns off, a mutant-only branch, or the abort path under `Lim = 0`.

| Lines | What | Why dead |
|---|---|---|
| ArchiveHold.tla:181, ArchiveHold.tla:182 | `Arrive`, the loaddb-worker branch | `Kinds` without "work" |
| ArchiveHold.tla:191, ArchiveHold.tla:193, ArchiveHold.tla:194, ArchiveHold.tla:195 | `LogRec` | "log" off (Write sets the first record) |
| ArchiveHold.tla:202, ArchiveHold.tla:203, ArchiveHold.tla:204, ArchiveHold.tla:205, ArchiveHold.tla:206, ArchiveHold.tla:207, ArchiveHold.tla:208, ArchiveHold.tla:209 | `Write` | "write" off |
| ArchiveHold.tla:216, ArchiveHold.tla:217, ArchiveHold.tla:218, ArchiveHold.tla:219 | `Read` | "read" off |
| ArchiveHold.tla:225, ArchiveHold.tla:226, ArchiveHold.tla:227 | `RbStart` | `Lim = 0` (live, nolimit): nothing is interrupted or shut down |
| ArchiveHold.tla:233, ArchiveHold.tla:234, ArchiveHold.tla:235 | `Prep` | "prep" off except the prep cfg |
| ArchiveHold.tla:241, ArchiveHold.tla:242, ArchiveHold.tla:243, ArchiveHold.tla:244, ArchiveHold.tla:245 | `End` | "end" off and nothing interrupted (live, nolimit) |
| ArchiveHold.tla:253, ArchiveHold.tla:254, ArchiveHold.tla:255, ArchiveHold.tla:256, ArchiveHold.tla:257, ArchiveHold.tla:258 | `Leave` | "leave" off and no connection shut down (live, nolimit) |
| ArchiveHold.tla:263, ArchiveHold.tla:264, ArchiveHold.tla:265 | `ConnClose` | no client leaves (live, nolimit) |
| ArchiveHold.tla:273, ArchiveHold.tla:274, ArchiveHold.tla:275 | `Fill` | "fill" off (MaxId = 1 leaves one MVCCID for Write); head-torn and mutant-torn take it |
| ArchiveHold.tla:288, ArchiveHold.tla:290, ArchiveHold.tla:291 | `Ckpt` | "ckpt" off: the path cfgs and the C15 cfgs (live-release, slot2, mutant-noslot) run with no scheduled checkpoint on purpose |
| ArchiveHold.tla:296, ArchiveHold.tla:297, ArchiveHold.tla:298 | `CkptW` | `Lim = 0` (live, nolimit): no abort wakes the checkpoint |
| ArchiveHold.tla:308, ArchiveHold.tla:310, ArchiveHold.tla:311, ArchiveHold.tla:312, ArchiveHold.tla:313 | `MStepAt` | under `MStepCut` ("cut" off except fault-cut); under `MStep` it runs |
| ArchiveHold.tla:325, ArchiveHold.tla:326, ArchiveHold.tla:327 | `MW12` | no MVCCID in the cfg: vacuum never stops on one |
| ArchiveHold.tla:332, ArchiveHold.tla:333, ArchiveHold.tla:334, ArchiveHold.tla:338, ArchiveHold.tla:339, ArchiveHold.tla:340 | `MW1`, `MW2` | mutant `torn` only |
| ArchiveHold.tla:377 | `P0`, the second wake | no aborted transaction ends while the purger can still run (live, nolimit: no abort; fault-cut, interval: the abort's client never leaves for good) |
| ArchiveHold.tla:386, ArchiveHold.tla:387, ArchiveHold.tla:388 | `P13Go` | the blocked block is never set (no MVCCID) |
| ArchiveHold.tla:403, ArchiveHold.tla:404, ArchiveHold.tla:405, ArchiveHold.tla:409, ArchiveHold.tla:410, ArchiveHold.tla:411, ArchiveHold.tla:416, ArchiveHold.tla:417, ArchiveHold.tla:418, ArchiveHold.tla:419, ArchiveHold.tla:420, ArchiveHold.tla:425, ArchiveHold.tla:426, ArchiveHold.tla:427 | `P1`, `P2Go`, `P2Skip`, `P3` | mutant `torn` only |
| ArchiveHold.tla:441, ArchiveHold.tla:442, ArchiveHold.tla:443 | `P4`, the branches that name a transaction | the vacuum path names nobody when no blocked block is set (cfgs without MVCCIDs) |
| ArchiveHold.tla:477, ArchiveHold.tla:479, ArchiveHold.tla:482 | `P6`, the develop branch and the one-transaction branch | `base` only; one transaction holding both ways needs "write" |
| ArchiveHold.tla:507 | `JobDone` | counted per call site: a cfg that never refuses at `R1`/`R3` leaves that call unevaluated |
| ArchiveHold.tla:539, ArchiveHold.tla:540, ArchiveHold.tla:541, ArchiveHold.tla:542, ArchiveHold.tla:543, ArchiveHold.tla:544, ArchiveHold.tla:545, ArchiveHold.tla:546, ArchiveHold.tla:547 | `Interrupt` | counted per call site: under `R4` mutant `unlocked34` only; with `Lim = 0` never |
| ArchiveHold.tla:557, ArchiveHold.tla:558 | `R3`, the unlocked branch and the refusal | the unlocked branch is mutant `unlocked34` only; with `Lim = 0` the size check never passes |
| ArchiveHold.tla:569, ArchiveHold.tla:570, ArchiveHold.tla:571, ArchiveHold.tla:572, ArchiveHold.tla:573 | `R4` | mutant `unlocked34` only |
| ArchiveHold.tla:588, ArchiveHold.tla:589, ArchiveHold.tla:590, ArchiveHold.tla:592, ArchiveHold.tla:594, ArchiveHold.tla:596, ArchiveHold.tla:597 | `Emit1435` | with `Lim = 0` (live, nolimit) nothing is aborted |
| ArchiveHold.tla:606, ArchiveHold.tla:607, ArchiveHold.tla:608, ArchiveHold.tla:610, ArchiveHold.tla:611, ArchiveHold.tla:612, ArchiveHold.tla:615, ArchiveHold.tla:616, ArchiveHold.tla:617, ArchiveHold.tla:618 | `R5` | with `Lim = 0` (live, nolimit) never reached; the session branch needs `Kinds` with "work" |

## Bounds

Main: N = 2, MaxArv = 3, MaxId = 1, MaxCid = 2, MaxTr = 2, L = 0, Lim = 1, every environment action but `fill`, `cut`
and `prep`. Scale (scale-arv): MaxArv = 4. Path cfgs: the constants and environment actions each path needs.
Apalache: IndInv over the main cfg's constants.

## Trace validation

Instrumented scratch worktree `~/dev/cubrid-worktree/pr8943-tla` at fd4e24aed7 + `tools/patch3.py` (167 added lines),
optdebug, install `~/optdebug/CUBRID-PR8943-tla3`, `libcubrid.so.11.5` sha256
`247343ce46c7463f33c618f6ca24b46d028b3afe58ca425bbeaac8a5644b3008`. Server on port 1700 (claimed), 20M log volumes;
`log_max_archives=1` and `log_archive_max_total_size=40M` (rd, wr), `checkpoint_interval=60min` added (slot),
`log_max_archives=0` and 30M (work, sess). Runs `rd`, `wr`, `work`, `slot` (`traces/*.log`, normalized by
`tools/normalize3.py`); corrupted runs by `tools/corrupt3.py`. Runs `sess`, `slot-big`, `slot1-big` are the H7/H8
reproductions (too long for the trace spec: 83,285 / 63,182 / 62,628 events). Scenario script: `tools/scen3.sh`.

## Result

2026-12-08 to 2026-12-09, round 3 (head 39ec76a28f; the model reads fd4e24aed7, 39ec76a28f only moves a struct in the
header). `RESULT: OK` — `tools/tla/tla-check --workers 8 --heap 16g`, run dir
`.git_ignored_dir/scratch/tla/archive-hold-r3-20261208-183955-1722420`, 55 cfgs, each as expected. The run dir was deleted
at the round-3 cleanup; the full output is `../../evidence-r3/tla-full-r3.txt` and the table below is its record.

| cfg | states (distinct) | depth | result |
|---|---|---|---|
| main (ArchiveHold) | 12,846,691 | 42 | pass (866 s) |
| scale-arv | 202,083,545 | 55 | pass (13499 s) |
| head-torn / head-newcomer / head-worker | 68,384,119 / 383,432 / 180,178 | 56 / 36 / 38 | pass |
| fault-cut / interval / kinds / live / nolimit / prep | 315,319 / 121,031 / 655,442 / 25,398 / 45,242 / 279,158 | 41 / 51 / 38 / 26 / 29 / 38 | pass |
| live-release | 155,618 | 52 | pass (C15 liveness, `AbortReleased`) |
| fixsess (H7 fix, N = 2) / slot2 (H8 fix) | 5,120,960 / 1,608,358 | 39 / 65 | pass |
| 20 mutant cfgs (19 mutants; `notie` in two) | - | 11-52 | each rejected by its property (`base`, `noslot` by liveness) |
| 7 witnesses | - | 11-31 | each reached; witness-sess-newcomer (H7) depth 20, witness-slot-overwrite (H8) depth 21 |
| trace witnesses rd / wr / work / slot | 1,569 / 1,505 / 562 / 4,771 | 1134 / 1039 / 480 / 1618 | each run accepted |
| 4 reject cfgs | 279 / 429 / 401 / 631 | 270 / 410 / 383 / 602 | each corrupted run refused at its corruption |
| apalache-indinv | IndInv inductive over the main cfg's constants | length 1 | pass (2485 s) |

TLAPS 요청 없음. IndInv carries C4, C5, C7, C11, C12, C13 and the well-formedness conjuncts; C1, C2, C3, C6, C9, C10,
C15 and C0 are checked by TLC within the bounds only.

spec sha256 (summary.txt): `461e07a2...` ArchiveHold.tla, `f6910eb4...` ArchiveHoldInd.tla, `fb9d4411...`
ArchiveHoldTrace.tla, `02a35573...` ArchiveHoldTraceData.tla. Engine fd4e24aed7 (39ec76a28f at posting); trace build
optdebug `libcubrid.so.11.5` 247343ce..., fd4e24aed7 + 167 lines (worktree and install deleted at the round-3 cleanup).
