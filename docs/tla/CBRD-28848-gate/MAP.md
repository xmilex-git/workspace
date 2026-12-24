# GrowthGate: growth near the runtime memory limit

The choice of the statements that end (C4) has its own model now, `docs/tla/CBRD-28848-choice/LimitChoice`, with traces. This one stays for C1 to C3.

trace-exempt: no run of the server was recorded against this model. The counters have no event log; the same behaviour was measured on servers in a 2048 MB cgroup (PR 9330) and not replayed here.

## Claim and sources
| C1 | a statement that may fail never holds more than the limit alone | `rtmem_must_refuse ()` |
| C2 | no thread sleeps with a page another thread may wait for | `workmem_pay_growth_debt ()`, `pgbuf_has_only_own_new_pages ()` |
| C4 | a statement ends only if it is over the limit alone, or if a scan chose it and it holds no less since; a server that goes over its limit between two scans ends no one else | `rtmem_periodic_check ()`, `rtmem_account_must_end ()` |
| C3 | a refused block does not stay counted; work that may not fail is never refused; a new statement owes no sleep | `rtmem_heap_alloc_slow ()`, `rtmem_qctx_alloc ()`, `rtmem_heap_bind_account ()` |

`Take` is a block that may be refused: one with a mapping of its own, over about 1 MB, or a work buffer. The extents for smaller blocks are never refused; what they add beyond C1 is bounded by the next interrupt check, not by this model.

## Refinement map
| Model | Code |
|---|---|
| `Take`, `Read`, `Decide` | the block is added to the stripe of the thread, the stripes are summed without a lock, then the block is kept or given back |
| `Scan` | `rtmem_periodic_check ()`, once a second: over the limit it marks the largest (`rtmem_stage2_enforce ()`), under it it takes all marks back; no allocation does either |
| `marked`, `markedAt`, `StopMarked` | the marks, the size then, and the check that ends a marked statement that has not shrunk |
| `Shrink` | a statement that frees a part of its memory and goes on |
| `cause` | not in the code: why a statement ended, for G6 |
| `debt`, `Sleep`, `Wake` | `growth_debt_usecs`, `growth_waits_scan`, `workmem_pay_growth_debt ()` |
| `page` = "own" | a page of a temporary file that the thread allocated and holds since (`PGBUF_HOLDER.is_new_page`) |
| `page` = "shared" | every other page: of the database, or of a list that is read, which may be a cached result |
| `Exempt` | threads `rtmem_must_refuse ()` never refuses |

## Mutants and witnesses
| cfg | claim | what it shows |
|---|---|---|
| mutant-alone-passes | C1 | a statement over the limit alone that is not refused passes it (G1) |
| mutant-no-undo | C3 | a refused block that stays counted (G3) |
| mutant-sleep-with-page | C2 | sleeping where the memory is taken holds a page (G2) |
| mutant-debt-kept | C3 | a debt left to the next statement (G5) |
| mutant-allocator-chooses | C4 | the thread that goes over the limit ends its statement at once, unchosen (G6): the code before 2026-12-23 marked and ended in two steps of the same growth |
| mutant-shrunk-ends | C4 | a marked statement that has given memory back is ended all the same (G6) |
| witness-marked, witness-error, witness-sleep, witness-own-page | - | a statement is marked, one ends with an error, one sleeps, one sleeps with the page it writes |

## Result
- Date: 2026-12-23. The six mutants gave the violations they expect. The main configuration did not run to the end and is not a result; no more runs were made (user, 2026-12-23). The table of the scan, which has 128 slots, and what a statement that was asked to end is about to give back are not in the model.

# RefusedEnds: a statement that was refused memory ends with an error

trace-exempt: no run of the server was recorded against this model. The same interleaving (the abort taken back right after the refusal) is made on a server by the breakpoint shim `trapabort.cpp` (PR 9330).

