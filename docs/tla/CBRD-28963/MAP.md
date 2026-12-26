# XcachePlan: a plan in the plan cache lives as long as anyone uses it, and is freed once

CBRD-28963 puts the client's plan blob and its link table into the plan cache entry, and keeps the execution context
with the entry's clones. The model follows one query (one sha1) through registration, races between preparers,
recompilation, execution (with a parallel worker), DDL, `DROP PLAN CACHE`, eviction and the unlocked dump.
A **payload** is the blob and its link table. They are owned and freed together (`XASL_STREAM.buffer`, `XASL_STREAM.linked`,
`xcache_free_stream ()`). Each is in an arena of its own in the plan pool (`xcache_alloc_block ()`, `xasl_plan_link ()`), so
any thread can free it.

The code is that of the fork branch CBRD-28929 with PR 9330 at `071f012f75` in it. Four things differ from the code that the
model of 2026-12-22 described: a deleted entry gives its plan back before it leaves the hash, the cleanup keeps no pointer to
an entry, a clone lives in an arena and is counted for the query that runs it, and a thread reclaims what it erased at once.

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | A plan, its link table and a context are never read after they are freed, and none is freed twice. | JIRA CBRD-28963 acceptance criterion 2 (no crash, no race); design.md §2 |
| C2 | Every payload has exactly one owner at any time (the preparer that received it, or one entry), so the loser of a registration frees its own and nothing leaks. | cbrd-28983 handover: free the table with the blob for the insert loser, on an error and in `xcache_entry_uninit` |
| C3 | However many sessions prepare one new statement at once, one entry of it is current. | `xcache_insert` header comment; handover (the 16-thread test) |
| C4 | An execution runs a plan made for the class's current schema: a DDL that committed leaves no entry to be found, and one that deleted the entry while the execution waited for the lock is noticed after the lock. | design.md §5 (re-check after the lock); comment in `xcache_find_xasl_id_for_execute` |
| C5 | A plan is linked before any other thread can find its entry. | JIRA CBRD-28983 comment 4781991 |
| C6 | A context is used by one execution at a time and never outlives its plan. | design.md §2, §5 (context pool); `qexec_ctx.h` |
| C7 | A re-execution allocates a context only when none is kept: a plan has no more contexts than executions at once, besides those thrown away for a reason. | JIRA CBRD-28963 acceptance criterion 3, for the part the bridge lets us check |
| C8 | Every operation ends (no deadlock, no lost turn). | liveness of any statement |
| C9 | Who did not fix an entry never reads its plan or its link table, so both can go while the entry is still in the hash. | note of `xcache_free_deleted_stream ()` |
| C10 | The memory counter of the cache holds the size of every entry that can be found, and of none that is gone. | `xcache_entry_get_entrysize ()`, `mem_size`; comment in `xcache_cleanup ()` |
| C11 | A clone is counted for a query only while that query runs it. | note of `xcache_charge_clone ()` |

Superseded: design.md's `pin_cnt` and `adaptive_flags` (JIRA comment 4782004): the entry's fix count is the pin.

## Refinement map

Files: `src/query/xasl_cache.c` unless another is named.

