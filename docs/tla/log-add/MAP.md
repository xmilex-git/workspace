# LogAdd, VacBlock: the place of a log record by one atomic addition

trace-exempt: the design comes before a build that runs. An instrumented trace is owed before anybody calls the code verified.

`LogAdd`: place, slots, copy, flush with its walk, checkpoint, reader. `VacBlock`: what the walk writes for vacuum. The base is `docs/tla/log-direct`; the code is branch `exp/log-add` of the
fork xmilex-git/cubrid (a prototype). Long records, archive, TDE, HA and the redo of a restart are not in these models.

## Claim and sources
| Claim | Kind | Sentence | Source |
|---|---|---|---|
| A1 | safety | After a crash at any point the log on disk is a run of whole records, each with the address of the record before it, and an end mark at a record border | order of the session; log_applier.c:14764 stops when back_lsa is not exact |
| A2 | safety | A thread that was told that its record is durable finds it on disk | order: a commit is durable only when everything before it is |
| A3 | safety | The flush writes a page only from the slot of this page, and a page that is not on disk keeps its slot | base model C3 |
| A4 | safety | No two records have a common byte | order: one addition gives the place |
| A5 | safety | The checkpoint sees the address of each record that is before its own | logpb_checkpoint (): the look at the transactions and its record are one moment |
| A6 | safety | A reader gets the record that it asks for | base model C4 |
| A7 | liveness | Each record gets its slots and becomes durable, also when a flush fails for a while, and when the end of a page cuts the headers | order: who waits, and can the flush still go on |
| V1 | safety | No record of a block, or of a later one, has an MVCCID below the oldest one of the block, except records with an explicit MVCCID | vacuum.c:4040; upgrade_oldest_unvacuumed () vacuum.c:9636 |
| V2 | safety | The oldest MVCCID does not fall from block to block | assert at vacuum.c:6036 |
| V3 | safety | The newest MVCCID is the highest of the block | is_cursor_entry_ready_to_vacuum () vacuum.c:3721 |
| V4 | safety | Each MVCC record links to the one before it, and a block is handed over one time, when all its records are whole | vacuum.c:3969, 6756 |

## Refinement map: LogAdd (`la` = log_append.cpp, `lpb` = log_page_buffer.c)
| Model | Code | One step because |
|---|---|---|
| `a_bound` | la log_append_take_place (): the line gets last_end_lsa | one atomic store |
| `a_add` | the same: fetch_add, first and second | one atomic operation |
| `a_exact` | the same: the line gets the place | one atomic store |
| `a_own` | log_append_link () | memory of the transaction; only the checkpoint reads it |
| `a_slot` | lpb logpb_open_append_pages (), log_append_wait_free_page () | one store of the page id; the wait is a loop on two atomic loads |
| `a_unit`, `a_next`, `a_done` | logpb_write_record (), logpb_write_empty_record (); the release stores into the line | nothing protects the bytes: one unit is one step |
| `a_closed`, `a_wait` | the loop on log_append_take_place () in prior_lsa_next_record_group (), log_append_wait_gate () | atomic loads |
| `f_end`, `f_scan`, `f_plan` | log_append_get_flush_target () | the counter first, then each line: atomic loads |
| `f_walk` | log_append_walk () | under LOG_CS and walk_mutex |
| `f_rest`, `f_first`, `f_done` | logpb_flush_all_append_pages () | under LOG_CS; one page is one write |
| `k_close`, `k_open` | log_append_close_gate (), log_append_open_gate (). The code has two stores in each; who comes between them waits in log_append_get_counter () | exchange, store |
| `k_wait`, `k_scan`, `k_read` | log_append_wait_all_copied (), logpb_checkpoint () | atomic loads; the gate is closed |
| `r_line` to `r_disk` | log_append_wait_copied (), logpb_copy_page () | atomic loads; tag, copy, tag again |

## Refinement map: VacBlock
| Model | Code | One step because |
|---|---|---|
| `t_begin`, `t_end` | the MVCCID of a transaction starts and is complete | mvcc_table under its own protection |
| `t_place`, `t_copy`, `t_note` | place and copy as in LogAdd; `t_note`: RVOOS_NOTIFY_VACUUM with an explicit MVCCID | as in LogAdd |
| `m_look` | update_global_oldest_visible () | one store of the result; the computation is under its own mutex |
| `f_first`, `f_second` | logpb_flush_all_append_pages (): get_global_oldest_visible (), then log_append_get_prior_lsa () | two atomic loads in this order |
| `f_target` | log_append_get_flush_target () | LogAdd has its steps |
| `f_walk` | log_append_link_flushed (), prior_update_header_mvcc_info (), vacuum_produce_log_block_data () | under walk_mutex, one record |

