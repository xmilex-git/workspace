# ArchiveHold — PR 8943 (CBRD-28647): the archive purger names and aborts the transaction that keeps log archives

Engine sha `f2e143747648b56179d1957627e30696e1ac5016` (PR head, round 2), merge-base `7b1239e7b1`.
Head variant: `Mutant = "none"`. Develop is `Mutant = "base"` (no report, no abort). The round-1 head 8d6d83702b is
the mutants `torn`, `unlocked34` and `noworker` (its holes H2, H3, H4); round 1's model, traces and trace cfgs are
kept in `traces/8d6d83702b/` and are not part of this check.
Granularity: one vacuum block = one log archive; an archive's size is 1, so `Lim` counts archives
(`log_max_archive_size_held_by_transaction` / archive size, rounded down: 40M over 20M volumes is `Lim = 2`).

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C0 | A transaction that keeps two or more archives beyond `log_max_archives`, more than any other, is named in the server error log unless that changes. | liveness | JIRA CBRD-28647 Specification Changes "알림", Acceptance Criteria 2; PR Implementation |
| C1 | The server aborts a transaction only while it keeps more than the limit (and at least two archives); vacuum that is merely behind, or that went on since the purger read the page, names nobody. | safety | JIRA Specification "새 시스템 파라미터", Acceptance Criteria 4; PR Implementation ("vacuum이 단순히 밀려 있거나 그 사이 진행했으면 아무도 지목하지 않습니다"); code comment at `vacuum_data::blocked_mutex` ("the purger never pairs the block of one iteration with the MVCCID of another") and `vacuum_get_blocking_mvccid` NOTE; author reply 4821185637 |
| C2 | With the limit at 0 (default) nothing is aborted. | safety | JIRA Specification (기본값 0 = 제한 없음), Acceptance Criteria 1 |
| C3 | The interrupt reaches only the transaction of the client that was seen at the index (a later transaction of the same client is the accepted exception). | safety | code comment `logtb_abort_tran_holding_archives` ("the interrupt never reaches a newcomer"); PR Implementation ("트랜잭션 확인과 인터럽트는 트랜잭션 테이블 잠금(읽기 모드) 안에서"); author reply 4821185937 |
| C4 | The shutdown closes only the connection of the client that was seen. | safety | code comment `css_shutdown_conn_by_tran_index_and_client_id`; author reply 4798423748 |
| C5 | -1435 is written only when the abort was delivered: the seen client's connection is shut down, or the interrupt reached a loaddb worker transaction (no connection of its own). | safety | author reply 4798424650; code comment `logpb_report_tran_holding_archives` ("say that it is aborted only if it is"); `logtb_abort_tran_holding_archives` NOTE (loaddb worker) |
| C6 | Every transaction the server interrupts by the limit gets -1435, a loaddb worker's included while its session's connection is open. | safety | JIRA Specification ("중단(접속 종료 후 롤백)하고 notification을 남긴다"); PR Implementation ("loaddb 작업 트랜잭션 ... 이때도 -1435를 남기고"); author reply 4821185487. Narrowed 12-07 by review session judgment (cubrid-pr-review P41): when the session's connection is already closing, either the session's own transaction got -1435 for this load, or its client ended the load and `session_interrupt_attached_threads` interrupts the worker; the user sees the same (counterexample H6) |
| C7 | A replication client and a 2PC prepared transaction are never interrupted. | safety | JIRA Implementation; PR Implementation |
| C8 | superseded by C9 (round 1 hole H1): the PR text and the comment no longer say that the read session stays | - | round-1 sources: PR Remarks, comment "the other would hold nothing back without it"; superseded by 8319cf1b51 (comment) and the PR body of 12-07 |
| C9 | With an old write session and a read session that took its snapshot while the write was open, the write session is named and aborted first; the read session is aborted only once the write session is gone. | safety | PR Implementation (`logtb_find_tran_of_oldest_mvccid`: "읽기 세션은 그 스냅샷을 끝까지 쥐므로, 쓰기 세션이 끝난 뒤 다음 아카이브부터 지목됩니다"); PR Remarks "추가 확인"; code comment `logtb_find_tran_of_oldest_mvccid`; TC PR 5450 scenario C |
| C10 | The same kind of notice (-1433 or -1434) names a transaction again only when its count changes. | safety | JIRA Specification "알림"; PR Implementation ("같은 트랜잭션은 개수가 바뀔 때만 다시 남깁니다"); comment `logpb_report_tran_holding_archives` NOTE. Narrowed 12-07 by review session judgment (cubrid-pr-review P41): the code keeps one dedup slot per kind, and a transaction that holds both ways can be named once more with the same count under the other kind (counterexample H5, one notice line); the comment is posted as a Non-blocking inline |
| C11 | When transactions share the oldest MVCCID, its owner is named. | safety | PR Implementation (`logtb_find_tran_of_oldest_mvccid`) |
| C12 | A transaction holding archives both ways is judged by the larger count. | safety | author reply 4798424367 |
| C13 | One archive is never named. | safety | PR Implementation |