## Claim and sources
| Claim | Sentence | Code |
|---|---|---|
| R1 | a statement that was refused memory or told to stop does not succeed, whatever happens to the abort afterwards | `rtmem_must_refuse ()`, `rtmem_heap_is_aborted_slow ()`, `qexec_must_fail ()` |
| R2 | no NULL that stands for a refused value reaches the client or stays in a table | `qexec_must_fail ()` before `xtran_server_end_topop ()` |
| R4 | an increment of `SELECT INCR ()` that was committed is one of a statement that is not refused afterwards | `qexec_execute_selupd_list ()`, `rtmem_heap_set_no_abort ()` |
| R3 | the error does not reach the next statement, which uses the same account | `rtmem_account_release_or_park ()`, `rtmem_account_alloc_and_init ()` |
| L1 | a statement that is marked ends | - |

## Refinement map
| Model | Code |
|---|---|
| `abort`, `Stage2`, `Cancel` | `abort_req`, `rtmem_stage2_enforce ()`, `rtmem_cancel_all_aborts_locked ()` |
| `SeeAbort`, `Mark`, `GiveBack` | the three steps of a refusal: the abort is read, `RTMEM_ACC_FLAG_MUST_FAIL` is set, the block goes back and the caller has NULL and -3 |
| `Told` | an interrupt poll that clears (`is_told`) |
| `Seen` | a poll that does not clear (`logtb_is_interrupted_tran ()` with `clear = false`, `hjoin_ht0_build_stopped ()`): no mark stays, each caller sets an error and stops. The error of a worker comes to the leader with the join |
| not in the model | the call of a PL routine that ends with its statement (`c31499c909`) |
| `null` | a caller that goes on after the failure (`pr_clone_value ()` unchecked) |
| `SetNoAbort`, `KeepIncr` | `rtmem_heap_set_no_abort ()`, then `qexec_must_fail ()`, then `log_sysop_commit ()` of the increment |
| `Check`, `Keep` | `qexec_must_fail ()` after the workers ended, then the rows stay |
| `NextStatement` | the account parked in the thread and used again |

## Mutants and witnesses
| cfg | claim | what it shows |
|---|---|---|
| mutant-cancel-clears | R1 | the code of e87c547a14: taking the abort back also forgets the refusal |
| mutant-told-unmarked | R1 | only refusals leave the mark, an interrupt that a caller drops does not |
| mutant-seen-goes-on | R1 | a caller that saw the abort without a mark goes on |
| mutant-check-before-join | R1 | the leader looks before the worker ended |
| mutant-stay-before-check | R2 | the rows stay before the look |
| mutant-incr-unchecked | R4 | the increment is committed without a look at the mark |
| mutant-incr-abortable | R4 | the account can still be refused after the commit |
| witness-kept-under-abort | - | a statement that kept its increment succeeds although Stage 2 chose it |
| mutant-mark-kept | R3 | the mark is left in the account of the next statement |
| witness-cancelled-refusal, witness-next-succeeds, witness-worker-refused | - | a refusal whose abort was taken back fails; the next statement succeeds; a refused worker ended without an error of its own |

## Result
- 2026-12-24, engine 3d9efb336a: main PASS (1,100 distinct states, with L1), scale-1 PASS (4 statements, 2,200), 8 of 8 mutants caught, 4 of 4 witnesses reached, inductive invariant (Apalache) PASS
- Not covered: work that may not be interrupted (never refused), the seconds until a statement that goes on after a refusal looks at the mark.

# WorkAreaReserve: what the work areas reserve of the runtime memory limit

trace-exempt: no run of the server was replayed against this model. An instrumented build writes the events (`Acquire`, `Swap`, `Left`, `Spill`, `Lower`, `Cut`, `Finish`, `Release`), but there is no trace spec yet.

Engine 3d9efb336a, `work_memory.c`. Rewritten on 2026-12-24: the bound moves, the limit goes off and on, an area without a heap counts itself, and each lane looks at the grant after its own write.

## Claim and sources
| C1 | the sum of the reservations is exactly what the areas hold, whatever lanes grow one area at once (R1) | `workmem_reserve ()`, `workmem_area_check_grant ()`, `workmem_area_release ()` |
| C2 | what an area uses is reserved, and an area that has stopped growing reserves no more than it uses (R3, R4) | `workmem_area_finish_growth ()` |
| C3 | an area is never more than one step ahead of its use: an operator that is allowed 64 MB and needs 2 MB does not take 64 MB from the others (R6) | `workmem_area_acquire ()` |
| C4 | when no lane is on its way, an area reserves no more than its grant, also after the bound went down (R7) | `workmem_area_check_grant ()`, `workmem_area_lower_grant ()` |
| C5 | an operator goes to disk only when there is no room (R5), and the areas together pass the limit by their floors at most (R2) | `workmem_reserve ()` |

