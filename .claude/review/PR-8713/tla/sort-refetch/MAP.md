# SortRefetch — PR 8713 (CBRD-28244) at b39d5def74

Model of one BCB of `src/storage/page_buffer.c` under the sort output phase's re-fetch of an original tuple
(`list_file.c` `qfile_put_next_sort_item ()`): the PR head fixes with `qmgr_get_old_page_read_only ()` ->
`pgbuf_fix (OLD_PAGE, PGBUF_LATCH_READ, PGBUF_UNCONDITIONAL_LATCH)` and frees with `qmgr_free_old_page ()` ->
`pgbuf_unfix ()`; the merge-base (e3bbe664b5) used `pgbuf_simple_fix (need_fix = true)` / `pgbuf_simple_unfix ()`
(Mutant = "simple"). Engine worktree: `~/dev/cubrid-worktree/pr8713-review` (detached at the PR head).

## Claim and sources

| Claim | Kind | Sentence | Source |
|---|---|---|---|
| C1 | safety | No BCB is left in the VOID zone with no fix, no latch and no direct-victim assignment after a re-fetch (it would never be offered as a victim again). | CBRD-28244 Expected Result 1 ("lru1+lru2+lru3 이 1024로 돌아온다"); CBRD-28226 Expected Result; PR Purpose 1 |
| C2 | safety + deadlock freedom | A re-fetch mixed with ordinary READ and WRITE fixes of the same page leaves no latch on an unfixed BCB, never lets a read overlap a write, and never spins in `pgbuf_latch_bcb_upon_fix ()`'s idle path. | CBRD-28244 Expected Result 2 ("혼용 시 스핀·래치 누수가 없다"); PR Purpose 2 |
| C3 | safety | A re-fetch reads the page it asked for, never a frame reused for another page, and a BCB it holds is never handed to a direct-victim waiter (`pgbuf_get_direct_victim ()` "should not happen" assert). | PR Remarks (SafeRead); code assert in `pgbuf_get_direct_victim ()` |

Same query results (PR Remarks "결과 동일성") is not modeled: the read copies the same bytes under either fix; CI sql/medium
and the author's hash comparison carry it.

## Refinement map