## Fault table
| Fault | Answer |
|---|---|
| crash, `kill -9` | modeled: A1 and A2 are invariants of the disk in every state |
| a flush that does nothing for a while | modeled: `Fails` times |
| checkpoint | modeled, with LOG_CS, closed gate and its own flush |
| page flush, replacement | the WAL order is not modeled |
| OOM | not applicable: place, copy and walk ask for no memory |
| error return, interrupt | not applicable: a thread with a place can not give up |
| spurious or lost wakeup | the waits are loops on the condition and end after 10 ms at the latest |
| vacuum | modeled in VacBlock as the reader of the entries |
| nested statement, lock timeout, conditional latch | not applicable |
| HA log apply, archive, TDE, long records, redo of a restart at a page border | **not modeled**: owed as runs |
| the bytes inside a record | **not modeled**: a record is whole or not. The body of an empty record kept the bytes of a page that nobody wrote, and the restart took it for the end of the log, while A1 and A2 held in the model. The body is zero now (`lpb` logpb_write_empty_record). Only a scan of the log after each crash run shows this |

Fairness: every process is weakly fair. The code has the 10 ms timeout of log_append_wait_flush ().

## Counterexamples
1. `LogAdd.live`, 2026-12-26: a **hole of the first design**, found before the code ran. A thread had an empty record and a second place; its line stayed at the empty record until all was whole. The
   flush stopped there, and the thread waited for a slot that only this flush could free. Now the line moves on after each whole record. The old form is `mutant-line-stays`.
2. Thought, then confirmed as `mutant-retry-same`: when the size of a record is that of a page, a second try of the same size starts at the same offset of a page and fails again for ever.

## Mutants and witnesses
| cfg | Claim | What it changes |
|---|---|---|
| mutant-past-hole | A1 | the flush goes to the counter |
| mutant-lines-first | A1 | the lines are read before the counter |
| mutant-no-bound | A1 | no lower bound in the line before the addition |
| mutant-drop-empty | A1 | a thread with an empty record and a closed gate leaves it unwritten |
| mutant-no-tag-wait | A1 | who does not own the first byte of a page writes before the slot has the page |
| mutant-no-space-check | A3 | the slot is taken before it is free |
| mutant-own-late | A5 | the address goes into the transaction after the line is empty |
| mutant-chkpt-no-wait | A5 | the checkpoint does not wait for the lines |
| mutant-cs-waits | A7 | a thread with LOG_CS waits for a slot and does not flush |
| mutant-reader-cs-waits | A7 | the same for a reader with LOG_CS |
| mutant-line-stays | A7 | the line stays at the first record until all are whole |
| mutant-retry-same | A7 | the second place has the size of the first one: more than two tries |
| mutant-reader-no-wait | A6 | a reader does not wait for the copy |
| VacBlock mutant-end-before-bound | V1 | the counter is read before the oldest visible MVCCID |
| VacBlock mutant-newest-sample, -bound-too-early | V1 | the bound of this flush is used for records before its end |
| VacBlock mutant-min-of-block | V2 | the lowest MVCCID of the block is its oldest one |
| VacBlock mutant-newest-is-last | V3 | the last MVCCID is the newest one |
| VacBlock mutant-past-hole | V4 | the walk goes over a hole |
| witness-empty, -hole, -waited, -refused, -refused-with-empty; VacBlock witness-moved, -hole, -kept | - | outcomes that must be reachable |

## Bounds
LogAdd: pages of 3 units, a buffer of 2 pages, 2 or 3 writers with one record, one checkpoint, one reader. VacBlock: blocks of 1 or 2 records, 2 or 3 transactions, up to 3 flushes. **No inductive
invariant**: the order asks for a small model with mutants. So the directory is not verified by the rule of the skill, and TLAPS is not requested.