| Model | Code | One step because |
|---|---|---|
| `st` | the entry's place: freelist (`free`), claimed by `freelist_claim` (`claimed`), linked in the hash (`hash`), unlinked and on the retiring thread's list (`retired`) | link and unlink are one compare-and-swap in `lf_list_insert_internal` / `lf_list_delete` |
| `fix`, `mark`, `rec` | `xasl_id.cache_flag`: the count, `MARK_DELETED` (`yes`) or `DELETED_BY_ME` (`mine`), `TO_BE_RECOMPILED` / `WAS_RECOMPILED` | one 32-bit word, changed only by compare-and-swap |
| `own` | `free_data_on_uninit` | written by the inserter alone while its fix keeps the entry |
| `pay` | `stream.buffer` and `stream.linked`; 0 when they are NULL | written before the insert, and by the one process whose mark lets it delete the entry |
| `acct` | `mem_size` is in `xcache_Memory_usage_cache` | `xcache_entry_sub_mem_size ()` takes and clears it in one atomic step; the inserter adds it after the insert, while its fix keeps the entry |
| `chg` | `XASL_UNPACK_INFO.charged_bytes`, `charged_account` | the clone is its thread's own while it runs; the account is referenced until the charge is taken back |
| `grace`, `lf`, `Reclaim` | the lock-free transaction ids: `lf_freelist_transport` calls `xcache_entry_uninit` only for entries retired before every active transaction began, on the thread that retired them. `reclaim ()` does it at the end of an unfix, an invalidation or a cleanup; it does nothing for a thread that still reads the hash | `src/base/lockfree_hashmap.hpp`, `lockfree_freelist.hpp` |
| `PStart`, `slock`, `End` | the client's class locks: `pt_class_pre_fetch` takes them before the cache is looked up, the transaction keeps them | lock manager |
| `PFind`, `PMeta` | `xqmgr_prepare_query` → `xcache_find_sha1`; the reply read from the plan's meta | the fix is taken inside `xcache_compare_key` |
| `PBuild` | `xcache_alloc_block`, then `xasl_plan_accept` (validate, link) on the bytes received | the thread's own memory |
| `PClaim`, `PClaimFail` | `freelist_claim` and the filling of the entry; its failure | nobody can find the entry yet |
| `PInsert` | `insert_given`: links at the end of the list, or fixes the entry found and retires the given one | the found entry is fixed inside the comparison; retiring touches only the thread's own list |
| `POwn` | `free_data_on_uninit = true` and `xcache_entry_add_mem_size` after the insert | the entry can be found and marked before it, but not erased: the inserter has a fix |
| `PLose` | the `!inserted` branch at the end of `xcache_insert` calls `xcache_free_stream` | the thread's own memory |
| `PToBe`, `PWas`, `PSecond` | the recompile loop: mark the found entry, or let it go and insert again; mark it recompiled; unfix it | one compare-and-swap each |
| `Unfix`, `Drain`, `SFree`, `Erase` | `xcache_unfix`: the compare-and-swap; the size and the clones (under `cache_clones_mutex`); `xcache_free_deleted_stream`; `erase` | mutex; unlink. Between the mark and `erase` the entry is this transaction's alone: `XCACHE_ENTRY_DELETED_BY_ME` carries the transaction's index, so the `erase` of another thread, which looks by key, does not take it |
| `XFind`, `XLock`, `XCheck` | `xcache_find_xasl_id_for_execute`: find and fix, `lock_object`, the atomic read of the flag | |
| `XTake` | `xcache_get_clone` and the context of the clone taken, or a new one; `xcache_charge_clone` | the pool is popped under `cache_clones_mutex`; what is new, and the charge, is the thread's own |
| `XRun` | `qmgr_process_query` → `qexec_execute_query` | reads only |
| `XJoin` | `xcache_clone_fixed_entry` of a parallel worker (`px_scan_task.cpp`, `query_hash_join.c`) | one compare-and-swap; the leader waits for its workers before it ends |
| `XRetire` | `xcache_uncharge_clone`, `xcache_retire_clone` | under `cache_clones_mutex`. The flag it reads changes without the mutex; a deletion marked after the read empties the pool after this section, so the outcome is that of this step before the mark |
| `IStart` .. `ICommit` | `xcache_remove_by_oid` (class lock held), `xcache_remove_by_sha1`, `xcache_drop_all` (none): `xcache_invalidate_entries` marks each entry and empties its pool while iterating; one that nobody uses gives its plan back there (`IDrain`, `SFree`) and is erased after the iteration | the iteration is one lock-free transaction |
| `CCollect`, `CEvict`, then `Drain`, `SFree`, `Erase` | `xcache_cleanup`: copies the keys and the times of the candidates; finds the key again with `XCACHE_ENTRY_CLEANUP`, and works on the entry found | the mark is the compare-and-swap inside `xcache_compare_key` |
| `RBegin`, `RRead` | `xcache_dump`, and each invalidation check: read the key, the texts, the related objects and the size of an entry that they did not fix, inside the iterator's transaction | none of them reads `stream.buffer` or `stream.linked` (`xasl_cache.c` was read for every use of `stream.`) |
| `bad` | ghost: each kind of forbidden access | |
| `nalloc`, `ndrop` | ghost: contexts made, and contexts thrown away for a reason | |