| Model step | Code site | Shared state and protection | One step because |
|---|---|---|---|
| `RLf(p)` success | `page_buffer.c` `pgbuf_lockfree_fix_ro ()`: `compare_exchange_weak` fcnt++ while `latch_mode == READ && !waiter_exists && fcnt > 0 && vpid matches`, then `VPID_EQ` recheck | `atomic_latch` word (CAS) | one CAS; the recheck reads `bufptr->vpid` after the fix pins the frame (fcnt > 0 forbids victimization), so a match at the recheck equals a match at the CAS. The back-out branch (vpid changed between the search and the CAS) is a fault-table row |
| `RLf(p)` failure, `RLock(p)` | lock-free precondition false -> `pgbuf_search_hash_chain ()` returns with the BCB mutex | BCB mutex | the failed CAS loop changes nothing; the search ends holding the mutex |
| `RFix(p)` hit | `pgbuf_fix_release ()`: `pgbuf_bcb_is_direct_victim` -> `pgbuf_bcb_update_flags (INVALIDATE_DIRECT_VICTIM, VICTIM_DIRECT)`; `pgbuf_latch_bcb_upon_fix ()`: idle CAS (expects fcnt 0, waiter false), READ grant (fcnt++), or block (`waiter_exists`, `pgbuf_block_bcb ()`) | BCB mutex held from the search to the CAS and the unlock | one mutex hold. The idle CAS with fcnt > 0 never succeeds and loops with the mutex held: the model's disabled step |
| `RFix(p)` miss | `pgbuf_claim_bcb_for_fix ()` -> `pgbuf_allocate_bcb ()` victimizes a victimizable LRU BCB, loads P, `pgbuf_latch_bcb_upon_fix (buf_lock_acquired = true)`: READ, fcnt 1, zone VOID until the unfix | hash mutex + BCB mutex | the claimed BCB is private to the claimer until it is in the hash chain; no victim -> the allocator waits and the fix retries (model: back to `r_lf`) |
| `RWait(p)` | `pgbuf_block_bcb ()` returns after `pgbuf_wakeup_reader_writer ()` granted the latch (fcnt += request_fix_count by the waker) | thread entry mutex, BCB mutex of the waker | the grant is done by the waker inside its unlatch; the woken thread only proceeds |
| `RRead(p)` | `qfile_add_tuple_to_list_from ()` / `qfile_add_overflow_tuple_to_list ()` read `page_p + offset` | the fix | private read under the latch |
| `RUlf(p)` | `pgbuf_unfix ()` -> `pgbuf_lockfree_unfix_ro ()`: CAS fcnt-- while `latch == READ && !waiter_exists && fcnt != 1` | `atomic_latch` (CAS) | one CAS |
| `RUlock(p)`, `RUnfix(p)` | `PGBUF_BCB_LOCK` -> `pgbuf_unlatch_bcb_upon_unfix ()`: CAS fcnt--; at 0: NO_LATCH, then waiters woken (`pgbuf_wakeup_reader_writer ()`) or, without waiter, the zone switch: VOID -> `pgbuf_unlatch_void_zone_bcb ()` adds to an LRU | BCB mutex | one mutex hold to the unlock |
| `Unlatch` unfix-time assignment | `pgbuf_unlatch_bcb_upon_unfix ()`, zone `PGBUF_LRU_3_ZONE`, `PGBUF_SHOULD_IGNORE_UNFIX` (true for temp pages): `pgbuf_assign_direct_victim ()` by the unfixer; the BCB stays on its LRU | BCB mutex of the unfix | inside the unfix's mutex hold (found by the trace run, `traces/assign.log`) |
| `RFix`/`RUnfix` under `simple` | merge-base `pgbuf_simple_fix ()`: BCB mutex, invalidate a direct victim, `add_fcnt (+1)` whatever the latch; miss: claim, fcnt 1, `pgbuf_lru_add_new_bcb_to_*` (zone LRU, latch NO); `pgbuf_simple_unfix ()`: BCB mutex, `add_fcnt (-1)`, no zone handling | BCB mutex | one mutex hold each |
| `WLock/WFix/WWait/WWrite/WUlock/WUnfix` | `pgbuf_fix (WRITE)` (`qmgr_get_old_page ()`, `qmgr_get_new_page ()`, the overflow copy in `qfile_add_overflow_tuple_to_list ()`): idle CAS or block; no lock-free path | BCB mutex | as for R |
| `ATry(p)` | `pgbuf_lru_fall_bcb_to_zone_3 ()`: `PGBUF_BCB_TRYLOCK`, `pgbuf_is_bcb_victimizable`, `pgbuf_assign_direct_victim ()` (VICTIM_DIRECT, `bcb_victims[waiter] = bcb`, waiter woken), `pgbuf_remove_from_lru_list ()` (zone VOID); the flush/candidate/panic assigners (`pgbuf_assign_flushed_pages ()`, `pgbuf_get_victim_candidates_from_lru ()`, `pgbuf_panic_assign_direct_victims_from_lru ()`) leave it on its LRU | BCB mutex (trylock) + LRU mutex | one critical section; a concurrent lock-free step needs fcnt > 0, which victimizable excludes |
| `XReg/XWake/XTimeout` | `pgbuf_allocate_bcb ()`: register in the direct-victim waiter queue, `THREAD_ALLOC_BCB_SUSPENDED`, timed sleep; resumed by the assigner or the timeout | thread entry mutex | one registration / one wakeup |
| `XGet(p)` | `pgbuf_get_direct_victim ()`: `ATOMIC_TAS_ADDR` the slot, `PGBUF_BCB_LOCK`; INVALIDATE -> clear, return NULL; else clear VICTIM_DIRECT, `pgbuf_is_bcb_victimizable` (assert), remove from LRU, the caller victimizes and loads its page | BCB mutex | one mutex hold |
| `XSearch(p)` | `pgbuf_get_victim ()` from the LRU lists | LRU mutex + BCB trylock | victimizable LRU BCB taken in one hold |
| `XHold/XUlock/XUnfix` | the waiter's own fix of its page Q and its unfix (VOID -> LRU) | BCB mutex | as for W |

