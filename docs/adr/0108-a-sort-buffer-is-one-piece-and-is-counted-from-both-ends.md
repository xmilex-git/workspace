---
status: accepted
date: 2026-12-28
---

# A sort buffer stays one piece, and is counted from both ends as its rows fill it

Issue: CBRD-29477 (guava), PR 9603. It continues ADR 0099, whose rules for the limit, the policies and the growth stay as they are.

## Context

PR 9330 counted the full size of a sort buffer when the sort took it. The system gives a page only when it is written first, so only the count was early, not the memory. With `work_memory_policy=manual` and a large `sort_buffer_size` the server saw a multiple of what the sorts used, and ended statements with `-3` for memory that nobody held.

- A sort of wide rows by a short key is the plain case: the size of its buffer comes from the whole rows, but the buffer gets only the keys when the other columns are longer than 256 bytes.
- Each worker of a parallel sort takes a buffer of the full size for its part of the rows.

## Decision

1. **The buffer stays one piece of address space.** Rows grow from its low end, pointers and the slots of the normalized key from its high end. The part between them is the gap. It is not counted.
2. **The gap gets smaller in steps of 512 KB, and a step is counted before its first byte is written.** So a sort counts at most one step more at each end than it has written. A buffer of up to 1 MB is counted whole at the start.
3. **A step that the limit refuses ends the statement there**, with `-3`. What was counted goes back with the buffer, on the way that every sort leaves.
4. **Each step is growth.** Near the limit the thread sleeps for the steps it took, no longer for a whole buffer at the start. A worker of a parallel sort got one new place to sleep: between two pages of its input, where it holds none.
5. **A merge counts the whole buffer before it starts**, because its sections take all of it. The reading of a result run counts the pages that it reads.
6. **The policies do not change.** `manual` gives each sort the size that is set, whatever the limit has left. `auto` reserves the whole grant at the start, as before; only the used bytes are lower.
7. The buffer of an index build (`index_build_buffer_size`) is still counted in full at the start.

Oracle Database takes the memory of a sort as the data needs it: 1, 7.9, 31.3 and 46.9 MB for 1, 8, 32 and 48 MB of data at a fixed sort size of 64 MB (observed, 23.26 Free). CUBRID agrees in what is counted, not in the form.

## Not taken

- **Pieces, as separate blocks.** The pointers, the entries of the normalized key and the sections of a merge must each be contiguous. The building of a run, DISTINCT and the merge would change, for the same count.
- **A larger buffer with a copy.** Each pointer and each link between equal keys moves at each growth, and the old and the new buffer exist together.
- **Steps of 2 MB.** Measured beside 512 KB: about as many right results, but 4 MB counted at once for each sort and each worker.

## Known limit

When the system gives a huge page for a first write, it takes 2 MB at once. Up to 2 MB less a step can then be in use at each end before they are counted. The extents of the runtime heaps have the same limit since ADR 0099. The host of the measurements had almost no free huge page, so the effect is not measured.

## Consequences

Release, a container of 2,048 MB, limit 886 MB, `manual`, 64 MB for each operator, three rounds, develop f4df07e71b against this change. The numbers are statements with the right result; all others ended with `-3`. The server lived in every run. The third row was measured before the check at each row became smaller.

| Load | develop | this change |
|---|---|---|
| 96 sessions sort wide rows by a short key, of 192 | 64, 83, 87 | 161, 130, 153 |
| 16 sessions of hash joins beside 16 of sorts that fill their buffers, of 160 | 154, 160, 120 | 160, 160, 160 |
| 16 sessions of hash joins beside 32 of the wide sorts, of 160 | 132, 98, 100 | 158, 157, 157 |
| 96 sessions of sorts that all fill 64 MB, of 192 | 8, 6, 7 | 15, 11, 12 |

- Sorts that all fill their buffers reach the same limit as before, only later.
- The sorts use more memory now, because fewer of them end early.
- One sort alone is not slower than develop, as far as paired runs can tell: a sort that fills 64 MB +0.8 % (-1.6 to +2.5), with 4 workers -0.1 % (-0.7 to +0.4), 1,000 rows -0.1 % (-1.3 to +1.2; 95 % intervals). It executes 0.25 % more instructions at most.
- The first form of the check at each row made the sort of 1,000 rows 0.9 to 1.5 % slower. Two comparisons with values that are made before the loop do not.
- The order "counted, then written" is checked in `docs/tla/CBRD-29477/`, and on optdebug by a look at the pages of the gap at each step.

The optdebug check asks the system (`mincore ()`) whether the uncounted middle is untouched. A huge page of a neighbor can cover that middle before the buffer is allocated. The check then ended the server, although nobody wrote there (two sql shards of the first CI run). An optdebug build therefore gives the middle back to the system one time, at the allocation. A mutant that writes 8 bytes into the middle still ends the server.