## Refinement map (model -> code)

| Model | Code | One step because |
|---|---|---|
| `cl[i]`, `kd[i]`, `tr[i]` | `tdes->client_id`, `tdes->client`/`tdes->state`, `tdes->trid` of tran index `i` | set by `logtb_assign_tran_index` / `logtb_free_tran_index` under TR_TABLE_CS write; `log_complete` gives a new trid (`logtb_get_new_tran_id`, atomic CAS) |
| `cc[i]`, `closing[i]` | the active connection entry whose `get_tran_index ()` is `i`: its `client_id`, `status == CONN_CLOSING` | changed under the active connection anchor; the entry can keep the index after the tdes is freed (trace run torn, R5 after the free) |
| `own[i]` | `tdes->mvccinfo.id` | written by the owner (`logtb_get_current_mvccid`), read racily by the finder |
| `low[i]` | `log_Gl.mvcc_table.m_transaction_lowest_visible_mvccids[i]` | atomic; `build_mvcc_info` sets it only when invalid and keeps it until `log_complete` resets it |
| `hd[i]` | archive of `tdes->head_lsa` | `prior_lsa_next_record` sets it on the first record |
| `intr[i]` | `tdes->interrupt` | `logtb_set_tran_index_interrupt`: plain store + atomic counter |
| `inh[i]` | ghost: the snapshot's lowest MVCCID is another active transaction's own MVCCID | |
| `nid`, `nw[a]` | `log_Gl.hdr.mvcc_next_id`; newest MVCCID of the vacuum block(s) of archive `a` | `get_new_mvccid` under `m_new_mvccid_lock` |
| `cur`, `del`, `syscr` | `nxarv_num`, `last_deleted_arv_num + 1`, `last_arv_num_for_syscrashes` (model archive = real + 1) | under LOG_CS |
| `vf` | archive of `vacuum_Data.keep_from_log_pageid` | plain store in `vacuum_update_keep_from_log_pageid` |
| `vc` | the vacuum master cursor (first block not handed out) | master-local |
| `bB`, `bM` | `vacuum_Data.blocked_blockid`, `vacuum_Data.blocked_oldest_visible_mvccid` | written and read only under `vacuum_Data.blocked_mutex` (8319cf1b51) |
| `MStep`/`MStepCut` | `vacuum_master_task::execute`: `update_global_oldest_visible`, the cursor loop, `is_cursor_entry_ready_to_vacuum` | master-local decision; the shared stores are MW12/MW0 |
| `MW12` | the loop's not-ready branch: `std::lock_guard` on `blocked_mutex`, then both stores | one `blocked_mutex` section |
| `MW0` | after the loop when not blocked: under `blocked_mutex`, `blocked_blockid = VACUUM_NULL_LOG_BLOCKID`, `blocked_oldest_visible_mvccid = MVCCID_NULL` | one `blocked_mutex` section |
| `MW1`, `MW2` | mutant `torn` only: the 8d6d83702b stores, MVCCID first, plain | one plain store each |
| `VacDone` | a worker finishes the first block; `vacuum_update_keep_from_log_pageid` | one plain store |
| `Fill`, `Arch`, `Ckpt` | the load's short transactions; `logpb_archive_active_log` (`nxarv_num++`); `logpb_checkpoint` (`last_arv_num_for_syscrashes`) | `Arch`/`Ckpt` under LOG_CS |
| `Arrive`, `LogRec`, `Write`, `Read`, `End`, `Leave`, `ConnClose` | `logtb_assign_tran_index` (an ordinary client with a new client id and its connection; a loaddb worker in `load_task::execute` with the client id of its session, which is registered at another index, and no connection); first log record; first MVCCID; first snapshot; `log_complete`; `logtb_free_tran_index`; `css_free_conn` | each one store of the owner (End: `complete_mvcc` then the new trid; a finder between them sees no MVCCID and the old trid, which holds nothing: the same as after End) |
| `P0` | `vacuum_first_pageid = vacuum_min_log_pageid_to_keep ()` | one plain load |
| `P13Go`/`P13Skip` | `vacuum_get_blocking_mvccid (vacuum_first_pageid)`: `blocked_mutex.lock ()`, the block compared with the page of P0, the MVCCID copied if equal, `unlock ()` (f2e1437476; 8319cf1b51 had a `std::lock_guard`, same section); `P13Skip` also when two blocks of one archive differ (`"blk"`, trace only) | one `blocked_mutex` section; no return between lock and unlock |
| `P1`, `P2Go`/`P2Skip`, `P3` | mutant `torn` only: the 8d6d83702b loads of the block, of `keep_from_log_pageid` again, of the MVCCID | one plain load each |
| `P4` | `logtb_find_tran_of_oldest_mvccid` (TR_TABLE_CS read) and the `MVCC_ID_PRECEDES` drop | TR_TABLE_CS excludes register/free; the racy MVCCID loads are taken as one scan (fault table) |
| `P5` | `logtb_find_tran_of_smallest_lsa` (TR_TABLE_CS read) | as P4 |
| `P6` | the LOG_CS section: `last_arv_num_wanted`, the two counts, the purge line, `last_deleted_arv_num` | LOG_CS |
| `R1` | `logtb_get_client_of_tran_holding_archives` (TR_TABLE_CS read) then the dedup and `er_set` of -1433/-1434 | the notification reads only the copy and the reporter's static memory |
| `R3` | `logtb_abort_tran_holding_archives`: the limit, `can_abort`, `client_id != -1`, then `TR_TABLE_CS_ENTER_READ_MODE`, the `tdes->trid`/`tdes->client_id` check, `logtb_set_tran_index_interrupt (tran_index)`, `TR_TABLE_CS_EXIT` | TR_TABLE_CS read: `logtb_free_tran_index` and `logtb_assign_tran_index` take it in write mode, so no client leaves or takes the index inside; the owner's own `log_complete` (new trid, no TR_TABLE_CS) is the accepted exception of C3 |
| `R4` | mutant `unlocked34` only: the 8d6d83702b interrupt, a later step after an unlocked check | |
| `R5` | `css_shutdown_conn_by_tran_index_and_client_id`; if it fails, `css_get_tran_index_by_client_id (names->client_id)` and `!= NULL_TRAN_INDEX && != tran_index`; then -1435 if either holds | two active-connection-anchor sections taken as one step (fault table) |
| `SessionConn` | `css_get_tran_index_by_client_id`: the first active connection entry with the client id, if `CONN_OPEN` | client ids are unique per connection entry (`css_initialize_conn`), so the first is the only one |
| `PEnd` | the call returns | |