Callers of the entry points (code-index `callers`): `qmgr_get_old_page_read_only ()` <- `qfile_put_next_sort_item ()` (the
diff), list scans and `qfile_get_tuple ()` callers; `qmgr_free_old_page ()` <- the same plus every `qmgr_get_old_page ()`
user. `pgbuf_simple_fix ()` after the PR <- `file_sector_map_dealloc_temp ()` and `file_destroy ()` only, both with
`need_fix = false` (return NULL on a direct victim, never invalidate). The removed `qmgr_get_old_page_simple_fix ()` /
`qmgr_free_old_page_simple_fix ()` had no other caller (code-index `references` at the merge-base: the sort re-fetch only).

## Fault table

| Fault | Where | Modeled? |
|---|---|---|
| error return | `qmgr_get_old_page_read_only ()` returns NULL (`pgbuf_fix` failure, interrupt on a membuf page) | not applicable to the claims: `qfile_put_next_sort_item ()` returns `er_errid ()` before any fix is held; nothing to release |
| interrupt / query cancel | `pgbuf_block_bcb ()` wait interrupted -> `request_latch_mode = NO_LATCH`, removed by the next waker | not modeled: a re-fetch waits only behind a WRITE holder, which the sort input does not have during the put phase (no writer of a closed list file); W role models the wait itself |
| lock timeout, deadlock victim | none (no lock requests on the path) | not applicable |
| conditional latch failure | the re-fetch is `PGBUF_UNCONDITIONAL_LATCH` | not applicable |
| OOM | `pgbuf_allocate_thrd_holder_entry ()` failure asserts | not modeled ("must not occur" path of the existing fix) |
| crash / `kill -9` | temp pages are not recovered | not applicable |
| spurious wakeup | `pgbuf_allocate_bcb ()` timed wait -> `XTimeout` | modeled |
| concurrent DML | the input list file is closed (`qfile_close_list ()` at the top of `qfile_sort_list_with_func ()`) and private to the query; a result-cache list shared by transactions is read-only | modeled as G (other READ fixers); W covers a writer of the page in general |
| vacuum | `PGBUF_VACUUM_SHOULD_IGNORE_UNFIX` assignment at unfix (vacuum workers only) | not applicable to sort workers |
| page flush, replacement | flush sets FLUSHING (not victimizable) and may assign a flushed BCB (`pgbuf_assign_flushed_pages ()`): `ATry` zone LRU branch; a dirty temp page is not victimizable until flushed (model: pages clean, an over-approximation of assignments) | modeled (assignment); dirty not modeled |
| move to LRU bottom | `PGBUF_BCB_MOVE_TO_LRU_BOTTOM_FLAG` set only by `pgbuf_dealloc_page ()`, `OLD_PAGE_MAYBE_DEALLOCATED` and `pgbuf_copy_temp_page_to_area_and_discard ()` (sort run pages), none for the re-fetched input pages | not applicable |
| lock-free fix back-out | `pgbuf_lockfree_fix_ro ()` CAS succeeded but `bufptr->vpid` changed: `pgbuf_unlatch_bcb_upon_unfix ()` on the other page | not modeled: needs the frame reused between the hash search and the CAS with the same latch word; trace runs log it as role B (none seen, see Trace validation) |
| same-thread re-fix | `holder != NULL` in `pgbuf_latch_bcb_upon_fix ()` | not applicable: the re-fetch fixes and frees in one loop iteration; the overflow branch fixes other pages |
| HA log apply, nested statement | none | not applicable |

Lock order added by the PR: the re-fetch now holds a READ latch on the head page while `qfile_add_overflow_tuple_to_list ()`
WRITE-fixes the input's overflow pages and the output's last page. Overflow pages are reached only through their head page
and the output file is private to the worker (`sort_copy_sort_info ()` per worker), so no thread waits for the head page
while holding an overflow or output page: no cycle. Not modeled as a second page.

## Properties

| Property | Claim | Meaning |
|---|---|---|
| `NoVoidLeak` | C1 | `mtx = NONE /\ zone = VOID /\ fcnt = 0 => dv \/ inv` |
| `NoLatchLeak` | C2 | `fcnt = 0 => latch = NO` |
| `NoRWConflict` | C2 | a writer excludes readers and other writers |
| deadlock check (TLC) | C2 | the idle-path spin is a disabled step with the mutex held |
| `SafeRead` | C3 | a reader sees vpid P |
| `NoAssert` | C3 | `pgbuf_get_direct_victim ()` never finds a fixed BCB |
| `FixCount`, `TypeOK`, `IndInv` | well-formedness | fcnt = number of holders; IndInv conjuncts listed in the spec |

