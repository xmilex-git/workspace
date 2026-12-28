# WorkAreaGrant: a grant that goes down and up, and the part of a parallel worker

Only the executor work (branch `CBRD-28929`, issue CBRD-28932) has this behavior: `docs/adr/0103`. PR 9330 (CBRD-28848) keeps its own model, `docs/tla/CBRD-28848/`.
The model has one work area that lanes share, one step for each access of a shared word. The rest of the server is the environment.
A second model, `SharedBound`, has the bound that all areas read (`global_bound`) and the threads that make it. The first model takes the bound as free, so it cannot see a wrong one.

trace-exempt: one step is one CAS on a word that other lanes change at the same time; a recorded run would need a log record for each CAS, and the order of the records is itself such a race. `WorkMemory.LanesAskAtOnce` checks C25 to C28 on the build instead (6 lanes, 300 rounds).

## Claim and sources

| Claim | Kind | Statement | Source |
|---|---|---|---|
| C25 | safety | When every lane is out of the call, the area reserves no more than its grant. | `work_memory.h`, `reserved_bytes` |
| C26 | safety | `granted_bytes` is the sum of the reservations and of what a lane has between two of its steps. | `workmem_reserve ()` |
| C27 | safety | All areas together stay within the target, except for the floors that an acquire gets whatever is left. | user 2026-12-27, ADR 0103 |
| C28 | safety | The grant stays between the floor and the maximum of the operator while the area lives. | `workmem_area_acquire ()` |
| C29 | safety | An ask in which nothing else moves gets what it wants, when the bound, the part and the target have it, whatever the grant was before. | user 2026-12-27: a grant goes up again |
| C30 | safety | An area that has ended its growth reserves nothing more, and a released one nothing at all. | `workmem_area_finish_growth ()`, `workmem_area_release ()` |
| C31 | safety | An ask that needs nothing new, or that finds no room for a step, writes neither the grant nor a reservation. | `cpp-perf-rules` PAR-01 |
| C32 | safety | The manual policy changes no grant. | ADR 0103, ADR 0099 |
| C33 | safety | After the last change and the next ask, the area is not above the part of a worker of now. | user 2026-12-27: the number of workers changes while a statement runs |
| C34 | safety | A class counts the areas that stand in it; the area is in one while it grows and in none after. | `workmem_share_target ()` |
| C35 | safety | When no thread is at work on the bound, it is of the areas and the untunable memory of that moment, up to the difference that is let pass (a quarter of the areas or of their maxima, 1 MiB of untunable memory); or it says that it is old. | user 2026-12-27: a grant that is too small by accident is a defect |
| C36 | safety | One thread at a time stores the bound and the words that it is made of. | `workmem_make_bound ()` |
| C37 | liveness | When nothing changes any more and operators ask, all threads come to an end and the bound is of that moment. An old bound does not stay. | user 2026-12-27 |
| C38 | safety | One ownership has a limited number of rounds. | user 2026-12-27; `WORKMEM_BOUND_ROUNDS` |

## Refinement map

All sites are in `src/base/work_memory.c`.

