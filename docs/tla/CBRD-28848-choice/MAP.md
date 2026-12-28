# LimitChoice: which statements end near runtime_memory_limit

Engine 3d9efb336a (PR 9330). `runtime_memory.c` unless a row says otherwise.

## Claim and sources

| Claim | Kind | Sentence | Source |
|---|---|---|---|
| C1 | safety | A statement ends for the limit only when a scan chose it, or when its session is over the limit alone and it takes more. Its session holds no less then than at the choice. | PR body "여럿이 함께 넘었으면", ADR 0099 item 5 |
| C2 | safety | A session is killed only while the server is over its limit, and not after its client came back. A utility is never ended. | PR body, `session_kill_for_rtmem_limit ()`, `session_is_tran_eligible_for_rtmem_limit ()` |
| C3 | safety | No statement is chosen for what another one is about to give back. | PR body "끝나는 중인 호출이 곧 돌려줄 메모리", ADR 0099 |
| C4 | safety | Of several statements that are each under the limit alone one goes on, when nothing else holds memory and no memory goes back between the two reads of a scan. | discussion_r5040134279 of PR 9330, made exact here |
| C5 | safety | With the limit off no statement can be told to end and no kill waits. | PR body, `rtmem_set_limit_bytes ()` |
| C6 | liveness | The server gets under its limit, or nothing is left that it may end. | ADR 0099 item 5 |

`Rules` holds C1 to C4 (the ghost `bad` names the first broken one), `OffIsOff` is C5, `GetsUnder` is C6.
That a refused statement ends with -3 is claim R1 of `CBRD-28848-gate/RefusedEnds`.

## Refinement map

| Model | Code | One step because |
|---|---|---|
| `Begin` | `rtmem_account_alloc_and_init ()` | a parked account is used again without a lock; its owner is one thread |
| `Grow` | `rtmem_carve_extent ()`: `rtmem_add_untunable ()` | one atomic; the block is counted before the limit is looked at |
| `Look` | `rtmem_check_growth ()`, `rtmem_account_request_end ()` | the mark is written under the lock of the bucket (`~Locked`). The mark that it read may be taken back while it waits for that lock: that comes too late, as in `Tell` |
| `SeeOver`, `Tell` | `rtmem_account_must_end ()`, called by `rtmem_must_refuse ()` and `rtmem_heap_is_aborted_slow ()` | two reads: the total without a lock, then the bytes of the session under the locks |
| `Unask` | the end of `rtmem_account_must_end ()`: `rtmem_account_clear_abort_req ()` when the session holds less than when it was chosen (2026-12-28) | one atomic exchange, without the lock of the bucket. A request that a scan or a growth wrote since `Tell` is lost too; the marks stay, so the next scan asks again |
| `KeepBlock` | `rtmem_must_refuse ()` returns false | reads only |
| `Shrink`, `End` | `rtmem_return_extent ()`, `rtmem_account_release_or_park ()` | one atomic; the end takes the lock of the bucket while `g_rtmem_pressure` is set, so it waits for a scan |
| `NoAbort` | `rtmem_heap_set_no_abort ()` | one atomic |
| `SetVar` | `rtmem_session_account_is_chosen ()`, `rtmem_account_add_external_untunable ()` (`session.c`) | one thread of the session; the time between the test and the bytes is claim C17 of `CBRD-28848` |
| `Leave`, `Return` | `session_state_decrease_ref_count ()`, `session_check_session ()` | one CAS on `tran_tag` |
| `SetLimit`, `AfterZero` | `rtmem_set_limit_bytes ()`, `rtmem_recheck_cancel_aborts_if_below_limit ()` | the store, then the locks of all buckets |
| `ScanTotal` | `rtmem_periodic_check ()`, first part of `rtmem_stage2_enforce ()` | the locks of all buckets are held from here to the end of `ScanApply`; bytes change without them |
| `ScanRead` | `rtmem_scan_sum_sessions ()` and the loop over the accounts | one session is one step. The two passes over the accounts are one: the first gives only the rank |
| `ScanChoose` | from `excess` to `want_mark` | local data only |
| `ScanApply` | the second loop over the accounts | writes under the locks |
| `Drain` | `session_drain_rtmem_kills ()`, `rtmem_drain_pending_kills ()`, `session_kill_for_rtmem_limit ()` | the same daemon thread as the scan |
| `ScanAgain` | not in the code | a correction that was tried |
| `RankBefore`, `Beats` | `rtmem_scan_rank ()`, `rtmem_session_beats ()` | - |
| `Slots`, `Min`, `Delay`, `Grace`, `Eighth` | 128, 4 MiB, 2 s, 30 s, 8 | - |

## What is assumed about time

- A scan is one second after the one before it. Two scans never run at once (one daemon thread, `g_rtmem_scan_busy`).
- **A look (`SeeOver` to `Tell`) lasts less than a second**: no scan starts while a look goes on that was there at the end of the last scan. A scan that only takes marks back counts as a scan. Without this C4 does not hold with three sessions (`witness-slow-look`): a thread that stands still for more than a second between two reads ends its statement by an old choice.
- A step of the scan has no fixed length. C4 does not hold when memory goes back between the total and the accounts (`witness-torn-read`).

