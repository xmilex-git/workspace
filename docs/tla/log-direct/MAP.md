# LogDirect, MailWait: log records written straight into the log page buffer

trace-exempt: the design comes before a build that runs. The runs of the build (kill -9, slow copies, smallest buffer) are owed; an instrumented trace too, before anybody calls the code verified.

`LogDirect` has reserve, copy, completion, flush, reader and the long record. `MailWait` has the records that an index worker makes and only the leader appends. The base is 60ce5e5b5a, the code is branch `exp/log-direct` of the fork `xmilex-git/cubrid`. The model was made from commit aeaef23ce6; the rows below are read again at f5d06b6cb7.

## Claim and sources
| Claim | Kind | Sentence | Source |
|---|---|---|---|
| C1 | safety | After a crash at any point the log on disk is a run of whole records with an end mark at a record boundary | order, design goals: the flush never writes past a hole; recovery reads up to the end mark |
| C2 | safety | A thread that was told that its record is durable finds it, and all before it, on disk | order: a commit is durable only when everything before it is |
| C3 | safety | The flush never writes a slot that belongs to another page, and a page that is not on disk keeps its slot | order: buffer full means wait; DESIGN.md 3 |
| C4 | safety | A reader gets the bytes of the record that it asks for, from the buffer or from disk | order: readers of a previous version |
| C5 | no deadlock, liveness | A thread that waits for space gets it, whatever page latch it holds; the checkpoint with LOG_CS too | order: prove that the flush never needs what a waiter holds (reason D4) |
| C6 | no deadlock | A thread that has reserved waits for nothing | order, design goals |
| C7 | safety | A record longer than the buffer is written, and C1 to C4 hold during it | order: records larger than a page or than the buffer work |
| C8 | no deadlock, liveness | A record that is made and not appended keeps no space that somebody waits for | order, reason D3 |
| C9 | safety | A reader that follows the last record gets an end of log, never an old page | found by a run (4239bfb699). **Not in the model** |

## Refinement map: LogDirect (`log_append.cpp`, `lpb` = `log_page_buffer.c`)
| Model | Code | One step because |
|---|---|---|
| `w_latch`, `w_unlatch` | the page latch of the caller of `log_append_*` | a latch; each writer has its own page |
| `a_reserve` | `prior_lsa_next_record_group ()`: loop with `log_append_wait_gate ()` and `end_free_pageid` | under `prior_lsa_mutex`; the wait leaves it and starts again |
| `a_slot`, `a_publish` | `logpb_open_append_pages ()`, the store of the line, then of `prior_lsa` | under the mutex; apart because the reader and the flush read without it. At its first append a thread takes a line too (`log_append_get_slot ()`, `fetch_add` of the used count). That comes before `prior_lsa` moves, and a scan loads the count after `prior_lsa`: who sees the record sees the line. So the model gives each thread its line from the start |
| `a_unit` | `logpb_write_record ()` | nothing protects the bytes; one unit is one step |
| `a_done` | the release store that clears the line | one atomic store |
| `a_piece`, `a_whole`, `a_open` | `log_append_long_record ()`: `begin_page`, `long_lsa` cleared, wait for `nxio_lsa`, `readable_lsa` cleared; `log_append_open_gate ()` | each under the mutex |
| `f_sample`, `f_scan`, `f_plan` | `log_append_get_flush_target ()` | sample under the mutex; each line is one atomic load. The code holds the mutex for its last scan, the model does not: the model has more orders |
| `f_go`, `f_rest`, `f_first`, `f_end` | lpb `logpb_flush_all_append_pages ()` | under LOG_CS; the write of one page is one step |
| `f_long` | the same, branch of `long_lsa` | the same |
| `w_commit` | `logpb_flush_pages ()`: a commit waits for `nxio_lsa` | one atomic load |
| `d_*`, `k_*` | flush daemon; checkpoint with LOG_CS, which flushes by itself in `log_append_wait_flush ()` | LOG_CS in write mode |
| `r_prior`, `r_cap`, `r_scan` | `log_append_wait_copied ()` | atomic loads in this order |
| `r_tag`, `r_read`, `r_again`, `r_disk` | lpb `logpb_copy_page ()`, `logpb_copy_area_if_buffered ()` | tag, copy, tag again without a lock |

