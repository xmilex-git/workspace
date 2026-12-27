# CBRD-28848, PR 9330: who makes the bound of the work areas

`WorkBound` is the smaller form of `docs/tla/CBRD-28932/SharedBound`, for `src/base/work_memory.c` of PR 9330 (725586172d). The larger form does not cover it: there an operator that asks makes an old bound, areas have classes, and nothing is forced.

trace-exempt: one step is one access of a word that other threads change at the same time. A recorded run would need a log record for each access, and the order of the records is itself such a race. The forced orders and 200,000 rounds with 16 threads check C1 on the build instead (`## Result`).

## Claim and sources

| Claim | Kind | Statement | Source |
|---|---|---|---|
| C1 | safety | When no thread is at work on the bound, it is of the areas, the untunable memory and the target of that moment, up to the difference that is let pass; or `last_active` is 0. | user 2026-12-27: a share that is too small by accident is a defect |
| C2 | safety | One thread at a time stores the bound and the words that it is compared by. | comment in `workmem_maybe_recompute_bound ()` |
| C3 | safety | One ownership has 8 rounds at most. | `WORKMEM_BOUND_ROUNDS` |
| C4 | liveness | Nobody waits: when no more changes come, all threads end the call. | comment in `workmem_maybe_recompute_bound ()` |

Not promised: after 8 rounds the bound can be old until the next start, end or drift (`witness-left-old`). An operator that only asks does not correct it.

## Refinement map

All sites are in `src/base/work_memory.c`.

| Model action / var | Code site | One step because |
|---|---|---|
| `StartOrEnd` | the fetch-and-add of `active_workareas` in `workmem_area_acquire ()`, `workmem_area_finish_growth ()`, `workmem_area_release ()` | one atomic operation; its result is the `active` that is passed on |
| `Drift` | `rtmem_add_untunable_ex ()`, or the add to `heap_backed_used_bytes`, before `workmem_on_untunable_drift ()` | one atomic add |
| `SetTarget` | the store of `target_bytes` in `workmem_apply_config ()`, then `workmem_on_pressure ()` (`force`) | one store; the add of the mark after it is sequentially consistent |
| `LookAreas` | the load of `active_workareas` in `workmem_on_untunable_drift ()`; none: it leaves | one load |
| `LookUntunable`, `own3` | `workmem_get_non_workarea_untunable_bytes ()` | the sum of the stripes is one step: a stripe that changes later has its own thread, which looks later |
| `Load` | the load of `marks`, before the last words | one load |
| `Compare1`, `Compare2` | the loads of `last_active` and `last_untunable`, and the comparison | one load each. With `last_active` = 0, `da * 4 < prev_a` is false, so 0 always makes the bound. `boundary`: a step from or to one area or none is never let pass |
| `Mark` | the add-and-fetch of `marks` | one operation; 1 is the ownership |
| `own1`, `own2` | the loads of `target_bytes` and `active_workareas` in the loop | one load each |
| `store1`, `store2`, `StoreBound` | the three stores in the loop | one store each; only the owner stores |
| `Release` | the CAS of `marks` to 0 | one CAS; it fails when a mark has come |
| `GiveUp`, `Leave` | the two stores after the loop | one store each, in this order |

## Fault table

| Fault | Modeled / N/A | Reason |
|---|---|---|
| the owner is stopped by the scheduler | modeled (any step of the others between two of its steps) | the old bound stays for that time; nobody waits |
| pressure | modeled as `SetTarget` | it forces the bound without a comparison; the words are the same |
| parameter change | modeled (`SetTarget`) | |
| untunable memory below 0 | N/A | `workmem_get_non_workarea_untunable_bytes ()` gives 0 then, so the cast to `size_t` is safe |
| workers of a parallel query | modeled (`Threads`) | each worker has an area of its own, and calls the same functions |
| error, interrupt, KILL | N/A | the call has no error exit and no check of an interrupt; every way out of an operator releases its area |
| out of memory | N/A | the call takes no memory |
| crash, WAL, MVCC, HA, vacuum | N/A | in-memory numbers of one process |

## Mutants and witnesses

| cfg | Kills / reaches | What is wrong |
|---|---|---|
| `mutant-always-stores` | C1 | the code before (071f012f75): each thread stores what it has looked at |
| `mutant-no-owner` | C2 | a thread that finds an owner stores too |
| `mutant-no-mark` | C1 | it leaves without a mark |
| `mutant-mark-lost` | C1 | the owner leaves by a store, so a mark after its last look is lost |
| `mutant-look-of-before` | C1 | the owner stores the look that it took before it was the owner |
| `mutant-compares-first` | C1 | the marks are read after the comparison |
| `mutant-leaves-silently` | C1 | the owner leaves after its last round without `last_active` = 0 |
| `mutant-force-compares` | C1 | a change of the target compares first; the target is not one of the compared words |
| `mutant-no-limit` | C3 | the owner goes round as long as marks come |
| `witness-marked-at-the-end` | | a mark comes when the owner has stored and not left |
| `witness-target-by-the-owner` | | the target changes under a live owner, and the owner stores the bound of the new one |
| `witness-left-old` | | the known limit |

C4 has no mutant: no step of the call waits, so nothing can be taken away that it needs.

Counterexamples of a pass cfg, both model errors, corrected: the rule `boundary` was missing (`scale-2`), and `IndInv` had no range for the numbers (`apalache-indinv`).

## Result

`tla-check --final` on 2026-12-27: `RESULT: OK`, run dir `CBRD-28848-work-bound-20261227-223800-4161466`. TLAPS was not asked for.
Spec sha256: `WorkBound.tla` `6792e4ef2bf8f95e1ab353cc913b3ebe616e47adb21696685b615255040190d6`, `WorkBoundInd.tla` `e667113b4c34cf8a07fbf0824f4c58f0d13db7a916416bd65e669236a1b19fa0`.

- `WorkBound` (3 threads, 3 changes, 1 round): PASS, 112,144 states, 45,073 distinct, depth 30.
- `WorkBound.scale-1` (4 changes, 2 rounds): PASS, 1,303,021 states, 467,261 distinct, depth 40.
- `WorkBound.scale-2` (3 areas, 5 changes, a difference of 1 is let pass, 2 rounds): PASS, 47,116,135 states, 16,276,394 distinct, depth 48.
- `WorkBound.liveness-1` (2 threads, 3 changes, 1 round): PASS, 7,814 distinct. C4 is checked only inside these bounds.
- `WorkBoundInd.apalache-indinv` (3 threads, any number of areas, changes and rounds, no difference let pass): PASS.
- 9 mutants: each found by its claim. 3 witnesses: each reached.

On the build (release, target 64 MB, 16 areas beside a large one), 071f012f75 and 725586172d:

| Order | Right share | 071f012f75 | 725586172d |
|---|---|---|---|
| 16 end, the first store is held | 67,108,864 | 6,094,848 | 67,043,328 |
| 16 start, the first store is held | 3,947,580 | 33,521,664 | 3,943,725 |
| the target goes from 64 to 40 MB while a store is held | 20,971,520 | 33,521,664 | 20,938,752 |
| not forced, 200,000 rounds of 16 ends | | 4,399 too low | 0 |
| not forced, 200,000 rounds of 16 starts | | 39 too high | 0 |

An owner left after 8 rounds 6 times in the not forced rounds; no share stayed wrong.