## Properties

| Name | Kind | Claim |
|---|---|---|
| `NoBadAccess` | invariant | C1, C4 (`stale_plan`), C5 (`unlinked`) |
| `OneOwner`, `NoSecondOwner`, `NoLeak` | invariant | C2 |
| `OneCurrent` | invariant | C3 |
| `NoStaleEntry` | invariant | C4 |
| `OneHolder` | invariant | C6 |
| `KeptContexts` | invariant | C7 |
| `NoBadAccess` with the mutant `reader_reads_plan` | invariant | C9 |
| `SizeCounted` | invariant | C10 |
| `ChargedRuns` | invariant | C11 |
| `Done` | liveness, weak fairness of every started process and of reclamation | C8 |
| `IndInv` | inductive invariant; every safety property above but `NoLeak` (which speaks of the resting state) is a conjunct | C1-C7, C9-C11 |

## Fault model

| Fault | Modeled as, or why not |
|---|---|
| error return | `PBuild` (a plan refused), `PClaimFail` (no memory for an entry), `XLock` (no lock), `XTake` (unpack or context fails). After the insert `xcache_insert` has one error left, an unexpected flag on the entry being replaced; `PWas` checks it cannot happen (`unexpected_flag`) |
| interrupt / query cancel | ends an execution inside `XRun`; the clone and the fix are given back on the same path |
| lock timeout, deadlock victim | the refusal branch of `XLock` |
| conditional latch failure | no page is latched in these paths |
| OOM | as error return; a context that fails to allocate leaves the pool as it was |
| crash / `kill -9` | the cache is memory only |
| spurious wakeup | no condition wait |
| concurrent DML | reads no table; the DDL is `Ddls` |
| vacuum, checkpoint, HA log apply | nothing of the cache is on disk; a slave's DDL reaches `xcache_remove_by_oid` as `Ddls` does |
| nested statement (SP SQL from the client) | another preparer and executor in the same transaction; it fixes and unfixes its own entries |
| a preparing client that dies or stops | it holds nothing in the server before `PStart`'s request arrives; that is why nobody waits for it (see Design decision) |
| logging (`xasl_cache_logging`) | `xcache_unfix` formats the entry after its compare-and-swap when the hidden parameter is on; develop's, not changed here |

Not modeled: the request flag `RECOMPILED_REQUESTED` (it only asks a client to prepare again; `xcache_entry_set_request_recompile_flag` refuses an entry that is being recompiled), the bind-variant directory and the result cache (they move between entries under their own mutexes and hold no pointer into the plan), the counter of the kept clones
(`xcache_Memory_usage_clone`: added and taken for the same clone, whose arena is closed and so keeps its size), the end of the
cache (`xcache_finalize ()`), where `xcache_entry_uninit ()` frees plans and clones of entries that nobody deleted.

## Design decision: a loser throws its plan away, nobody waits

Several clients that prepare one new statement each compile it, and `PInsert` keeps one. The other way, one builds and
the rest wait, is not taken. The builder is a client process today: while it is stopped, every waiter would be too
(`BIND_VARIANT_RESERVE_TIMEOUT` exists for that case). What a loser costs the server is one check and one link.

When the compile moves into the server (PR 7837) the choice still gives right answers and no deadlock, but its price
moves with it: N sessions that miss on one statement at once spend N plan generations of server CPU, and hold N parse
trees, XASL trees and streams in the server's memory until each is done, of which N - 1 are thrown away. Host CPU does
not grow, since the N clients spend it today; server memory does. It is paid at the first prepare of a statement, and
again after a DDL or an eviction, never per execution. A wait would save only the plan generation: every session has to
parse and check the statement before it knows the key. Neither cost is measured yet, so the discard stays until a
measurement of overlapping compiles says otherwise.