## Refinement map: MailWait (`btree_load.c`)
| Model | Code | One step because |
|---|---|---|
| `w_page`, `w_end` | the leaf page that the worker fills, fixed while a chain is mailed | a latch |
| `w_make` | `bt_load_make_log_record ()` | memory of the worker |
| `w_post` | `bt_load_provider_post_mail ()` | under the mutex of the provider |
| `l_loop`, `l_fix` | `bt_load_provider_drain_mail ()`: take a mail, `pgbuf_fix ()` of the mailed page | mutex; latch |
| `l_place`, `l_copy` | `prior_lsa_next_record ()`, `prior_lsa_next_record_group ()` | as in LogDirect |
| `l_own`, `l_ownc` | records of `bt_load_allocate_span_start ()` between two mails | as in LogDirect |
| `x_*` | any other transaction | as in LogDirect |
| `f_loop` | a flush of whole records | LogDirect has its steps |

## Fault table
| Fault | Answer |
|---|---|
| crash, `kill -9` | modeled: C1 and C2 are invariants of the disk in every state |
| checkpoint | modeled as a thread that appends with LOG_CS. **Not modeled**: its wait for a closed gate of another thread, and TR_TABLE_CS |
| page flush, page replacement | mutant `flush-needs-latch` shows what must not happen; WAL order itself is not modeled |
| OOM | not applicable: a normal record asks for no memory. A worker gets an error (`bt_load_make_log_record ()`), and the build fails |
| error return | a build that fails drops its mails, which hold no place; not modeled |
| spurious wakeup | the waits are loops on the condition; a step is taken only when it holds |
| lost wakeup | not modeled: the wait of the code ends after 10 ms at the latest |
| concurrent DML | modeled as writers |
| vacuum | **not modeled**: the chain is linked under the mutex, as before |
| HA log apply, log writers | **not modeled**: owed as a run |
| archive, cycle of the active log, TDE | **not modeled**: owed as runs |
| a row of records with the gate closed (more than 16 replication records) | **not modeled**; one long record with the gate closed is |
| interrupt, lock timeout, conditional latch, nested statement | not applicable: nothing here looks at them |

Fairness: writers, checkpoint, daemon, workers and leader are weakly fair. The reader has none. The mutex is one step with its section.

## Mutants and witnesses
| cfg | Claim | What it changes |
|---|---|---|
| mutant-past-hole | C1 | the flush goes to `prior_lsa` |
| mutant-scan-prior-last | C1 | the lines are read before `prior_lsa` |
| mutant-clear-before-copy | C1 | complete before the copy |
| mutant-first-page-first | C1 | the page with the old end goes first |
| mutant-no-eof | C1 | no end mark on the last page |
| mutant-ack-at-copy | C2 | a thread is told "durable" when its record is copied, before the flush |
| mutant-no-space-check | C3 | reserve without a free slot |
| mutant-wait-after-reserve | C3, C6 | reserve first, then wait for the slot |
| mutant-publish-first | C4 | `prior_lsa` moves before the line is set |
| mutant-reader-no-wait, -reader-no-recheck | C4 | the reader does not wait, or does not look at the tag again |
| mutant-tag-after-copy | C4 | the slot gets its new page after the bytes |
| mutant-flush-needs-latch | C5 | the flush needs a page latch |
| mutant-cs-holder-waits | C5 | the checkpoint waits for the daemon with LOG_CS held |
| mutant-long-as-normal, -clear-long-early | C7 | a long record is flushed like a short one |
| mutant-open-before-flush | C7, C4 | the gate opens before the long record is durable |
| MailWait mutant-place-when-made | C8 | the worker takes the place when it makes the record |
| MailWait mutant-page-of-worker | C8 | the leader needs the page that the worker fills |
| witness-parallel, -hole, -space-wait, -long-reused, -disk-read; MailWait witness-box-full, -leader-waits | - | outcomes that must be reachable |

C9 has no property and no mutant: the log of the model has no page after its end, and there is no redo. The defect was real: a restart failed when the log ended at the start of a page that nobody had opened. The code is held by runs only: a log cut at 865 ends, 48 ends of a normal stop, 300 real kills, all right after the correction.

A removed mutant: the copier switches the slot itself, before its first byte. It violates nothing, so the place of the switch is free; only the order is a guard.

