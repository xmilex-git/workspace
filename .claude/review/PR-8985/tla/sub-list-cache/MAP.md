# SubListCache — a main query records the cached subquery entries it registered its transaction on, and ends those uses

PR 8985 (CBRD-28638), head `257f19e567`, develop merge-base `cc83b86d2a`. Engine worktree
`~/dev/cubrid-worktree/pr8985-review` (detached at the head). Builds: the gha-ci tarballs
`builds/pr/257f19e567.../debug` (head) and `builds/develop/cc83b86d2a.../debug` (base), both optdebug.

The model is one list cache (entries with the transaction index array, the deletion marker and the
free), the client shape of csql (each QUERY_CACHE subquery runs first as a query of its own that holds
the entry as `list_ent`; the client ends those queries in batches carried by a later request — before
the main query for all but the last ones, after it for the rest), the main query's lookups by the
leader and a px worker, the PR's record and its ends (query end, commit pre loop, commit post loop),
and other transactions' commits that invalidate the cache.

## Claim and sources

| Id | Claim | Kind | Source |
|---|---|---|---|
| C1 | A transaction that has ended (`qmgr_clear_trans_wakeup` done) leaves its index on no list cache entry. | safety (`NoLeak`) | JIRA Expected Result ("3 단계의 INSERT 가 ... 엔트리를 지운다", "4 단계 ... 다시 캐시"), JIRA 수정 후 확인 table (사용 중으로 남은 엔트리 0), PR Purpose |
| C2 | No use the main query recorded ends on a freed entry. | safety (`NoUafRec`) | PR body (`qmgr_clear_trans_wakeup` item: "쿼리 항목 해제가 사용을 다시 끝내면 해제 뒤 사용이다"), commit b75efa240c; the change's own correctness condition |
| C4 | A record made by the leader and one made by a px worker of the same query at once are both kept. | safety (via `NoLeak`) | PR body (`qmgr_free_query_entry` item: "기록도 같은 mutex 아래에서 하므로 병렬 작업자 스레드에서 불려도 배열이 깨지지 않는다") |
| C5 | A record that fails for memory ends the use at once; the statement fails. | safety (via `NoLeak`) | PR body (`qexec_execute_subquery_for_result_cache` item: "기록에 실패하면(메모리 부족) 바로 사용을 끝낸다") |
| C6 | An entry whose list the main query reads stays in the cache until the main query has read it. | safety (`Protect`) | JIRA 버린 후보 ("조회 직후 해제: 복사한 결과가 원본을 쓰는 동안 엔트리가 지워질 수 있다") |
| C7 | Only the holder that put the transaction's index on the entry ends it ("사용을 끝내는 쪽을 하나로 둔다"). | safety (`RecLive`, `Own` in IndInv) | PR body (`qexec_execute_subquery_for_result_cache` item: "이미 번호를 넣은 다른 보유자가 있으면 기록하지 않는다 ... 사용을 끝내는 쪽을 하나로 둔다"), JIRA Implementation |

(C3 is not used: the claim numbering follows the review report.)

## Refinement map (model -> code)