Callers: `logpb_remove_archive_logs_exceed_limit` is called only by `log_remove_log_archive_daemon_task::execute` in SERVER_MODE (one thread; `logpb_archive_active_log` calls it only in SA_MODE), so the static dedup arrays have one writer. `vacuum_get_blocking_mvccid` has the one caller. `css_get_tran_index_by_client_id` (new in 8319cf1b51) has the one caller.
Lock order: R3 holds TR_TABLE_CS read while `logtb_set_tran_index_interrupt` takes each worker's `tran_index_lock` and the target's entry lock; develop already nests the same way (`css_change_ha_server_state` holds TR_TABLE_CS write around `logtb_slam_transaction`), and no path found takes TR_TABLE_CS under `tran_index_lock` (`css_internal_request_handler`, `css_server_external_task::execute`, `connection::worker::start_connection_close`, `log_abort_by_tdes` read). `blocked_mutex` is a leaf: nothing is taken inside it. `logtb_abort_tran_holding_archives` and `logtb_get_client_of_tran_holding_archives` are called only from `logpb_report_tran_holding_archives`; `css_shutdown_conn_by_tran_index` (killtran, HA) passes client_id -1 and keeps its old behavior.

## Properties

| Name | Kind | Claim |
|---|---|---|
| `Named` | liveness (WF purger, SF P2Go, WF master, WF VacDone, WF Leave of a closing client) | C0 |
| `AbortOnlyHolder` | invariant: at R4 the target still at the index keeps more than `Lim` and at least two archives (`Held`) | C1 |
| `NoAbortWithoutLimit` | invariant | C2 |
| `NewcomerSafe` | invariant: R4 never hits another client | C3 |
| `ConnOfSeenClient` | invariant | C4 |
| `Notice1435OnlyIfAborted` | invariant | C5 |
| `AbortIsNoticed` | invariant | C6 |
| `NoReplOrPrepared` | invariant | C7 |
| `ReaderStays` | invariant | C8 |
| `ReaderAfterWriter` | invariant | C9 |
| `NoDupNotice` | invariant | C10 |
| `OwnerNamed` | invariant | C11 |
| `LargerCount` | invariant | C12 |
| `NotOne` | invariant | C13 |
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
| checkpoint | `Ckpt` at any step |
| HA log apply | `kd = "repl"` clients (kinds cfg); the copier bound (`force_remove_log_archives = no`) is not modeled: it only lowers `last_arv_num_wanted` |
| nested statement | the catalog-read snapshot release (`logtb_release_catalog_read_snapshot`) clears `low` mid-transaction: not an action of the main spec (it only stops a transaction from holding); the trace replays it as a Tx observation |
| finder scan not atomic | the MVCCID loads of P4 are racy with their owners; taken as one step (the finder result is checked against the observed state in the trace) |
| rollback in progress | `log_abort_local` sets `TRAN_UNACTIVE_ABORTED` before the undo; until `log_complete` the transaction still holds and `can_abort` is false, as for a prepared one. The main spec's `End` is one step and the kinds cfg covers "not abortable"; `tools/normalize.py` puts the state the run logs later for the same trid just before the R1 that saw it (run `work`: R1 `ab=0` on U_OPEN after the scenario's `rollback;`) |
| R5's two anchor sections | the shutdown and the client-id lookup take the active connection anchor apart; taken as one step. What changes between them: the session connection of a loaddb worker closes (its client ended the load, and the session interrupts its own workers), so -1435 would be missing for a load its client already ended; not modeled |