## Bounds
Pages of 2 units, a buffer of 2 pages, 2 or 3 writers with one record each, one checkpoint. MailWait: 2 or 3 workers with 2 mails, a box of 1 or 2, a buffer of 1 or 2 places. A reader is only in the cfgs whose claim reads it; it changes nothing. **No inductive check**, no proof (not requested), no trace. So nothing is claimed outside these bounds.

## Result
`tools/tla/tla-check --final`, 2026-12-26, run dir `log-direct-20261226-110719-2200326`: 39 cfgs passed, 0 cfgs failed. The last line is `RESULT: FAILED (1)`: the one failure is the missing inductive cfg. So the model is 미완 by the rule of the skill. TLAPS 요청 없음.

| cfg | expected and got | distinct states | depth |
|---|---|---|---|
| LogDirect | pass | 86,169 | 88 |
| LogDirect.live | pass | 10,429 | 75 |
| LogDirect.live-long | pass | 14,632 | 106 |
| LogDirect.long | pass | 14,632 | 106 |
| LogDirect.mutant-ack-at-copy | violation DiskRecoverable | 845 | 16 |
| LogDirect.mutant-clear-before-copy | violation DiskRecoverable | 1,317 | 18 |
| LogDirect.mutant-clear-long-early | violation DiskRecoverable | 10,090 | 60 |
| LogDirect.mutant-cs-holder-waits | deadlock | 200,427 | 31 |
| LogDirect.mutant-first-page-first | violation DiskRecoverable | 5,261 | 33 |
| LogDirect.mutant-flush-needs-latch | deadlock | 56,924 | 30 |
| LogDirect.mutant-long-as-normal | violation DiskRecoverable | 3,068 | 26 |
| LogDirect.mutant-no-eof | violation DiskRecoverable | 5,882 | 35 |
| LogDirect.mutant-no-space-check | violation NoBadWrite | 159,305 | 34 |
| LogDirect.mutant-open-before-flush | violation NoBadRead | 175,054 | 61 |
| LogDirect.mutant-past-hole | violation DiskRecoverable | 842 | 16 |
| LogDirect.mutant-publish-first | violation NoBadRead | 5,567 | 19 |
| LogDirect.mutant-reader-no-recheck | violation NoBadRead | 6,230,841 | 56 |
| LogDirect.mutant-reader-no-wait | violation NoBadRead | 6,205 | 19 |
| LogDirect.mutant-scan-prior-last | violation DiskRecoverable | 926 | 16 |
| LogDirect.mutant-tag-after-copy | violation NoBadRead | 2,727,429 | 50 |
| LogDirect.mutant-wait-after-reserve | violation SlotsHeld | 4,895 | 16 |
| LogDirect.reader | pass | 239,177 | 86 |
| LogDirect.reader-long | pass | 382,000 | 117 |
| LogDirect.scale-3 | pass | 2,285,588 | 121 |
| LogDirect.scale-3long | pass | 315,226 | 139 |
| LogDirect.scale-reader | pass | 11,133,486 | 96 |
| LogDirect.two | pass | 164,916 | 83 |
| LogDirect.witness-disk-read | violation NotReadDisk | 4,933,023 | 49 |
| LogDirect.witness-hole | violation NotHoleSkipped | 160,957 | 53 |
| LogDirect.witness-long-reused | violation NotLongReused | 5,927 | 35 |
| LogDirect.witness-parallel | violation NotParallel | 1,240 | 18 |
| LogDirect.witness-space-wait | violation NotWaitedForSpace | 3,340 | 15 |
| MailWait | pass | 97,217 | 54 |
| MailWait.live | pass | 34,937 | 47 |
| MailWait.mutant-page-of-worker | deadlock | 1,844 | 18 |
| MailWait.mutant-place-when-made | deadlock | 517 | 9 |
| MailWait.scale-3 | pass | 5,736,597 | 71 |
| MailWait.witness-box-full | violation NotBoxFull | 119 | 6 |
| MailWait.witness-leader-waits | violation NotLeaderWaits | 183 | 8 |

```
a2316b957d0216a5a167d92011682b6341cf6ed2af74a1eeee568f9765f9c3c8  LogDirect.tla
212e563fa42edd5e3ec10f24202d4810e06235c23279c898bd2ab0bcc02126d5  MailWait.tla
```