| Model action / var | Code site | One step because |
|---|---|---|
| `Ask(l, w)` | `workmem_area_check_grant ()`: the load of `grant_bytes` | one relaxed load. With the manual policy the call ends there |
| `LoadWorkers(l)` | `workmem_area_get_max ()` -> `rtmem_account_get_worker_count ()` | one relaxed load of `ref_and_bound` |
| `MoveCas(l)` | `workmem_area_move_class ()` | one CAS on `counted_max_bytes` |
| `MoveCount(l)` | `workmem_count_by_max ()`, two times | one fetch-and-add on the word of a class |
| `LoadBound(l)` | the load of `global_bound` | one relaxed load; the policy is read before, at the start of the call |
| `LookReserved(l)`, `LookGranted(l)` | `workmem_area_raise_grant ()`: `reserved_bytes`, then `workmem_get_left_bytes ()` | one load each. The untunable bytes are part of what the environment reserves; the first, cheap look only leaves earlier |
| `Raise(l)` | the CAS loop of `workmem_area_raise_grant ()` | one CAS |
| `Lower(l)`, `Trim(l)`, `TrimCas(l)`, `GiveBack(l)` | `workmem_area_lower_grant ()` | one CAS or load each; `workmem_unreserve ()` is one fetch-and-sub |
| `LoadReserved(l)`, `ReserveCas(l)` | the loop of `workmem_area_check_grant ()` | one load, one CAS |
| `Reserve(l, g)` | `workmem_reserve (0, ...)` | the CAS on `granted_bytes` fails when it changed since the load, so the load and the CAS that succeeds are one step |
| `CutLoad(l)`, `Cut(l)` | "nothing is left" | one load, one CAS |
| `LastLoad(l)` and the `last_` steps | the last `workmem_area_lower_grant ()` | as `Lower`; its CAS loop has nothing to do, as its limit is the grant itself |
| `Finish(u)`, `Release` | `workmem_area_finish_growth ()`, `workmem_area_release ()` | the header demands that no other lane is at work on the area; `mutant-end-beside-lanes` shows why |
| `MoveBound(b)` | `workmem_maybe_recompute_bound ()` by any thread | one store; the value is free, so the way it is shared out is not a premise |
| `MoveWorkers(n)` | `rtmem_worker_guard` -> `rtmem_heap_bind_account ()` by any thread | one fetch-and-add on `ref_and_bound` |
| `OtherTakes(n)`, `OtherGives` | the same functions for another area | its reservation is counted by one CAS |
| `TogglePolicy` | `workmem_apply_config ()` | one store |
| `SharedBound`: `Change(t, w, by)` | `workmem_count_by_max ()`; word 3: the stripes of the untunable memory | one fetch-and-add. An area is counted by one word, in which its class has its number and its sum |
| `MoveLeave`, `MoveEnter` | `workmem_area_move_class ()` | two fetch-and-adds |
| `Look`, `own1` to `own3` | `workmem_look_at_areas ()`, then the sum in `workmem_has_untunable_changed ()` | one load for each word. The sum of the stripes is one step: a stripe that changes later has its own thread, which looks later |
| `Load` | the load of `marks` | one load, before the last words |
| `Compare`, `JudgeAreas`, `Judge` | `workmem_have_areas_changed ()`, `workmem_has_untunable_changed ()` | one load for each word |
| `Mark` | the add-and-fetch of `marks` | one operation; 1 is the ownership |
| `Weigh`, `Store`, `StoreBound` | the body of the loop | the owner alone writes these words |
| `Release` | the CAS of `marks` to 0 | one CAS; it fails when a mark has come |
| `GiveUp`, `Leave` | the end of `workmem_make_bound ()` after the last round | a fetch-or of the lowest bit of the bound, then one store of `marks` |
| `Ask`, `Take` | `workmem_get_bound ()` | one load of the bound; one CAS of `marks` from 0 to 1. It leaves no mark: it has changed nothing |

`Part(n)` stands for `target / 2 / n`: only that it falls with n and is at least the floor is used. `calm`, `room`, `grant0`, `res0`, `wrote` are ghosts.

## Fault table

| Fault | Modeled / N/A | Reason |
|---|---|---|
| error, interrupt, KILL | modeled (`Release` at any time after the lanes are out) | every way out of an operator releases its area; the call itself has no error |
| out of memory | N/A | the call takes no memory: it moves numbers |
| worker ends while others ask | modeled (`MoveWorkers`) | |
| parameter change | modeled (`TogglePolicy`, `MoveBound`) | the target itself is constant in the model: a smaller one leaves reservations above it until the next asks, as before |
| the owner of the bound is interrupted by the scheduler | modeled (any step of the others between two of its steps) | the old bound stays for that time only (C35), nobody waits |
| pressure | N/A in `SharedBound` | it forces a store that the comparison would leave out; the mark and the last look are the same |
| crash, WAL, MVCC, HA, vacuum | N/A | in-memory numbers of one process |

## Mutants and witnesses