## Mutants

| Mutant | cfg | Claim | Expected |
|---|---|---|---|
| merge-base simple fix, assigner + waiter (CBRD-28226 sequence: assign fall -> simple fix invalidates -> simple unfix -> waiter drops) | `mutant-simple-leak` | C1 | violation NoVoidLeak (depth 13) |
| no `pgbuf_unlatch_void_zone_bcb ()` at unfix | `mutant-novoid` | C1 | violation NoVoidLeak |
| merge-base simple fix + ordinary READ: idle-path spin | `mutant-simple-spin` | C2 | deadlock |
| merge-base simple fix + ordinary READ: fcnt 0 with READ latch | `mutant-simple-latchleak` | C2 | violation NoLatchLeak |
| merge-base simple fix + ordinary WRITE | `mutant-simple-rw` | C2 | violation NoRWConflict |
| lock-free unfix without `fcnt != 1` | `mutant-lfunfix1` | C2 | violation NoLatchLeak |
| no invalidation of a direct victim on fix | `mutant-noinv` | C3 | violation NoAssert |

## Witnesses

`witness-inv-fix` (a re-fetch turns VICTIM_DIRECT into INVALIDATE), `witness-x-took` (the waiter takes the BCB),
`witness-void-return` (an unfix returns a VOID BCB to an LRU), `witness-lockfree` (lock-free fix taken),
`witness-reload` (a re-fetch reloads P after the frame was reused), `witness-waited` (a re-fetch waits behind a writer).

## Dead expressions (main cfg)

TLC coverage is per call site; a line is listed when one call site never evaluates it. Every line below has a nonzero
count at another call site except the mutant-only lines.

- `SortRefetch.tla:103` — `Goto` at the call sites inside the simple-fix branches and the assert branch (mutant-only).
- `SortRefetch.tla:113`, `SortRefetch.tla:114`, `SortRefetch.tla:115`, `SortRefetch.tla:118`, `SortRefetch.tla:119`, `SortRefetch.tla:120`,
  `SortRefetch.tla:127`, `SortRefetch.tla:128`, `SortRefetch.tla:129`, `SortRefetch.tla:130`, `SortRefetch.tla:131`, `SortRefetch.tla:132` —
  `Unlatch` as expanded in `XUnfix` (and the WRITE grant in `WUnfix` with one W): the waiter holds its own page Q with WRITE and
  fcnt 1, no other role waits on Q (a fix of P on frame Q is a miss) and the waiter is not itself waiting while it holds, so that
  expansion never takes the waiter, the LRU-zone (unfix-time assignment) or the fcnt > 1 branch. The `RUnfix` / `WUnfix`
  expansions evaluate each of these lines.
- `SortRefetch.tla:163`, `SortRefetch.tla:173`, `SortRefetch.tla:174`, `SortRefetch.tla:210` — the simple-fix branches (Mutant = "simple" only).
- `SortRefetch.tla:290` — the assert ghost of `XGet` (violation ghost, Mutant = "noinv" only).

## Bounds

Main: r1, r2 (R), w (W), a (A), x (X); MaxR 2, MaxW 1, MaxA 2, MaxX 2. Scale: three R. Apalache (`SortRefetchInd`): roles fixed to
RoleMain, MaxR/MaxW/MaxA/MaxX over all naturals >= 1, one step from every IndInv state.

## Trace validation

- Build: `b39d5def74` + TLATRACE in a scratch worktree `~/dev/cubrid-worktree/pr8713-instr` (add-only diff: `git diff | grep -E '^-[^-]'`
  empty; `page_buffer.c` +136, `list_file.c` +5), optdebug, install `~/optdebug/CUBRID-pr8713-instr`, libcubrid.so.11.5
  `c79b199b8567599669815fc03e213e1e813fc3924ab0829014aea5d744a510af`. Events for BCB index < 64 on temp volumes only
  (`CUBRID_TLA_BCB_MAX=64`); `tla_refetch` (thread-local) is set around the fix and the free in `qfile_put_next_sort_item ()`.