## Result
2026-12-26, TLC, runs of single configurations. Only LogAdd, LogAdd.ckpt, LogAdd.reader, LogAdd.live and LogAdd.scale-3 ran on the text that is here; the mutants, the witnesses and every VacBlock result are from earlier texts of the
same day. **Not complete by the rule of the skill (미완)**: no `RESULT: OK` of the whole directory, VacBlock.scale-3 has no verdict, no inductive check, no
trace of a build. `tla-check` also names dead expressions of LogAdd.scale-3 that have no reason written down. TLAPS was not requested.

| cfg | expected | result | distinct states | depth |
|---|---|---|---|---|
| LogAdd | pass | pass | 27224 | 125 |
| LogAdd.ckpt | pass | pass | 166584 | 148 |
| LogAdd.live | pass | pass | 27224 | 125 |
| LogAdd.mutant-chkpt-no-wait | violation CheckpointSeesAll | CheckpointSeesAll violated | 1523 | 14 |
| LogAdd.mutant-cs-waits | deadlock | deadlock | 65393 | 51 |
| LogAdd.mutant-drop-empty | violation DiskRecoverable | DiskRecoverable violated | 46969 | 44 |
| LogAdd.mutant-line-stays | liveness | liveness violated | 23544 | 74 |
| LogAdd.mutant-lines-first | violation DiskRecoverable | DiskRecoverable violated | 3221 | 19 |
| LogAdd.mutant-no-bound | violation DiskRecoverable | DiskRecoverable violated | 3438 | 19 |
| LogAdd.mutant-no-space-check | violation NoBadWrite | NoBadWrite violated | 26752 | 50 |
| LogAdd.mutant-no-tag-wait | violation DiskRecoverable | DiskRecoverable violated | 622790 | 57 |
| LogAdd.mutant-own-late | violation CheckpointSeesAll | CheckpointSeesAll violated | 11002 | 22 |
| LogAdd.mutant-past-hole | violation DiskRecoverable | DiskRecoverable violated | 2979 | 19 |
| LogAdd.mutant-reader-cs-waits | liveness | liveness violated | 133082 | 132 |
| LogAdd.mutant-reader-no-wait | violation NoBadRead | NoBadRead violated | 3646 | 16 |
| LogAdd.mutant-retry-same | violation TwoTries | TwoTries violated | 592 | 13 |
| LogAdd.reader | pass | pass | 163948 | 132 |
| LogAdd.scale-3 | pass | pass | 606862 | 141 |
| LogAdd.witness-empty | violation NotEmptyRecord | NotEmptyRecord violated | 384 | 11 |
| LogAdd.witness-hole | violation NotHole | NotHole violated | 360060 | 49 |
| LogAdd.witness-refused | violation NotRefused | NotRefused violated | 319 | 10 |
| LogAdd.witness-refused-with-empty | violation NotRefusedWithEmpty | NotRefusedWithEmpty violated | 1325 | 13 |
| LogAdd.witness-waited | violation NotWaited | NotWaited violated | 9021 | 29 |
| VacBlock | pass | pass | 3054484 | 47 |
| VacBlock.mutant-bound-too-early | violation OpenIsLow | OpenIsLow violated | 45094 | 21 |
| VacBlock.mutant-end-before-bound | violation OpenIsLow | OpenIsLow violated | 169391 | 25 |
| VacBlock.mutant-min-of-block | violation NeverFalls | NeverFalls violated | 290911 | 28 |
| VacBlock.mutant-newest-is-last | violation NewestIsMax | NewestIsMax violated | 23970 | 19 |
| VacBlock.mutant-newest-sample | violation OpenIsLow | OpenIsLow violated | 28659 | 20 |
| VacBlock.mutant-past-hole | violation GivenIsWhole | GivenIsWhole violated | 9242 | 17 |
| VacBlock.scale-3 | pass | **no verdict: stopped after 1800 s** | ? | - |
| VacBlock.witness-hole | violation NotHole | NotHole violated | 2085 | 13 |
| VacBlock.witness-kept | violation NotKept | NotKept violated | 3272 | 14 |
| VacBlock.witness-moved | violation NotMoved | NotMoved violated | 3556754 | 29 |

sha256 of LogAdd.tla 908354d28a75cc76..., VacBlock.tla 95dd6993669125bf... (first 16 digits).

What the model gave to the code: a thread has to move its line on after each whole record. With the line kept until the last record of a group (mutant line-stays) the flush waits for the thread and the thread for a slot of the
flush. And a second place needs room for every gap: a record as long as a page can have the same gap again without end (mutant retry-same).