## Refinement map
| Model | Code | One step because |
|---|---|---|
| `Acquire` | `workmem_area_acquire ()`: the floor is reserved, the grant is up to the share | one thread owns a new area |
| `Reserve` | `workmem_reserve ()`: want + max (want / 4, 256 KB) | one CAS on `g_wm_grant.granted_bytes` |
| `Swap` | the CAS on `reserved_bytes` of the area; the loser gives back | one CAS |
| `Left`, `Spill` | nothing is left: `reserved_bytes` is read again, then the grant goes down to it | a load and a CAS |
| `Look`, `Lower`, `Cut`, `Give` | the look at the grant after the own write, `workmem_area_lower_grant ()` | a load, and one atomic for the grant, the reservation and the counter |
| `SetBound`, `Toggle` | `workmem_maybe_recompute_bound ()`, `rtmem_set_limit_bytes ()` | one store |
| `Finish`, `Release` | `workmem_area_finish_growth ()`, `workmem_area_release ()` | the lanes have ended |

## Mutants and witnesses
| cfg | claim | what it shows |
|---|---|---|
| mutant-reserve-all | C3 | the whole ceiling is reserved at the start (the review: 16 of 16 builds spilled) |
| mutant-finish-keeps | C2 | a finished build keeps its reservation to the end of the query |
| mutant-loser-keeps | C1 | the loser of the CAS keeps the bytes it did not get |
| mutant-release-grant | C1 | the release subtracts the grant, not the reservation |
| mutant-cut-twice | C1 | what is cut goes back two times |
| mutant-no-look | C4 | no look at the grant after the own write: an area keeps more than its grant |
| witness-both-grown, witness-short | C5 | two areas grow; one is refused a step |

The second read of `reserved_bytes` in `Left` guards no claim: without it (a mutant until 2026-12-24) every property holds, because `Look` corrects the area. It only saves a needless spill.
C5 has no mutant of its own.

## Result
- 2026-12-24, engine 3d9efb336a: main PASS (85,558,089 states, 13,260,300 distinct, depth 59), scale-1 PASS (106,724,899, 16,365,900 distinct, depth 81), 6 of 6 mutants caught, 2 of 2 witnesses reached, inductive invariant PASS (Apalache). Run dirs `CBRD-28848-gate-20261224-212535-3450220` and, for scale-1 with its header line, the run of 21:36.
- main: Cap 4, OpMax 3, the bound moves and the limit goes off and on. scale-1: Cap 5, OpMax 4, only the bound moves.

# BindHistory: the bind values that a transaction keeps for the lock logs

trace-exempt: no run of the server was recorded against this model.

## Claim and sources
| C1 | another thread that prints the bind values of a transaction never reads a freed block | `qmgr_keep_bind_values_for_logs ()`, `lock_event_log_*`, `logtb_clear_tdes ()` |

## Refinement map
| Model | Code |
|---|---|
| `Write`, `Publish` | the block is written to its end, then its address is stored |
| `Lock` | `lock_event_set_xasl_id_to_entry ()`: the entry of a lock notes the index of the values |
| the reader | it finds the entry on the lock resource and holds the mutex of the resource while it prints |
| `Unlock`, `Free` | `lock_unlock_all ()`, then the end of the transaction frees the block |

## Mutants and witnesses
| cfg | claim | what it shows |
|---|---|---|
| mutant-free-first | C1 | the block is freed before the locks go |
| mutant-lock-first | C1 | a lock is taken before the values are kept |
| witness-printed | - | the values of the second transaction are printed |

## Result
- 2026-12-24, engine 3d9efb336a: main and scale-1 PASS, 2 of 2 mutants caught, the witness reached, inductive invariant (Apalache) PASS. A lock that stays after the commit of a holdable cursor is as on develop.
