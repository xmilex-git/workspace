---
status: accepted
date: 2026-12-28
---

# A row source holds no page between two calls, until a reader needs no latch

Decided by the user, 2026-12-28. Issue: CBRD-28934, EPIC CBRD-28929. Scope: `src/query/exec` and the scans of heap and index.

## Decision

- **D1.** A parent pulls batches from its child. Nobody holds a page when control goes from one row source to another: not the child that returns, and not the parent that calls. Inside its own call each row source
  fixes what it wants. So a scan copies what the parent reads, then lets the page go.
- **D2.** This changes on the day when a reader can hold a page by a pin alone, without a read latch. Then a scan may keep its page until the next call, and copies nothing.
- **D3.** The code is made so that D2 changes few places (see "What keeps the change small"). No code for D2 is written before that day.
- **D4.** The push model is not built. A driver that calls `next` of the child and hands each batch to a function is the same loop as that of a parent today.

## Why no page is held today

A page fix holds a read latch (`PGBUF_LATCH_READ`). A writer of the page waits until the latch is gone. If the scan keeps the page while the parent works, the writer waits
for the parent: a join, a sort, a nested statement, a slow client. That time has no limit.

## What was measured

A prototype on this host, 2026-12-28, batches of 1,024 rows, one thread, a sum above the scan. All forms gave the same results as the row executor.
CPU time is in ns for each row read, the median of three turns; the medians of one form differ by up to 6 % between turns.

| Case | Copy of the page | Copy of the values | Page kept | Push, page kept | Row executor |
|---|---|---|---|---|---|
| Narrow rows, all pass | 18.4 | 17.6 | 16.0 | 16.0 | 36.7 |
| Narrow rows, 1 % pass | 14.9 | 12.7 | 12.4 | 12.7 | 29.2 |
| Wide rows, all pass | 35.1 | 76.4 | 31.4 | 30.6 | 413.9 |
| Wide rows, 1 % pass | 20.8 | 16.9 | 16.3 | 16.8 | 40.0 |
| TPC-H Q6 | 54.7 | 47.4 | 50.4 | 49.5 | 58.0 |
| TPC-H Q1 without GROUP BY | 137.3 | 189.7 | 131.9 | 128.1 | 217.9 |

"Copy of the values" goes on over several pages until the batch is full.

Time that the latch of a page is held, in microseconds, the range of the means of five runs:

| Case | Copy of the page | Copy of the values | Page kept |
|---|---|---|---|
| Narrow rows, all pass | 1.5 to 1.6 | 7.3 to 7.9 | 7.2 to 8.0 |
| Wide rows, all pass | 1.6 | 13.2 to 13.5 | 5.8 to 8.9 |
| Wide rows, 1 % pass | 1.6 | 3.2 to 3.3 | 3.1 |
| TPC-H Q6 | 1.8 to 1.9 | 4.2 to 4.6 | 4.4 to 4.5 |
| TPC-H Q1 without GROUP BY | 1.8 to 1.9 | 9.2 to 10.1 | 11.5 to 12.7 |

The longest single hold with the page kept was 8.2 ms. The parent here only adds numbers. A parent that does more work holds the page longer.

- To keep the page gives most for wide rows that all pass: the page copy costs 12 % more.
- For few rows that pass, and for Q6, the copy of the values is as fast as the kept page or faster. So nothing is lost there today.
- The push adds 3 % or less at 1,024 rows for each call, and 3 to 6 % at one row for each call.
- Not measured: elapsed times on a quiet host (the EPIC stopped on 2026-12-28 before that run), several threads, the wait of a writer on the same page.

## What keeps the change small

| | Rule | Where |
|---|---|---|
| a | One lifetime for the parent. The rows of a batch are valid until the next call for the child, its next open, its close_pass or its release. No parent knows where the bytes lie | head comment of `qexec_ctx.h` |
| b | One function of a scan decides how rows leave a page: copy the page, copy the values, or one copy of the variable part. `heap_rows` and the conditions do not know the choice | `rs_table_scan.c` |
| c | One function of a scan lets its page go. The function of b, close_pass and release call it. After an error or a stop, release does it | `rs_table_scan.c` |
| d | One check of the rule, in a debug build. At each open, next and close_pass, and at the return of next, the thread has as many pages fixed as when it entered the execution. The count at the enter covers a page of the caller of the statement | `qexec_check_held_pages ()` in `qexec_ctx.c` |
| e | A parent asks for a batch only through `qexec_rs_next ()` | `qexec_ctx.h` |

The rule is about the moment, not about the file. Many parts fix pages: index scans, fetches by OID, large values, DML, foreign keys, list files, the external sort. A list of the files that may do so
would be wrong at the next issue, and would not see a page that a function of the heap or the index fixes inside. The check of the moment holds for each row source, also for a later one, in each test on a debug build.

## The condition for the change

The page buffer must first give a pin without a latch:

1. **The bytes of a returned row stay as they are while the page is pinned.** Today a writer changes records in place and may compact the page. So the writer must work on a copy of the page, or it must
   not move or change the bytes of a record while another thread has a pin.
2. **A version check is not enough for a kept page.** A reader that checks a version and repeats is safe for its own walk over the page. The parent reads the rows after that check, and cannot repeat.
   So a version check removes the latch of the walk, but the scan still has to copy.
3. **Vacuum and the reuse of a page wait for the pin**, or work on a copy. Today both take the write latch, which a pin alone does not stop.
4. **The replacement of pages respects the pin.** It does so today: a page with a fix is no victim.
5. **The pin does not stop a flush or a checkpoint.** It is so today for a page with a read latch: the flush writes from a copy.
6. **A pin can outlive a request, or is given up at its end.** Fixes are kept for each thread today. A cursor goes on at the next FETCH, perhaps on another thread. So the driver lets the pages go before
   the execution stops between two requests, and rows not sent yet are copied first.

## The steps of the change

1. `page_buffer.[ch]`: the pin, with the points above, and its own model in TLA+.
2. `rs_table_scan.c`, later the index scan: one more way in the function of b, "keep the page". The batch then ends with its page. The function of c gets a call at the start of `next`.
3. `qexec_ctx.c`: `qexec_check_held_pages ()` allows a pin of a scan and still refuses a latch.
4. `qexec_ctx.h`: the text of the rule. The lifetime for the parent (a) stays word for word, so no parent changes.
5. The driver of a statement: point 6 of the condition.
6. Measure again: a kept page against the two copies, and the wait of a writer.
7. A push, only if a measurement then asks for it: the side that calls `qexec_rs_next ()` changes. The row sources below it stay.

## Consequences

- A scan pays for a copy: up to 12 % of its CPU time for wide rows that all pass.
- A writer waits for the filter and the copy of one page, never for the parent.
- A parent that wants to keep a row after the next call copies it. This is true before and after the change.