- Run (CS mode, port 1707, `data_buffer_size=16M`, `sort_buffer_size=256K`, the TC's table with 300K rows): buffer filled, then
  `select /*+ parallel(32) */ id, k, pad from t order by k desc, id` (trace: `parallel workers: 32` on the ORDERBY);
  275,571 events (`Lf`/`Ulf` R 122,984/123,018, `Fix` R 7,303, `Unfix` R 7,608, `Miss` R 339, `Assign` 190, `XGet` 189, `XGetInv` 1,
  G and W events of other temp pages). `bin/segments.py` cuts the log into per-(BCB, page) segments.
- Mechanical rewrite before `trace2tla` (`bin/fold_unfix_assign.py`): an `Assign` emitted by the unfixer inside
  `pgbuf_unlatch_bcb_upon_unfix ()` (temp page in LRU zone 3, `PGBUF_SHOULD_IGNORE_UNFIX`) is folded into the following `Unfix`
  of the same thread, which carries `d=1`; the model takes that assignment inside `Unlatch`.
- Accepted: `witness-trace-assign` (21 events: a re-fetch miss, mutex and lock-free fixes by 9 re-fetch threads, an unfix-time
  assignment, the waiter takes the BCB), `witness-trace-inv` (18 events: another READ fixer's miss, an assignment by
  `pgbuf_lru_fall_bcb_to_zone_3 ()` that takes the BCB off its LRU, the next fix invalidates it, its unfix returns the VOID BCB
  to an LRU, the waiter drops the invalidated victim, a second assignment, the waiter takes it), `witness-trace-long` (510
  events, one input page re-fetched by 32 workers).
- Rejects: `reject-unfix-left-void` (the unfix after the invalidating fix leaves the BCB VOID: the merge-base outcome),
  `reject-no-unfix-assign` (the unfix-time assignment flag dropped), `reject-lf-count` (a mutex-path fix count changed).
- Not reached by a run on a re-fetched page: `FixWait`/`Grant` (no writer of a closed input list during the put phase; the one
  segment with waits, the temp volume's page 0, has nested fixes by one thread, which the model does not have, and was
  dropped), `XGetBad` and the lock-free back-out (none logged), `XTimeout`/`XSearch` (not logged). The model reaches the
  waits in `witness-waited`.

## Result

- 2026-11-25, `tools/tla/tla-check .claude/review/PR-8713/tla/sort-refetch` -> `RESULT: OK` (22 cfgs), run dir
  `.git_ignored_dir/scratch/tla/sort-refetch-20261125-103354-3536246`.
- Main 377,392 distinct states, depth 48; scale-3r 6,566,946 distinct, depth 58 (675 s); 7 mutants violated as expected
  (simple-leak depth 13, the CBRD-28226 order); 6 witnesses reached.
- Apalache: `SortRefetchInd.apalache-indinv` pass (85 s), IndInv inductive for RoleMain and every MaxR/MaxW/MaxA/MaxX >= 1.
  CTIs met on the way (unreachable pre-states, IndInv strengthened): X at `x_get` without its slot set; a VOID BCB with fcnt 0
  and only INVALIDATE (-> `VoidOwned`: VOID and fcnt 0 imply VICTIM_DIRECT); waiters on a frame holding page Q.
- Trace: 3 accepted (assign 21 events, inv 18, long 510 in 676 s), 3 rejected; build `b39d5def74` + TLATRACE optdebug,
  libcubrid.so.11.5 `c79b199b8567599669815fc03e213e1e813fc3924ab0829014aea5d744a510af`.
- Model error found by the trace and fixed before the record run: the unfix-time direct-victim assignment of a temp page in
  LRU zone 3 was missing from `Unlatch`.
- TLAPS 요청 없음.
- Spec sha256 (summary.txt):
  `64f656c121f83f9e037ff0fa563e4fc6ae4aa8f589e621982a6790d852feaa37  SortRefetch.tla`,
  `ece89b37f7bb7c1ac21e813bb695cc5dea609cf0cb6aabc74cb358a0db651abf  SortRefetchInd.tla`,
  `f6f7370b1c58d43944af7136d0237f21c317ca850cbf6e9f3c2f2f9fc3429f0c  SortRefetchTrace.tla`,
  `b3e782e2ecd858c3d4917f7dbeeb2ea4ecfd259529dca0a60a28557910d83a40  SortRefetchTraceData.tla`.