Environment assumptions: no fairness on clients, the load, archives or checkpoints; `Arrive` needs the index's previous connection entry gone (`ConnClose`).

## Mutants

| Mutant (cfg) | Removes | Rejected by | Claim |
|---|---|---|---|
| `base` (mutant-base) | the whole report and abort (develop) | `Named` (liveness) | C0 |
| `torn` (mutant-torn) | the `blocked_mutex` pairing and the comparison with P0's page: the 8d6d83702b stores and loads (round-1 hole H2) | `AbortOnlyHolder` | C1 |
| `noprec` (mutant-noprec) | the `MVCC_ID_PRECEDES` drop | `AbortOnlyHolder` | C1 |
| `nokeep` (mutant-nokeep) | the block == `vacuum_first_pageid` check of `vacuum_get_blocking_mvccid` | `AbortOnlyHolder` | C1 |
| `nolim` (mutant-nolim) | the limit check | `NoAbortWithoutLimit` | C2 |
| `unlocked34` (mutant-unlocked34) | TR_TABLE_CS around the check and the interrupt: the 8d6d83702b R3 then R4 (round-1 hole H3) | `NewcomerSafe` | C3 |
| `norecheck` (mutant-norecheck) | the trid/client re-check before the interrupt | `NewcomerSafe` | C3 |
| `nocid` (mutant-nocid) | the client id match of the shutdown | `ConnOfSeenClient` | C4 |
| `always1435` (mutant-always1435) | -1435 only on a delivered abort | `Notice1435OnlyIfAborted` | C5 |
| `noworker` (mutant-noworker) | the `css_get_tran_index_by_client_id` fallback: the 8d6d83702b -1435 rule (round-1 hole H4) | `AbortIsNoticed` | C6 |
| `noemit` (mutant-noemit) | -1435 | `AbortIsNoticed` | C6 |
| `nogate` (mutant-nogate) | `can_abort` | `NoReplOrPrepared` | C7 |
| head (witness-reader-later) | - | `ReaderStays` fails at the head: the superseded claim does not hold, and the PR no longer makes it | C8 |
| `notie` (mutant-notie-order) | the owner tie-break | `ReaderAfterWriter` | C9 |
| `nodedup` (mutant-nodedup) | the dedup of `reported_trid`/`reported_num_arv_held` | `NoDupNotice` | C10 |
| `notie` (mutant-notie) | the owner tie-break | `OwnerNamed` | C11 |
| `nomax` (mutant-nomax) | the larger of the two counts | `LargerCount` | C12 |
| `one` (mutant-one) | the "two or more" threshold | `NotOne` | C13 |