| Model step | Code (head 257f19e567) | Shared state | One step because |
|---|---|---|---|
| `SubLookup(t,k)` hit | `xqmgr_execute_query` -> `qfile_lookup_list_cache_entry` (list_file.c:6795), then `query_p->list_ent = list_cache_entry_p` (query_manager.c:1643) | `lent->tran_index_array`, `last_ta_idx` | the lookup is one `CSECT_QPROC_LIST_CACHE` section; `list_ent` is the query entry's own field |
| `SubLookup(t,k)` miss | same lookup, `deletion_marker` with `last_ta_idx == 0` -> `qfile_delete_list_cache_entry` (list_file.c:6871), miss | entry free | one section |
| `SubUpdate(t)` | `qfile_update_list_cache_entry` (list_file.c:6970): in-use branch returns the entry without the index (list_file.c:7039-7042); free entry gets the index (7047-7051); none -> new entry with the index (7145-7149); then `query_p->list_ent = list_cache_entry_p` (query_manager.c:1792) | the same | one section; `list_ent` is set whatever branch returned |
| `Flush(t)`, `EndSubs(t)` | `xqmgr_end_query` (query_manager.c:2239) -> `qfile_end_use_of_list_cache_entry (list_ent, false)` for each subquery query entry the request ends | array, marker, free | each end is one section; a batch is one request on one thread; atomic batch justified by `EndAll` note (each entry still carries an index no other transaction removes) — except the orphan holder, which `SubUpdate` makes and which the model keeps separate |
| `MainStart`, `MainDone` | `xqmgr_execute_query` of the main statement -> `qexec_execute_mainblock` | none shared | phase change only |
| `MainLookup(t,w,k)` | `qexec_execute_subquery_for_result_cache` (query_executor.c:41683) -> `qfile_lookup_list_cache_entry (..., &registered)` (list_file.c:6898-6901 sets `registered`) | array | one section; `w` is the leader or a px worker (px_query_task.cpp:131 gives it the parent's `tran_index`, `qexec_deep_copy_xasl_state` the same `query_id`) |
| `MainAdd(t,w)` | `qmgr_add_sub_list_cache_entry` (query_manager.c:431) under `tran_entry_p->mutex` | `query_p->sub_list_ents` | the find and the append are inside one mutex hold |
| `AddRead`, `AddWrite` | Mutant "unlocked" only: the append read and written outside the mutex | `sub_list_ents` | two steps by construction |
| `AddOOM(t,w)` | query_executor.c:41731-41736: `realloc` fails -> `qfile_end_use_of_list_cache_entry (.., false)`, `list_id = NULL` -> `ER_QPROC_RESULT_CACHE_INVALID` | array | the end is one section |
| `EndQ(t)` | `xqmgr_end_query` -> `qmgr_delete_query_entry` -> `qmgr_free_query_entry` -> `qmgr_end_use_of_sub_list_cache_entries` (query_manager.c:480-496): detach under the mutex, end each outside | array, marker, free | `EndAll`: every detached entry carries the index (C7) so no other transaction can free it between the per-entry sections; the hole H1 breaks exactly that premise and the model shows it |
| `KeepOpen(t)` | a holdable or unclosed result: the query entry survives to `qmgr_clear_trans_wakeup` | — | phase change |
| `Write(t,k)` | DML on the subquery table -> `qmgr_add_modified_class` | `modified_classes_p` | transaction-local |
| `SameInv(t,e)` | `xcache_invalidate_entries` / `xcache_cleanup` -> `qfile_clear_list_cache` (list_file.c:6330) by a thread of t, marker true | array, marker, free | one section per entry |
| `CommitStart(t)` | `qmgr_clear_trans_wakeup` (query_manager.c:2519-2527): with modified classes the pre loop ends each query entry's records | array | `EndAll` as above |
| `CommitInv(t)` | `qmgr_clear_relative_cache_entries` -> `xcache_invalidate_qcaches` -> `qfile_clear_list_cache` -> `qfile_end_use_of_list_cache_entry_local` (marker true) | array, marker, free | one section per entry; merged (`EndAll`), t holds none of them at this point (PhaseWF: rec empty) |
| `Abort(t)`, `CommitPost(t)` | the post loop of `qmgr_clear_trans_wakeup` (query_manager.c:2555-2614) -> `qmgr_free_query_entry` | array | `EndAll` |
| `DmlOnly(t)` | a statement with no QUERY_CACHE subquery | — | phase change |

Callers of the entry points (code-index `callers`): `qexec_execute_subquery_for_result_cache` from
`qexec_execute_mainblock_internal`, `qexec_execute_cte`, `qexec_execute_insert`,
`qexec_execute_remote_update_subquery`, `qexec_execute_remote_delete_subquery` — all the same
`MainLookup`; `qmgr_free_query_entry` from `xqmgr_end_query` (via `qmgr_delete_query_entry`),
`qmgr_clear_trans_wakeup`, `qmgr_get_query_entry` (holdable reload, its entry has no records),
`qmgr_allocate_query_entry` (release safeguard, fields already reset); `qmgr_clear_trans_wakeup` from
`log_commit_local`, `log_abort_local`, `logtb_release_tran_index` (client death, is_abort false: the
commit path).

## Properties

`NoLeak` (C1, C4, C5), `NoUafRec` (C2), `Protect` (C6) in every pass cfg; `IndInv` (TypeOK, PhaseWF,
NoPendIdle, Own, RecLive, ReadOwned, LentLive, NoLeak, NoUafRec, Protect) in the fix-variant cfgs.
`NoUafLent` is not a claim: it flags develop's own `list_ent` ends on freed entries.

## Fault model

| Fault | Modeled | Where |
|---|---|---|
| error return | yes | `MainLookup` miss -> `fail` (ER_QPROC_RESULT_CACHE_INVALID); `qmgr_find_query_entry` NULL in `qmgr_add_sub_list_cache_entry` is not reachable: the query entry is added before execution (query_manager.c:1657, 2107) |
| interrupt / query cancel | folded | an interrupt fails the statement the way a miss does (`fail`); the add right after a lookup is not interruptible |
| lock timeout, deadlock victim | n/a | the list cache takes no lock (critical section only) |
| conditional latch failure | n/a | no page latch |
| OOM | yes | `AddOOM` (OOM = TRUE in the pass cfgs) |
| crash / kill -9 | n/a | the list cache is memory only; a restart empties it |
| spurious wakeup | n/a | no condition wait |
| concurrent DML | yes | other transactions' `Write` + `CommitInv`, interleaved anywhere |
| vacuum | n/a | the list cache entries are not MVCC versions |
| checkpoint, page flush, replacement | n/a | the entries are in memory |
| HA log apply | n/a | the applier runs no QUERY_CACHE query |
| nested statement (SP SQL) | measured n/a | a statement calling a stored function runs without the subquery cache: probe run fx2 (`xqmgr_execute_query` not hit for the outer statement, `qmgr_add_sub_list_cache_entry` 0 calls); PL/CSQL cursors and JDBC (CAS) end their subquery queries at commit, so their main lookups never register (probe runs pl_ddl, ddl_close: 0 calls) |
| same-transaction invalidation while the main query entry is open | boundary (`OpenInval`) | csql ends the main query within the statement; DDL inside a query is refused ("Cannot perform DDL inside a query or DML statement", fn_ddl run); `witness-openinval` shows the PR's ends would then touch a freed entry and `witness-openinval-base` shows develop's `list_ent` does the same (CBRD-28701, reproduced on both builds by JDBC and PL/CSQL: SIGSEGV in `xqmgr_end_query` list_ent) |
| update in-use branch (`qfile_update_list_cache_entry` returns an entry other transactions use, without the index) | yes | `SubUpdate`; this is the step behind H1 |
| same subquery text twice in one statement | n/a | `subk` keeps keys distinct; the client's batch flush ends every subquery query executed before it (q6 probe order), so a later duplicate registers itself |

## Mutants

All mutant cfgs run on the candidate fix (`Fix = "register"`), so each violation comes from the mutant.

| Mutant | Removes | Claim | Expected | Result |
|---|---|---|---|---|
| `base` | the PR (develop: nothing recorded) | C1 | violation NoLeak | killed |
| `nopre` | the commit pre loop (commit b75efa240c) | C2 | violation NoUafRec | killed |
| `unlocked` | the mutex around the append | C4 | violation NoLeak | killed |
| `oomleak` | the end on a failed append | C5 | violation NoLeak | killed |
| `release` | the record; the lookup ends its own index at once (JIRA 버린 후보) | C6 | violation Protect | killed |
| `always` | the `registered` condition (record even when another holder put the index) | C7, C2 | violation NoUafRec | killed |

## Witnesses

| Witness | Outcome reached |
|---|---|
| `recorded` | a main query records an entry |
| `freed-by-rec` | ending a record frees an entry another transaction marked (the protection pays off) |
| `oom` | the append fails for memory |
| `px` | the leader and a worker of one query have a record pending at once |
| `keptopen` | the commit pre loop ends a record (query entry open at commit) |
| `openinval` | boundary: same-transaction invalidation with the main entry open -> NoUafRec violated |
| `openinval-base` | the same on develop -> NoUafLent violated (CBRD-28701) |

## Holes

### H1 — the update's in-use branch leaves a holder without the index, and the main query's record loses its protection (confirmed)

Head cfg `SubListCache.cfg` (Fix = "none") fails NoUafRec at depth 19 (TLC). Counterexample, every
step mapped:

1. t2 `SubLookup(k1)` misses, t1 `SubLookup(k1)` misses (the subquery is not cached yet).
2. t1 `SubUpdate` creates e1 with t1 (list_file.c:7145-7149).
3. t2 `SubUpdate` finds e1 in use (`last_ta_idx > 0`, list_file.c:7039) and returns it without t2; `xqmgr_execute_query` sets it as t2's `list_ent` (query_manager.c:1792).
4. t1 ends its subquery query and its main query (e1 users {}).
5. t2 `MainLookup`: t2 is not on e1 -> registered (list_file.c:6898); `MainAdd` records e1 (query_manager.c:431).
6. A transaction invalidates e1 while t2 uses it -> deletion_marker (list_file.c:7288-7291).
7. t2's deferred subquery query end ends the `list_ent` use: removes t2 (the index the main lookup put), no user left, marked -> `qfile_delete_list_cache_entry` frees e1.
8. t2's main query end ends the recorded use on the freed e1 (`qmgr_end_use_of_sub_list_cache_entries`, query_manager.c:490).

Runtime reproduction (cubrid-diagnose P17 structural events through perf uprobes, `traces/race.log`):
three csql sessions on a CS optdebug server (max_clients=2000, query_cache_size_in_pages=100,
max_query_cache_entries=100, max_plan_cache_entries=5), A and B 0.2-1.0 s apart running the same slow
QUERY_CACHE subquery, B's main query slow, C inserting into t2 and committing during B's main query.
The probes show B's update returning A's entry with `last_ta_idx=1`, B's main lookup followed by
`qmgr_add_sub_list_cache_entry`, C's marker-true end, B's `list_ent` end followed by
`qfile_delete_list_cache_entry`, then B's recorded end and a second `qfile_delete_list_cache_entry` on
the same address. With MALLOC_PERTURB_=165 the head server dies: SIGSEGV in `qfile_compare_tran_id`
(t2=0xa5a5a5a5a5a5a5a5) <- `lfind` <- `qfile_end_use_of_list_cache_entry` <- `qmgr_end_use_of_sub_list_cache_entries`
(query_manager.c:490) <- `qmgr_free_query_entry` <- `xqmgr_end_query`. Repetitions in `## Result`.

Develop has no record at step 5, so step 8 does not exist there; the same runs on the base build end
normally.

Candidate fix cfg `SubListCache.fix-register.cfg`: the in-use branch of `qfile_update_list_cache_entry`
puts t on the entry too (as the lookup's hit path does), so every `list_ent` holder carries its index,
the main lookup sees it and records nothing (C7). The code cfg keeps `\* expect: pass` and fails until
the code changes (P9).

## Dead expressions (pass cfg)

| Line | Expression | Why it does not fire in a pass cfg |
|---|---|---|
| SubListCache.tla:257 | `AddRead` sets `sflag` | mutant-only branch (`Mutant = "unlocked"`); fires in `mutant-unlocked` |
| SubListCache.tla:258 | `AddRead` copies `rec` | mutant-only branch, as above |
| SubListCache.tla:259 | `AddRead` UNCHANGED | mutant-only branch, as above |
| SubListCache.tla:265 | `AddWrite` writes the copy back | mutant-only branch, as above |
| SubListCache.tla:266 | `AddWrite` clears `pend` | mutant-only branch, as above |
| SubListCache.tla:267 | `AddWrite` clears `sflag` | mutant-only branch, as above |
| SubListCache.tla:268 | `AddWrite` clears `snap` | mutant-only branch, as above |
| SubListCache.tla:269 | `AddWrite` UNCHANGED | mutant-only branch, as above |
| SubListCache.tla:278 | `AddOOM` keeps the index (`Mutant = "oomleak"`) | mutant-only branch; fires in `mutant-oomleak` |

## Bounds and limits

- Head code cfg (`SubListCache.cfg`, Fix none) and mutant/witness cfgs: Trans {t1,t2}, Keys {k1,k2}, Ents {e1,e2,e3}, Thr {L,W}, MaxRuns 1. Candidate-fix pass cfg (`fix-register`): the same with Thr {L}; scale (`scale-thr2`): Thr {L,W}. Apalache: the same sets fixed, MaxRuns 2 (`CInit`), one step from every IndInv state.
- Not modeled: holdable reload of a query entry (`qmgr_get_query_entry`, its entry has no records), the list cache cleanup by size (`qfile_list_cache_cleanup` frees only entries with no user, the same as the free in `EndUse`), two identical QUERY_CACHE subqueries in one statement.
- Trace validation: runs of the CI head build recorded through perf uprobes on the exact library (no source change), `tools/perf2tlatrace.py` -> `traces/*.log` -> `tools/tla/trace2tla`. Actions no run reached: `AddOOM`, `AddRead`/`AddWrite` (mutant only), `KeepOpen`, the commit pre loop with work (csql ends its query entries before the commit request runs `qmgr_clear_trans_wakeup`; the stack of the base crash shows `stran_server_commit` -> `xqmgr_end_query` first), `SameInv`, px worker lookups (no parallel plan in the runs).

## Result

- 2026-12-08, toolchain `mcnrlar201f0kiwhaz2d8pfxhbl6h3zb-tla-tools`. Whole-directory run `.git_ignored_dir/scratch/tla/sub-list-cache-20261208-191002-1852686`: `RESULT: FAILED (3)`; after it only the headers of `fix-register.cfg` and `scale-thr2.cfg` changed (two `uncovered-ok` lines for the mutant-only `AddRead`/`AddWrite`, which that run flagged as never fired), and their reruns `sub-list-cache-20261208-192215-1926154` (fix-register, 253 s) and `sub-list-cache-20261208-192631-2018416` (scale-thr2, 807 s) pass; the run dirs were deleted at the session end (leftovers), the numbers here are their summary lines. No module changed after the whole run. The one failing cfg left is the head code cfg of H1 (P9).
- Head code cfg `SubListCache` (Fix none): violation NoUafRec, 1,748,792/589,306 states, depth 19 (H1, confirmed at runtime).
- Candidate fix `fix-register` (Thr {L}): pass 14,550,174/4,271,470 states, depth 36; `scale-thr2` (Thr {L,W}): pass 24,814,362/7,018,144 states, depth 37 (both with IndInv).
- Apalache `SubListCacheInd.apalache-indinv` (IndInv => IndInv', CInit sets, MaxRuns 2): pass (23 s); groups by apalache-split 1/2 and 2/2 passed before (18 s, 24 s).
- Mutants: 6 of 6 rejected (base NoLeak, nopre NoUafRec, unlocked NoLeak, oomleak NoLeak, release Protect, always NoUafRec). Witnesses: 7 of 7 reached.
- Trace validation on the CI head build `257f19e567` optdebug (libcubrid sha256 `8703cee5328b5109b2b9debf037a818a97d780d4bd0f7c466a8c4da8cfe51346`), perf uprobes (P97): `witness-trace-race` (9 events, the H1 run with C's invalidation) and `witness-trace-q6` (40 events, two six-subquery statements) accepted; `reject-race-nomark` (C's invalidation dropped) refused.
- TLAPS: 요청 없음 (P48).
- Spec sha256 (summary.txt of the whole run): SubListCache.tla `d64e4288...07ff`, SubListCacheInd.tla `a8937578...db4`, SubListCacheTrace.tla `39c4c187...a07a`, SubListCacheTraceData.tla `49b33166...ef03`.