Where to change it: `xqmgr_prepare_query`, the branch that answers "No entry found" to a lookup without a stream. It
would reserve the key there and `xcache_insert` (or the end of the builder's transaction) would give it back. The wait
must be one the lock manager sees, since a builder and a waiter may each hold a lock the other needs.

## The cleanup and the entry it removes

The cleanup once kept a pointer to each candidate. When a candidate was deleted and its key was in use again, it erased the
new entry and emptied the old one: the size of the new entry stayed in the counter for good, and a live entry that had got
the memory of the old one lost its clones. PR 9330 corrected it: the candidates are keys, and the entry that the key finds is
the one that is emptied and erased. The mutant `candidate_pointer` is the code before that. It breaks C10, and with
`xcache_free_deleted_stream ()` it would break C1 too: the plan of an entry in use would be freed.

## Mutants

| cfg | Change | Violates | Kills |
|---|---|---|---|
| `mutant-no-fix` | an execution does not count itself | `NoBadAccess` | C1 |
| `mutant-free-at-mark` | the invalidation frees the plan instead of the last user | `NoBadAccess` | C1 |
| `mutant-erase-in-use` | the invalidation erases an entry in use | `NoBadAccess` | C1 |
| `mutant-evict-in-use` | the eviction takes a fixed entry | `NoBadAccess` | C1 |
| `mutant-no-grace` | an entry is uninitialized while a reader is on it | `NoBadAccess` | C1 |
| `mutant-own-before-insert` | the given entry frees its data when it loses | `NoBadAccess` (double free) | C1, C2 |
| `mutant-loser-keeps` | the loser does not free its plan | `OneOwner` | C2 |
| `mutant-no-was-flag` | the replaced entry stays current | `OneCurrent` | C3 |
| `mutant-no-recheck` | no check after the locks | `NoBadAccess` (stale plan) | C4 |
| `mutant-no-class-lock` | a preparer holds no class lock | `NoStaleEntry` | C4 |
| `mutant-link-after-insert` | the plan is linked after the insert | `NoBadAccess` (unlinked) | C5 |
| `mutant-no-drain` | no path empties the pool | `OneHolder` | C6 |
| `mutant-never-keep` | a context is never kept | `KeptContexts` | C7 |
| `mutant-free-before-drain` | the plan of a deleted entry goes before its clones | `NoBadAccess` (context after its plan) | C1, C6 |
| `mutant-reader-reads-plan` | a reader without a fix reads the plan | `NoBadAccess` | C9 |
| `mutant-candidate-pointer` | the cleanup empties the candidate it had a pointer to | `NoBadAccess` | C1 |
| `mutant-candidate-size` | the same change | `SizeCounted` | C10 |
| `mutant-keeps-charge` | a clone goes back to the pool still counted for the query | `ChargedRuns` | C11 |
| `mutant-keeps-tobe` | the recompiler leaves the entry it replaced marked as being recompiled: the next recompiler waits for it for ever | liveness | C8 |

The flag test in `xcache_retire_clone` is not a mutant that dies: a context kept in a deleted entry is destroyed by the
last user (`xcache_unfix`), before the plan goes. The test saves the memory meanwhile.

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-loser` | a preparer finds another's plan at the insert |
| `witness-removed-in-use` | an entry is deleted while an execution runs it |
| `witness-old-plan-runs` | an execution runs an entry that was replaced |
| `witness-context-reused` | a second execution runs on the first one's context |
| `witness-reader-on-retired` | a reader is on an entry already unlinked |
| `witness-refused-after-ddl` | the check after the locks finds the entry deleted |
| `witness-worker-runs` | a parallel worker runs |
| `witness-evicted` | the eviction frees the plan of an entry |
| `witness-reader-on-freed-plan` | a reader is on an entry of the hash whose plan is gone |

## Trace validation

The build is commit `63490037df` in optdebug, with trace lines added to `src/query/xasl_cache.c` only (the diff removes no line). One
process-wide lock covers each step and its number, so the log is the order of the steps. It is taken before `cache_clones_mutex`. The log
is cut to one statement (one sha1): a thread is one process for each role, and an address of an entry is a number until it is reclaimed.
`traces/` holds the converted runs.

| cfg | Run | Steps |
|---|---|---|
| `witness-trace-recompile` | 8 sessions compile one statement again 12 times each (`/*+ RECOMPILE */`), with 4 drops of the plan cache and its dump | 2,139 |
| `witness-trace-evict` | 16 sessions, DDL, plan drop and dump, 4 sessions that fill a cache of 16 entries; a serial statement, from the server start | 2,500 |
| `witness-trace-evict-workers` | the same recording; a statement with parallel workers, from a point where it had no entry | 1,500 |
| `reject-free-before-drain` | `Drain` and `SFree` of one deletion change places | refused there |
| `reject-loser-inserted` | an insert that found another entry says that it inserted | refused there |
| `reject-was-dropped` | the mark of the replaced entry is missing | refused there |
| `reject-reclaimed-as-owner` | an entry that lost its insert is reclaimed as one that owned its plan | refused there |

- Not logged, and taken at the one place where they can happen: the class locks and the end of a transaction (`PStart`, `IStart`,
  `ICommit`, `End`), the read of the plan's meta (`PMeta`), the run (`XRun`), the turn of a recompiler to its new entry (`PSecond`).
- Not in a run: `PClaimFail` (no memory for an entry) and the refusal of `XCheck` (a DDL that commits between the lookup and the lock).
  TLC reaches both (`witness-refused-after-ddl`).
- The first trace specification refused the run of the recompilation at step 52: it let the recompiler turn to its new entry before what
  it had retired was reclaimed. In the code the reclamation is the end of the first unfix. That was an error of the trace specification.
- The trace design showed two steps of the model to be too narrow, and both are wider now: an insert that loses and an erase also touch
  the freelist (`AtFreelist`), and an invalidation can pass an entry that was linked after its iteration began (`IMark`).

## Counterexamples

- `SizeCounted` was not inductive (2026-12-27): an invalidation in `idrain` on an entry of the hash that nobody had marked took its size
  away. The code marks the entry before it drains it (`xcache_entry_mark_deleted ()`), so the first state cannot be reached: the invariant
  was too weak. `CurInv` now says that the entry is marked.
- The refused run of the recompilation: see Trace validation. No counterexample was a fault of the code.

## Result

2026-12-27, engine `63490037df` (c1). The step of c2, a context that stays with its clone, is in the model already (`XTake`, `XRetire`).

`tools/tla/tla-check --final docs/tla/CBRD-28963` printed `RESULT: OK` (50 cfgs passed), run dir `CBRD-28963-20261227-042119-3741387`.
sha256: `XcachePlan.tla` 36ed78f814d14d94, `XcachePlanTrace.tla` 8f113bc64ab856aa, `XcachePlanTraceData.tla` 2832fa52d8509d16.

| cfg | States found / distinct | Depth |
|---|---|---|
| `XcachePlan` | 14,503,090 / 3,664,126 | 52 |
| `prepare` | 83,779 / 27,398 | 36 |
| `evict` | 143,180 / 40,715 | 34 |
| `race` | 1,227,202 / 398,801 | 46 |
| `read` | 1,663,941 / 421,591 | 43 |
| `replace` | 1,809,373 / 533,702 | 49 |
| `smoke-all` | 3,872,221 / 892,616 | 44 |
| `live` (liveness) | 407,569 / 135,424 | 44 |
| `scale-preparers` | 23,204,973 / 5,660,494 | 49 |

- Inductive check: `apalache-1` to `apalache-6` passed. Together they hold every conjunct of `IndInv`. The sets of processes, entries and
  payloads are those of `CInit`.
- 19 mutants violate what they must, 9 witnesses are reached, 3 recorded runs are accepted, 4 corrupted runs are refused.
- The scale cfg is one size up from `prepare` (three preparers, four entries). No cfg is one size up from the main cfg in all its roles.
- Liveness holds inside the bounds of `live` only. TLAPS: not requested.