## Witnesses

| cfg | Outcome reached |
|---|---|
| witness-abort-snap | a read session aborted for vacuum (-1435, kind s) |
| witness-abort-undo | a session with only a log record aborted for its rollback (-1435, kind u) |
| witness-precdrop | the finder's transaction dropped because vacuum's MVCCID precedes it (the waited-for transaction ended) |
| witness-lagskip | the purger skips because the blocked block is not where vacuum keeps from (vacuum behind) |
| witness-reader-later | the read session that took its snapshot from the open writer is aborted after the writer (C9's second half) |

Round 1's witness-dup-interval (the timer mode notes the same count again) passes under C10 as narrowed: the round-1
duplicate was a kind flip too. It is now the pass cfg `interval` (C10 with `remove_log_archive_interval_in_secs` > 0);
the old cfg is kept in `traces/8d6d83702b/`.

## Holes

Round 1 (8d6d83702b) found H1 to H4; each runtime-reproduced then (round-1 report). At f2e1437476:

| Hole | Round-1 claim | Status at the head |
|---|---|---|
| H1 | C8 (reader stays) | claim withdrawn by the author (comment and PR body of 12-07); C9 holds (`ReaderAfterWriter` in the main cfg) |
| H2 | C1 (torn read names a non-holder) | fixed: `blocked_mutex` pairing + comparison with P0's page; head-torn passes on the round-1 path's constants, mutant-torn fails |
| H3 | C3 (newcomer interrupted) | fixed: check + interrupt under TR_TABLE_CS read; head-newcomer passes, mutant-unlocked34 fails |
| H4 | C6 (loaddb worker without -1435) | fixed: `css_get_tran_index_by_client_id` fallback; head-worker passes, mutant-noworker fails |

Round 2 (f2e1437476), against the claims as first written:

| Hole | Claim | Path | Runtime | Classification |
|---|---|---|---|---|
| H5 | C10 as first written | main cfg, depth 25: T writes (head and MVCCID in archive 1); purger run 1 finds the master has not stored the block yet (P13Skip), names T by undo, -1434 with 2, aborts it; an archive made during the run wakes the purger again with the same `nxarv_num`; run 2: both paths give 2, the tie goes to the snapshot kind, -1433 with 2 | not seen in runs rd, wr, torn, newc, work | Non-blocking: one more notice line; C10 narrowed to per kind (P41); the comment at `logpb_report_tran_holding_archives` NOTE is posted inline |
| H6 | C6 as first written | head-worker, depth 26: run 1 aborts the loaddb session's own transaction (its connection is shut down); run 2 names the worker, interrupts it, the shutdown finds no connection at its index, `css_get_tran_index_by_client_id` finds the session's connection not `CONN_OPEN`: no -1435 | run work: the session transaction committed at every request (14 trids, no log record), so case (a) did not occur | not posted: (a) the session already got -1435 for this load, (b) a client that ends the load interrupts its workers (`session_interrupt_attached_threads`); C6 narrowed (P41) |

## Dead expressions

Pass cfgs reported `ArchiveHold.tla` lines unevaluated at some call site (runs of 12-07 on this spec: main, head-newcomer,
fault-cut, kinds, live, nolimit; TLC counts a parameterized operator's body per call site). Each is a branch the cfg
turns off, a mutant-only branch, or the abort path under `Lim = 0`; the table lists whole operators so that the cfgs
whose list was not read yet are covered by the same reasons.

| Lines | What | Why dead |
|---|---|---|
| ArchiveHold.tla:160, ArchiveHold.tla:161, ArchiveHold.tla:162, ArchiveHold.tla:163 | `Arrive`, the loaddb-worker branch | `Kinds` without "work" |
| ArchiveHold.tla:169, ArchiveHold.tla:170, ArchiveHold.tla:171, ArchiveHold.tla:172, ArchiveHold.tla:173, ArchiveHold.tla:174, ArchiveHold.tla:177, ArchiveHold.tla:178, ArchiveHold.tla:179, ArchiveHold.tla:180, ArchiveHold.tla:181, ArchiveHold.tla:182, ArchiveHold.tla:183, ArchiveHold.tla:184, ArchiveHold.tla:185, ArchiveHold.tla:189, ArchiveHold.tla:190, ArchiveHold.tla:191, ArchiveHold.tla:192, ArchiveHold.tla:193, ArchiveHold.tla:194, ArchiveHold.tla:195, ArchiveHold.tla:198, ArchiveHold.tla:199, ArchiveHold.tla:200, ArchiveHold.tla:201, ArchiveHold.tla:202, ArchiveHold.tla:203, ArchiveHold.tla:204, ArchiveHold.tla:205, ArchiveHold.tla:209, ArchiveHold.tla:210, ArchiveHold.tla:211, ArchiveHold.tla:212, ArchiveHold.tla:213, ArchiveHold.tla:214, ArchiveHold.tla:215, ArchiveHold.tla:216, ArchiveHold.tla:219, ArchiveHold.tla:220, ArchiveHold.tla:221, ArchiveHold.tla:222, ArchiveHold.tla:223, ArchiveHold.tla:224, ArchiveHold.tla:225, ArchiveHold.tla:226, ArchiveHold.tla:227, ArchiveHold.tla:228, ArchiveHold.tla:229, ArchiveHold.tla:230, ArchiveHold.tla:231, ArchiveHold.tla:232, ArchiveHold.tla:233, ArchiveHold.tla:242, ArchiveHold.tla:243, ArchiveHold.tla:244, ArchiveHold.tla:245, ArchiveHold.tla:246, ArchiveHold.tla:247, ArchiveHold.tla:248, ArchiveHold.tla:249, ArchiveHold.tla:250, ArchiveHold.tla:251, ArchiveHold.tla:252, ArchiveHold.tla:253, ArchiveHold.tla:254, ArchiveHold.tla:255 | `LogRec`, `Write`, `Read`, `End`, `Leave`, `ConnClose`, `Fill`, `Ckpt` | an environment action the cfg leaves out of `EnvOn` (or with no MVCCID or trid left, or no client that leaves); main and scale enable all but "fill"; head-torn and mutant-torn take `Fill` |
| ArchiveHold.tla:256, ArchiveHold.tla:257, ArchiveHold.tla:258, ArchiveHold.tla:259, ArchiveHold.tla:260, ArchiveHold.tla:261, ArchiveHold.tla:262 | `MStepAt` | under `MStepCut`: "cut" off except fault-cut; under `MStep` it runs (2,820,528 times in the main bounds) |
| ArchiveHold.tla:272, ArchiveHold.tla:273, ArchiveHold.tla:274, ArchiveHold.tla:275, ArchiveHold.tla:276, ArchiveHold.tla:323, ArchiveHold.tla:324, ArchiveHold.tla:325, ArchiveHold.tla:326, ArchiveHold.tla:327, ArchiveHold.tla:328 | `MW12`, `P13Go` | no MVCCID in the cfg (no "write"/"fill"): vacuum never stops on one, the blocked block is never set |
| ArchiveHold.tla:279, ArchiveHold.tla:280, ArchiveHold.tla:281, ArchiveHold.tla:282, ArchiveHold.tla:283, ArchiveHold.tla:285, ArchiveHold.tla:286, ArchiveHold.tla:287, ArchiveHold.tla:288, ArchiveHold.tla:289, ArchiveHold.tla:341, ArchiveHold.tla:342, ArchiveHold.tla:343, ArchiveHold.tla:344, ArchiveHold.tla:345, ArchiveHold.tla:347, ArchiveHold.tla:348, ArchiveHold.tla:349, ArchiveHold.tla:350, ArchiveHold.tla:351, ArchiveHold.tla:353, ArchiveHold.tla:354, ArchiveHold.tla:355, ArchiveHold.tla:356, ArchiveHold.tla:357, ArchiveHold.tla:358, ArchiveHold.tla:359, ArchiveHold.tla:360, ArchiveHold.tla:361, ArchiveHold.tla:363, ArchiveHold.tla:364, ArchiveHold.tla:365, ArchiveHold.tla:366, ArchiveHold.tla:367 | `MW1`, `MW2`, `P1`, `P2Go`, `P2Skip`, `P3` | mutant `torn` only |
| ArchiveHold.tla:502, ArchiveHold.tla:503, ArchiveHold.tla:504, ArchiveHold.tla:505, ArchiveHold.tla:506, ArchiveHold.tla:507, ArchiveHold.tla:508, ArchiveHold.tla:509, ArchiveHold.tla:510, ArchiveHold.tla:511, ArchiveHold.tla:512, ArchiveHold.tla:513 | `R4` | mutant `unlocked34` only |
| ArchiveHold.tla:375, ArchiveHold.tla:376, ArchiveHold.tla:377, ArchiveHold.tla:378, ArchiveHold.tla:379, ArchiveHold.tla:380, ArchiveHold.tla:381, ArchiveHold.tla:382, ArchiveHold.tla:383, ArchiveHold.tla:384, ArchiveHold.tla:385, ArchiveHold.tla:386, ArchiveHold.tla:387, ArchiveHold.tla:388 | `P4`, the branches that name a transaction | the vacuum path names nobody when no blocked block is set (cfgs without MVCCIDs) |
| ArchiveHold.tla:411, ArchiveHold.tla:412, ArchiveHold.tla:413, ArchiveHold.tla:414, ArchiveHold.tla:415, ArchiveHold.tla:416, ArchiveHold.tla:417, ArchiveHold.tla:418, ArchiveHold.tla:419, ArchiveHold.tla:420, ArchiveHold.tla:421, ArchiveHold.tla:422, ArchiveHold.tla:423, ArchiveHold.tla:424, ArchiveHold.tla:425, ArchiveHold.tla:426, ArchiveHold.tla:427, ArchiveHold.tla:428, ArchiveHold.tla:429, ArchiveHold.tla:430, ArchiveHold.tla:431, ArchiveHold.tla:432, ArchiveHold.tla:433, ArchiveHold.tla:434, ArchiveHold.tla:435, ArchiveHold.tla:436, ArchiveHold.tla:437, ArchiveHold.tla:438, ArchiveHold.tla:439, ArchiveHold.tla:440, ArchiveHold.tla:441, ArchiveHold.tla:442, ArchiveHold.tla:443 | `P6`, the develop branch and the one-transaction branch | `base` only; one transaction holding both ways needs "write" |
| ArchiveHold.tla:445, ArchiveHold.tla:446, ArchiveHold.tla:447, ArchiveHold.tla:448, ArchiveHold.tla:476, ArchiveHold.tla:477, ArchiveHold.tla:478, ArchiveHold.tla:479, ArchiveHold.tla:480, ArchiveHold.tla:481, ArchiveHold.tla:482, ArchiveHold.tla:483, ArchiveHold.tla:484, ArchiveHold.tla:490, ArchiveHold.tla:491, ArchiveHold.tla:492, ArchiveHold.tla:493, ArchiveHold.tla:494, ArchiveHold.tla:495, ArchiveHold.tla:496, ArchiveHold.tla:497, ArchiveHold.tla:498, ArchiveHold.tla:499, ArchiveHold.tla:500, ArchiveHold.tla:516, ArchiveHold.tla:517, ArchiveHold.tla:518, ArchiveHold.tla:519, ArchiveHold.tla:520, ArchiveHold.tla:521, ArchiveHold.tla:522, ArchiveHold.tla:523, ArchiveHold.tla:525, ArchiveHold.tla:526, ArchiveHold.tla:527, ArchiveHold.tla:528, ArchiveHold.tla:529, ArchiveHold.tla:530, ArchiveHold.tla:531, ArchiveHold.tla:532, ArchiveHold.tla:533, ArchiveHold.tla:534, ArchiveHold.tla:535, ArchiveHold.tla:536, ArchiveHold.tla:537, ArchiveHold.tla:538, ArchiveHold.tla:539 | `JobDone`, `Interrupt`, `R3`, `Emit1435`, `R5` | counted per call site: `Interrupt` under `R4` and the unlocked `R3` branch are mutant `unlocked34` only; with `Lim = 0` (nolimit, live) nothing is aborted, so the abort branches, `Emit1435` and `R5` never run; a cfg that never refuses at `R1`/`R3` leaves that `JobDone` call unevaluated |

## Bounds

Main: N = 2, MaxArv = 3, MaxId = 1, MaxCid = 2, MaxTr = 2, L = 0, Lim = 1, every environment action but `fill` and
`cut` (round 1's MaxTr = 3 did not finish; 8.9M distinct states at depth 20 in 12 minutes, round 2 stopped it).
Scale (scale-arv): MaxArv = 4, the rest as main. Path cfgs (head-*, mutant-*, witness-*): the constants and the
environment actions each path needs (listed in the cfg). Apalache: IndInv over the main cfg's constants.

## Trace validation

Instrumented scratch worktree `~/dev/cubrid-worktree/PR-8943-tla2` at f2e1437476 + 155 added lines (0 removed,
`tools/patch2.py`), optdebug, `libcubrid.so.11.5` sha256
`08c051546b43c811c13b5f9872b9b6aeb77c5be4e245f57e096b728befaa526e`. Server on port 1709 (claimed), 20M log
volumes, `force_remove_log_archives=yes`; `log_max_archives=1` and
`log_max_archive_size_held_by_transaction=40M`, except run `work` (`log_max_archives=0`, 30M, the reviewer's loaddb
repro). Runs `rd`, `wr`, `torn` (8 s before P13), `newc` (6 s between the check and the interrupt, inside
TR_TABLE_CS), `work` (`traces/*.log`, normalized by `tools/normalize.py`); corrupted runs by `tools/corrupt.py`.
Scenario script: `tools/scen2.sh` (its paths name the scratch dirs of the run).

## Result

2026-12-07, round 2 (f2e1437476). `RESULT: OK` — `tools/tla/tla-check --workers 8 --heap 16g`, run dir
`.git_ignored_dir/scratch/tla/archive-hold-20261207-170113-4021094` (round 1 left no RESULT line). The run dir was deleted on 2026-12-08 at the round-3 cleanup (superseded by `../archive-hold-r3/`); the table below is its record.

| cfg | states (distinct) | depth | result |
|---|---|---|---|
| main (ArchiveHold) | 6,523,379 | 41 | pass |
| scale-arv | 88,366,712 | 55 | pass (4231 s) |
| head-torn / head-newcomer / head-worker | 15,880,797 / 130,960 / 65,336 | 53 / 35 / 36 | pass |
| fault-cut / interval / kinds / live / nolimit | 101,180 / 33,686 / 218,504 / 21,988 / 40,172 | 38 / 49 / 35 / 29 / 29 | pass |
| 18 mutants | - | - | each rejected by its property |
| 5 witnesses | - | - | each reached |
| trace witnesses rd / wr / torn / newc / work | 1,720 / 1,645 / 1,188 / 1,125 / 484 | 1276 / 1184 / 1090 / 1031 / 390 | each run accepted |
| 5 reject cfgs | - | stop at 254-959 | each corrupted run refused |
| apalache-indinv | IndInv inductive over the main cfg's constants | length 1 | pass (1883 s) |

TLAPS 요청 없음. IndInv carries C4, C5, C7, C11, C12, C13 and the well-formedness conjuncts; C1, C2, C3, C6, C9, C10
are checked by TLC within the bounds only (round 1 had the same split). Apalache CTIs on the way, each an unreachable
pre-state fixed by a conjunct: client of the seen transaction (`SeenClient`), trid order (`JobTridOrder`), the seen
client's connection (`SeenConnPlace`, `WorkerNoConn`, `ConnUnique`), head-only phases (`HeadPhases`).

spec sha256 (summary.txt): `a440ffca...` ArchiveHold.tla, `da1a149a...` ArchiveHoldInd.tla, `7b380fc6...`
ArchiveHoldTrace.tla, `b15bae76...` ArchiveHoldTraceData.tla. Engine f2e1437476; trace build optdebug
`libcubrid.so.11.5` 08c05154..., f2e1437476 + 155 lines.
