---
status: accepted
date: 2026-12-27
---

# A work area gets memory back, and the parallel workers of a statement share half of the target

Scope: only the executor work (branch `CBRD-28929`, issue CBRD-28932). ADR 0099 describes PR 9330 (CBRD-28848) and stays as it is. This decision says what differs from it in `work_memory.[ch]` and in the operators.

In PR 9330 the grant of a work area only goes down. After one short shortage an operator spills to its end, also when the memory is free again. And the area of a parallel worker has a full share of the target, so a statement with 16 workers weighs as 16 statements.

## Decision (user, 2026-12-27)

1. **A grant goes up again.** An operator that wants more than its grant gets up to `max (floor, min (its maximum, global_bound))`, when the target has room for a step of 256 KB, or for the rest up to that maximum. Before, `workmem_area_check_grant ()` only lowered it.
   - Without that room the ask writes no shared word. An operator that spills asks at every row, and all of them would fight for the line of the counters just when memory is short.
   - A buffer of fixed size (a sort, an index build) and an area that has ended its growth do not get more.
   - A hash join asks again before a lane goes to disk, for each partition buffer, and for each partition that is read back. It no longer keeps the grant of its start.
2. **The workers of a statement share half of `runtime_memory_target`.** The maximum of an area that a parallel worker acquired is `min (the maximum of the operator, target / 2 / workers)`, at least its floor. Fewer than two workers have no such limit.
   - The number of workers is read at every ask from the account of the statement (`ref_and_bound` counts the threads that are bound to it; the leader is one of them). It is stored nowhere, because workers will come and go while a statement runs. More workers: the next ask gives less. Fewer: the next ask gives more.
   - The leader of a parallel sort acquires the fixed buffers of its workers before they run, so it uses the number that it is about to start.
   - An area of the leader, as the one of a hash join that its workers share, is one area with one share.
3. **What an area cannot take goes to the others.** `global_bound` was target / areas. Now the areas whose own maximum is below an equal share take only that maximum, and the rest is shared again. Without this the half that the workers give up would stay unused. The areas are counted in five classes of their maximum, on the cache line that an acquire and a release write already.
   - **One thread at a time makes `global_bound`** (corrected 2026-12-27). Before, each thread that changed the areas stored a bound without an order. One that looked first could store last, and its bound stayed until the next change: 20 MB for an area whose share was 32 MB.
   - The first mark in a shared word is the ownership. A thread that finds an owner leaves a mark and goes on; nobody waits. The owner leaves by a CAS that fails when a mark has come, and looks again.
   - One owner has 8 rounds at most: 64 threads that came and went without a pause kept one for 1,144 rounds and 14 ms. When it leaves with a mark there, the lowest bit of the bound says that it is old. The next thread that changes something makes the bound, or the next operator that asks. An operator that asks leaves no mark, as it has changed nothing.
   - An area is counted by one write. The number of areas is the sum of the classes. The areas above the largest class are in a sixth word.
   - The bound is made again when a quarter of the areas changed, **or a quarter of what they may take**. With the number alone, a large area that ended beside many small ones left its part to nobody.
4. **`work_memory_policy=manual` does not change**: no raise, no limit for workers. The configured size counts. With PR 9330 as merged (eb2e743e12, ADR 0099; fork branch `wip/cbrd-28929-merge`, not gated) such an area reserves nothing. It is counted in the classes, so that it takes a share when the policy becomes `auto`.
5. The statement has one account for all its threads, as in ADR 0099.
6. **A hash GROUP BY measures its grant in the bytes that its groups take.** Before, it compared the grant with an estimate, which is about half of these bytes.
   - `max_agg_hash_size` still limits the estimate. The maximum of the work area is that limit in real bytes, so a table with enough memory holds as many groups as before.
   - A table over its budget asks before it evicts a group.
   - When the grant falls below the work buffers of the table by more than one buffer and a twentieth, whole buffers are emptied and given back. The newest go first. A table that was dumped gives back all of them.

## Not taken

- A smaller maximum for serial areas as a part of the target: the administrator gave the size for one operator, and it stays valid.
- A threshold for small changes of the grant: `global_bound` is made again only when the number of areas changed by a quarter, or the memory that cannot spill by 1 MiB.
- No stored bound, but a division at each ask: an operator that spills asks at every row, and would read the line that all areas write.
- A mutex, or a wait for the owner: an acquire would stop while the owner is not on a CPU.
- The degree in the thread or in the area: it would be wrong as soon as workers come and go.

## Consequences

- A parallel statement alone gets half of the target for the areas of its workers, before all of it. This counts only where the maxima of its operators add up to more.
- The next merge of PR 9330 or `develop` meets these differences. The list of functions is in the state file of the EPIC.
- Statements stay in the target now, so a statement that took more than its part before is slower. Measured on release (target 256 MB, `max_agg_hash_size` 64 MB, GROUP BY of 12 million rows to 200,000 groups, 8 workers in the parallel one, medians of 3 rounds, PR 9330 against this branch):

  | Statements at once | Time | Temp pages of one GROUP BY | Held in all, at most seen |
  |---|---|---|---|
  | 1 parallel, 4 serial: the parallel one | 1.06 to 1.21 s (+14 %) | 11,417 to 12,467 | 607 to 238 MB |
  | 1 parallel, 4 serial: a serial one | 4.65 to 4.89 s (+5 %) | 3,600 to 9,200 | the same |
  | 1 parallel, 1 serial: the parallel one | 1.20 to 1.18 s | 11,353 to 11,347 | 441 to 203 MB |
  | 1 parallel, 1 serial: the serial one | 4.47 to 2.89 s (-35 %) | 3,623 to 4,466 | the same |
  | 4 serial | 5.53 to 5.32 s | 3,700 to 12,000 | 412 to 236 MB |

- With 8 workers and 4 serial areas the part of a worker (16 MB) is above an equal share (about 14 MB), so decision 2 takes nothing from the workers there. The cost comes from decision 6 alone.
- The order of the bound costs an acquire and its release 2,173 instructions, before 1,232 (0.35 and 0.21 microseconds, one thread, median of 5). With 16 threads that do only this the pair takes 6.9 microseconds, before 7.7; with 64 on 16 cores 33, before 34. An ask of a running operator has 79 instructions, before 76.
- The concurrency is verified in `docs/tla/CBRD-28932/` (C25 to C38).