| cfg | Kills / reaches | What is wrong |
|---|---|---|
| `mutant-never-up` | C29 | the behavior before: a grant only goes down |
| `mutant-raise-unreserved` | C27 | a raise reserves without a look at the target |
| `mutant-no-last-lower` | C25 | the reservation is not cut when another lane has lowered the grant meanwhile |
| `mutant-lower-without-trim` | C25 | a lower leaves the reservation |
| `mutant-below-the-floor` | C28 | a lower follows the bound below the floor |
| `mutant-lost-cas-keeps` | C26 | a lost CAS keeps what was taken for it |
| `mutant-raise-after-finish` | C30 | an area that has ended its growth asks on |
| `mutant-end-beside-lanes` | C30 | the owner ends the area while a lane asks |
| `mutant-raise-blind` | C31 | the ask raises first and looks later |
| `mutant-manual-goes-up` | C32 | the manual policy raises too |
| `mutant-part-of-the-start` | C33 | the number of workers of the start is kept |
| `mutant-leaves-class-of-now` | C34 | a release leaves the class of the maximum of now, not the one it stands in |
| `mutant-move-without-cas` | C34 | two lanes move the area at once |
| `SharedBound.mutant-always-stores` | C35 | the behavior before: each thread stores what it has looked at, without an order |
| `mutant-no-owner` | C36 | a thread that finds an owner stores too |
| `mutant-no-mark` | C35 | it leaves without a mark |
| `mutant-mark-lost` | C35 | the owner leaves by a store, so a mark between its last look and its end is lost |
| `mutant-look-of-before` | C35 | the owner stores the look that it took before it was the owner |
| `mutant-compares-first` | C35 | the marks are read after the comparison, not before it |
| `mutant-number-only` | C35 | the number of the areas is compared, not each class |
| `mutant-leaves-silently` | C35 | the owner leaves after its last round and does not say that the bound is old |
| `mutant-ask-only-reads` | C37 | an operator that asks does nothing about an old bound |
| `mutant-no-limit` | C38 | the owner goes round as long as marks come |
| `witness-up-again`, `witness-both-ways`, `witness-refused`, `witness-more-for-fewer` | | a grant goes up; one lane raises while one lowers; a raise finds no room after all; a worker ends and its part comes back |
| `SharedBound.witness-marked-at-the-end`, `witness-half-of-a-bound` | | a mark comes when the owner has stored and not left; a thread compares with half of a new bound, finds no difference and leaves |
| `witness-made-by-an-ask` | | an owner has left, nothing changes any more, and an operator that asks makes the bound |

## Result

**2026-12-28, `WorkAreaGrant.tla` changed, not checked in full.** An area of the manual policy reserves nothing now, as the merge of PR 9330 has it (fork branch `wip/cbrd-28929-merge`, ec490224b6). Sha256 `aba1d04d041d`.
PASS: `WorkAreaGrant` (10,532,420 states, 1,301,016 distinct, depth 67) its 13 mutants, and `apalache-indinv`. Not run to the end on this text: `scale-1` and the 4 witnesses. The numbers of `WorkAreaGrant` below are those of the text before.

One run of the directory with `--final` on 2026-12-27, `RESULT: OK`, run dir `CBRD-28932-20261227-212320-3384983`. TLAPS was not asked for. Engine: fork e7392ce929.
Spec sha256: `WorkAreaGrant.tla` `da022ac178057deca9b612dafcfa1ef5e3c3ccebf2296a1fc898da42c228eb46`, `SharedBound.tla` `2437bca2c78009c97f96d41c5d4c5014f2f35bdd4cf65a3d4d55f949f40f9f00`.

- `WorkAreaGrant` (2 lanes, 2 workers): PASS, 4,062,914 states, 518,604 distinct, depth 47.
- `WorkAreaGrant.scale-1` (operator maximum 3, step 2, 3 workers): PASS, 160,802,105 states, 16,685,575 distinct, depth 67.
- `SharedBound` (3 threads, 3 changes, 1 round): PASS, 2,797,129 states, 1,008,929 distinct, depth 63.
- `SharedBound.scale-1` (4 changes, 2 rounds): PASS, 42,576,096 states, 14,688,853 distinct, depth 67.
- `SharedBound.scale-2` (2 areas in a class, a difference of 1 is let pass, 2 rounds): PASS, 3,533,706 states, 1,310,728 distinct, depth 59.
- `SharedBound.liveness-1` (2 threads, 3 changes, 1 round): PASS, 632,245 distinct. C37 is checked only inside these bounds.
- `WorkAreaGrant.apalache-indinv`, `SharedBoundInd.apalache-indinv` (3 threads, any number of areas, changes and rounds, no difference let pass): PASS.
- 13 and 10 mutants: each found by its claim. 4 and 3 witnesses: each reached.
