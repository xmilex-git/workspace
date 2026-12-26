# WorkAreaGrant: a grant that goes down and up, and the part of a parallel worker

Only the executor work (branch `CBRD-28929`, issue CBRD-28932) has this behavior: `docs/adr/0103`. PR 9330 (CBRD-28848) keeps its own model, `docs/tla/CBRD-28848/`.
The model has one work area that lanes share, one step for each access of a shared word. The rest of the server is the environment.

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
| C32 | safety | The manual policy raises no grant. | ADR 0103 |
| C33 | safety | After the last change and the next ask, the area is not above the part of a worker of now. | user 2026-12-27: the number of workers changes while a statement runs |
| C34 | safety | A class counts the areas that stand in it; the area is in one while it grows and in none after. | `workmem_share_target ()` |

## Refinement map

All sites are in `src/base/work_memory.c`.

| Model action / var | Code site | One step because |
|---|---|---|
| `Ask(l, w)` | `workmem_area_check_grant ()`: the load of `grant_bytes` | one relaxed load |
| `LoadWorkers(l)` | `workmem_area_get_max ()` -> `rtmem_account_get_worker_count ()` | one relaxed load of `ref_and_bound` |
| `MoveCas(l)` | `workmem_area_move_class ()` | one CAS on `counted_max_bytes` |
| `MoveCount(l)` | `workmem_count_by_max ()`, two times | one fetch-and-add on the word of a class |
| `LoadBound(l)` | the load of `global_bound` | one relaxed load; the policy is read before and only selects the branch |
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

`Part(n)` stands for `target / 2 / n`: only that it falls with n and is at least the floor is used. `calm`, `room`, `grant0`, `res0`, `wrote` are ghosts.

## Fault table

| Fault | Modeled / N/A | Reason |
|---|---|---|
| error, interrupt, KILL | modeled (`Release` at any time after the lanes are out) | every way out of an operator releases its area; the call itself has no error |
| out of memory | N/A | the call takes no memory: it moves numbers |
| worker ends while others ask | modeled (`MoveWorkers`) | |
| parameter change | modeled (`TogglePolicy`, `MoveBound`) | the target itself is constant in the model: a smaller one leaves reservations above it until the next asks, as before |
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
| `witness-up-again`, `witness-both-ways`, `witness-refused`, `witness-more-for-fewer` | | a grant goes up; one lane raises while one lowers; a raise finds no room after all; a worker ends and its part comes back |

## Result

Spec sha256 `da022ac178057deca9b612dafcfa1ef5e3c3ccebf2296a1fc898da42c228eb46`, one run of the directory with `--final` on 2026-12-27, `RESULT: OK`:

- `WorkAreaGrant` (2 lanes, 2 workers): PASS, 4,062,914 states, 518,604 distinct, depth 47.
- `WorkAreaGrant.scale-1` (operator maximum 3, step 2, 3 workers): PASS, 160,801,889 states, 16,685,575 distinct, depth 67.
- `WorkAreaGrant.apalache-indinv`: PASS.
- 13 mutants: each found by its claim. 4 witnesses: each reached.