## Fault table

| Fault | Modeled | Reason |
|---|---|---|
| refused memory | yes | `Tell` |
| a client goes and comes back | yes | `Leave`, `Return` |
| the limit goes to 0 or to another value | yes | `SetLimit`, `AfterZero` |
| the queue of kills is full | no | the same thread empties it in each round; a session that finds no place keeps its mark and is queued by the next scan |
| two sessions of one hash value | no | they share a sum and rank higher than they should; the choice itself uses the bytes of the account |
| tunable memory apart from the rest | no | the order compares untunable bytes first; the model has one size |
| parallel workers | no | they use the account of the statement; the end of a worker is in `RefusedEnds` |
| interrupt, lock timeout, crash, vacuum, HA | no | nothing of them reads or writes these fields |

## Mutants and witnesses

| cfg | claim | what it shows |
|---|---|---|
| mutant-allocator-chooses | C1 | the thread that passes the limit ends its statement unchosen |
| mutant-shrunk-ends | C1 | a statement that has given back is ended all the same |
| mutant-marks-kept | C1 | the marks of a statement go to the next one. Two places clear them: the end and the begin; the mutant removes both |
| mutant-ends-utility | C2 | a utility is chosen |
| mutant-kill-unchecked | C2 | the queue is drained without a look at the total |
| mutant-kill-returned | C2 | a session is killed although its client came back |
| mutant-no-in-flight | C3 | what is about to come back is not taken off the excess |
| mutant-off-keeps | C5 | the change of the limit to 0 does not take the choices back |
| mutant-marks-only | C6 | a chosen session is marked and never told to end |
| witness-torn-read | C4 | the two reads of the scan with a return in between: one statement too many is chosen |
| witness-torn-resum | C4 | the total read again after the accounts does not close it: give back, then grow again |
| witness-slow-look | C4 | a look of more than a second |
| witness-lost-request | - | `Unask` takes back a request that is newer than its comparison |
| witness-told, -killed, -came-back, -began-in-scan, -gave-back, -one-told | - | the outcomes are reachable |

## Counterexamples of the correct variant

| Order | Class |
|---|---|
| two statements that hold exactly the limit each | `covered <= remaining_excess` chooses one more at equality to the byte; the claim is about sizes under the limit |
| torn read | **a described limit** (orchestrator 2026-12-24). Reproduced on a server: with 300 ms between the reads 28.8 MB went back, the server was at 75 of 80 MB, three statements were chosen and two ended with -3. Without the delay the gap is 10 us in the median, 455 us at most, and the total did not move in 99 scans. Never a wrong result |
| slow look | an assumption about time, see above |

## Traces

Instrumented optdebug build of 3d9efb336a, limit 80 MB, six sessions with `json_arrayagg ()` and session variables.
`traces/run.log` (454 events) is a normal run, `traces/torn.log` (508) one with 300 ms between the reads. Every size, age, mark and choice of
each scan is compared with the model. `Killed`, `SetLimit` and `NoAbort` are in no trace: the runs were shorter than 30 seconds, and the limit
went to 0 only outside the recorded sessions' marks (`Cancel`). Four corrupted runs are refused: another choice, a smaller size at a look, an older mark,
an end without the error.
Both runs are older than `Unask`, so their configurations use the variant `request_stays` (the request stays until the next scan). No trace holds `Unask`.

## Bounds

Two sessions, sizes to 4, limits 0, 3, 5, three changes of size each; `scale-1` four changes; `scale-2` three sessions with a table of two slots.
The liveness run has two sessions and the limits 0 and 3. **No inductive check, so this
model is not complete by the rules of the skill (미완)**: `tla-check --final` ends with this one failure. The order of the choice sums over sets
(`RECURSIVE`) and picks with `CHOOSE`; the states of IndInv are too many for TLC. Each claim holds inside these bounds only.

C4 has no mutant: its three witnesses show how it breaks.

## Result

- 2026-12-28, run dir `CBRD-28848-choice-20261228-102410-1563005`: **`RESULT: FAILED (1)`, and the one failure is "no inductive cfg"**. All 31 configurations gave what they expect.
- main: 233456 states (84715 distinct), depth 53. sessions (variables, connections that go and come): 3246286 states (1129718 distinct), depth 56. utility: 1361928 states (437371 distinct), depth 44.
- scale-1: 3336009 states (1231526 distinct), depth 65. scale-2 (three sessions): 8125879 states (2811905 distinct), depth 84. liveness: 2112164 states (735980 distinct), depth 55.
- 9 of 9 mutants caught, all witnesses reached, 2 traces accepted, 4 corrupted ones refused.
- TLAPS 요청 없음. Engine 71bafb5ee4 by reading; the traces are of an instrumented optdebug build of 3d9efb336a (`~/optdebug/CUBRID-rtmem-tla`).
- sha256 (first 16): `LimitChoice.tla` 13e10155826b04b4, `LimitChoiceTrace.tla` 12ef81b01e75f373, `LimitChoiceTraceData.tla` 6fb1dcca7b4407c5.
