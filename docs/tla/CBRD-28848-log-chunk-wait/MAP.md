# LogChunkWait: a log record while the system gives no memory (CBRD-28848)

trace-exempt: the wait runs only when `mmap ()` is refused; the runs of the build refuse it at each call number (scratch `rtmem-gate/h7`), and compare the data after `kill -9`.

A thread must log a change of a page, and the system maps no more chunks. It drains the prior list itself and takes a chunk that comes back, or a spare one for a single record. `docs/tla/log-record-pool` has the lifetime of a chunk; this model has the waits.

## Claim and sources
| Claim | Kind | Sentence | Source |
|---|---|---|---|
| C1 | safety | No page is changed without its log record because a chunk was refused | review 6511094359 of PR 9330 |
| C2 | no deadlock | A thread that waits for a chunk gets one, whatever latch it holds: nobody it needs waits for what it holds | the same review; the design |
| C3 | safety | A chunk is used again only when all its records are back | `log_prior_inflight.cpp` |

## Refinement map (`log_prior_inflight.cpp` unless named)
| Model | Code | One step because |
|---|---|---|
| `Latch`, `Unlatch` | the page latch of the caller of `log_append_*` | a latch |
| `Alloc` | `log_prior_node_alloc ()`, `log_prior_chunk_open ()` | the open chunk is of its thread; the free list is under the pool mutex |
| `Retry` | the end of `log_prior_chunk_drain_and_get ()` and the spare chunk in `log_prior_chunk_wait ()` | two holds of the pool mutex; between them a chunk can only be missed, and the loop comes again |
| `Append1` | `prior_lsa_next_record ()` | under `prior_lsa_mutex` |
| `EnterCS`, `Take`, `Give` | `LOG_CS_ENTER`, `logpb_prior_lsa_append_all_list ()`, `LOG_CS_EXIT`; also a flush of a data page (`logpb_flush_log_for_wal ()`), thread `F` | LOG_CS in write mode; the list is taken under `prior_lsa_mutex`; the give-back is an atomic count |
| `Reclaim` | `log_prior_pool_reclaim_all ()` | the reader ids are coarser: a pinned reader keeps every chunk |
| `CkptEnter`, `CkptMutex`, `CkptEnd` | `logpb_checkpoint ()`: LOG_CS, `prior_lsa_mutex`, `LOG_START_CHKPT` and `LOG_END_CHKPT` with `LOG_PRIOR_FAIL` | the order of its two locks |
| `WorkStart`, `GiveUp`, `Post`, `MailAppend` | `bt_load_make_log_record ()` with `LOG_PRIOR_WAIT_OR_FAIL`: no spare chunk, an error after 100 drains; `bt_load_provider_post_mail ()`, `bt_load_provider_drain_mail ()` | the mailbox is under its mutex |
| `Pin`, `Unpin` | `log_get_undo_record_from_inflight ()` | it copies the record and waits for nothing |

A thread has no step while one more drain cannot change anything. The code repeats the drain and stops the server after 10,000 of them, so a state that TLC reports as a deadlock is a server that stops.

## Fault table
| Fault | Answer |
|---|---|
| OOM | modeled: every mapping is refused, for ever |
| error return | a commit on an HA master (`log_prior_reserve ()`), a replication record (`log_prior_chunk_list_alloc ()`), a record larger than one chunk (`log_prior_reserve_record ()`, before the page is changed) and the records of a 2PC prepare drain up to 100 times and then fail, like the worker of the model; they never take a spare chunk, so nobody waits for them |
| crash | the server stops without a flush of data pages, or is killed: the log is a prefix in the order of the prior list, as before |
| checkpoint, page flush | modeled |
| vacuum, recovery, concurrent DML | modifiers like the others; recovery holds LOG_CS already or takes it, as at a full prior list (`prior_lsa_wait_if_list_full ()`) |
| interrupt, lock timeout, conditional latch, spurious wakeup, HA log apply, nested statement | not applicable: nothing in the wait looks at them |

Not modeled: two records in the hand of one thread, where the second waits (`log_append_repl_sysop_end ()` on an HA master, the commit of a prepared 2PC transaction). If such threads hold every spare chunk at one time, the server stops and the recovery ends the transactions. Before the change the first refusal was a fatal error there.

## Mutants and witnesses
| cfg | claim | what it changes |
|---|---|---|
| mutant-silent-null | C1 | the code before: the caller gets no record and changes the page |
| mutant-no-spare | C2 | no chunk is kept: threads that log nothing now hold all in their open chunks |
| mutant-keep-spare | C2 | the thread keeps a spare chunk open |
| mutant-checkpoint-waits | C2 | the checkpoint waits with `prior_lsa_mutex` held |
| mutant-worker-waits | C2 | the index worker takes spare chunks for records that the leader appends later |
| mutant-drain-needs-latch | C2 | the drain needs a page latch |
| mutant-no-reclaim | C2 | the chunks that wait for readers are not looked at |
| mutant-early-reuse | C3 | a closed chunk goes back while records are out |
| witness-spare-used, witness-checkpoint-gives-up, witness-worker-gives-up | - | reachable outcomes |

## Bounds
Two modifiers with three records each, one flush, one checkpoint, one worker with a record, one reader; the scale cfgs have three modifiers, or two records for each chunk. No inductive check and no proof: the order was a small TLC model.

## Result
`tools/tla/tla-check --final`, 2026-12-26, run `CBRD-28848-log-chunk-wait-20261226-095612-851320`:

| cfg | distinct states | outcome |
|---|---|---|
| main | 17,376,145 | no violation, no deadlock |
| scale-1 | 27,103,869 | no violation, no deadlock |
| scale-2 | 1,212,704 | no violation, no deadlock |
| 8 mutants, 3 witnesses | - | each as expected |

The tool prints `RESULT: FAILED (4)`. One of the four is the missing inductive check: **it was not made**, so the claims hold for the bounds above only. Three were expressions without a `dead-ok` reason. The reasons are comments that came after the run; no expression changed.

The build was not compared with the model by traces. Its evidence is the runs that refuse the mapping at each call number.
