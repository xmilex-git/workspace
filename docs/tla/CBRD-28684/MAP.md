# MvccDisabledScan — no page copy for a scan of an MVCC-disabled class

CBRD-28684 (Regress → CBRD-27041, Relates CBRD-27590): a statement that reads `_db_serial` while it calls
NEXT_VALUE reads a later row of the same page from the cached scan's page copy, with the value from before its
own NEXT_VALUE. Design read on develop `087079f43b` (engine worktree `~/dev/cubrid-worktree/CBRD-28684`).
The same defect is hole H3 of `docs/tla/CBRD-27579/` (protection P4 there); its H2 (a fixed scan held across the
statement's NEXT_VALUE) is closed on develop by `qexec_block_waits_per_row` and stays here as claim C2.

trace-exempt: design spec verified before its implementation (grill-with-tla); the implementation is tied to it by the runtime smoke (the fail-before/PASS SQL of test.md T1–T8 on optdebug and release, the px-inner probe), not by trace validation

## Claim and sources

| # | Kind | Claim | Source |
|---|---|---|---|
| C1 | safety | A `_db_serial` row a statement reads is never older than any NEXT_VALUE of that serial the statement itself completed before the read began, whatever the page the row lies on and whatever the plan (single table, NL outer or inner, WHERE, derived table, correlated subquery, stored function, a parallel worker's inner scan while the leader evaluates the select list) | CBRD-28684 body, Expected Result (s_beta `current_val` 3) and Additional Information (s_near/s_far, the seven shapes); CBRD-27579 MAP C7; c412f5bd9 (before CBRD-27041) results |
| C2 | safety | The statement's NEXT_VALUE never waits for a page latch its own scan holds | CBRD-28684 test.md 검증 포인트 4 (c412f5bd9 / 730b57c5d assert in `pgbuf_latch_bcb_upon_fix`); CBRD-27579 MAP C6 / H2; CBRD-27591 |
| C3 | safety (cost, cubrid-tla P83: ghost `lostCache`) | A scan of an ordinary class that is not fixed keeps the cached scan | CBRD-28684 design.md 상세 설계 "바뀌지 않는 것: 일반 테이블의 cached scan"; CBRD-27041 |

## Refinement map (model → code at 087079f43b)

| Model | Code | One step because |
|---|---|---|
| `cls` | `mvcc.c:631 mvcc_is_mvcc_disabled_class` (root class, `oid_is_serial`, `_db_collation`, `db_ha_apply_info`); `heap_file.c:7163` already stores it in `scan_cache->mvcc_disabled_class` | a fact of the class OID, fixed for the statement |
| `innermost`, `waits` | `query_executor.c:27030–27081` (`fixed_scan_xasl`, `qexec_block_waits_per_row` over the chain, `expr_xasl_node_output_runs_query`); `query_executor.c:33384 qexec_block_waits_per_row` (`XASL_NO_FIXED_SCAN` set by `xasl_generation.c:13209` for NEXT_VALUE / CURRENT_VALUE, `runs_query_per_row` for a stored function, `dptr_list`); px: `px_scan_pre_execution_info.cpp:138–147` (`chain_waits`) | compiled facts of the XASL, read at open |
| `opener` | "main": `query_executor.c:12049 qexec_open_scan` → `scan_open_heap_scan` (`:12104`, `:12131`), partition reopen `:17062` (`spec->s_id.cached_scan`), parallel heap scan manager `px_scan.cpp:495` → `px_scan_task.cpp:215`; "px": `px_scan_pre_execution_info.cpp:150` `inner_cached_scan = (!fixed_scan && !grouped)` → `:182 scan_open_heap_scan` | every heap scan open passes `scan_manager.c:2790 scan_open_heap_scan` (five callers) |
| `Open` (`mode`) | gate `query_executor.c:27107` (`spec_level == 0`); `:11944 qexec_is_cached_scan_eligible` (`!fixed`, S_SELECT, no lock, not grouped) ANDed at `:12049`; `scan_manager.c:2805` `scan_id->cached_scan = cached_scan && S_HEAP_SCAN`; `scan_manager.c:4370` → `heap_file.c:7172` `read_mode = HEAP_SCAN_READ_LOCAL_CACHE` | decided once per open; nothing re-decides it per row |
| `DecideAt` | "eligible": one more conjunct in `qexec_is_cached_scan_eligible`; "scanopen": one more conjunct at `scan_manager.c:2805` | one site, read at open |
| `ReadFixed` | `heap_file.c:8341–8381 heap_next_internal`: `cache_last_fix_page` keeps the page; a new page is fixed READ before the old one goes (`pgbuf_replace_watcher`, ordered fix) | the record is read under the latch the scan already holds |
| `ReadCached` | `heap_file.c:8353` same page in the local cache → `slot_walk` on the copy; `:8426` new page: `pgbuf_copy_page_for_scan` under the READ latch; `:8673` unfix once a visible row is returned | copy and first read under one READ latch; later reads touch only the copy |
| `ReadCopy` | `heap_next_internal` with `read_mode = HEAP_SCAN_READ_COPY`, not fixed: fix READ, `heap_scan_get_visible_version_impl` COPY, `:8673` unfix (`cache_last_fix_page == false`) | one record copy under one READ latch |
| `OwnNextValue` / `OtherWrite` | `serial.c:1388 heap_scancache_quick_start_modify_with_class_oid` + `:1392 heap_get_visible_version` (WRITE latch via `heap_prepare_object_page`), `:1573 serial_update_serial_object` (in-place rewrite, top operation), `heap_scancache_end` | one heap update under one WRITE latch |
| `OwnSelfWait` | the same WRITE fix on the page the thread's own fixed scan holds: `page_buffer.c pgbuf_latch_bcb_upon_fix` (c412f5bd9: assert; release: timeout → ER) | the fix never returns until the timeout |
| `OtherWant` | another transaction's `xserial_get_next_value_internal` blocks in `pgbuf_fix` WRITE | — |
| `Advance`, `Finish` | `qexec_execute_scan` takes the row; `scan_end_scan` → `heap_scancache_end` (unfix, `pgbuf_copy_buffer_free`) | the scan's own state |
| `stale`, `ownSeen`, `otherSeen`, `ordCopyRead`, `lostCache` | ghosts | — |

Callers of the protocol entry points (code-index, 087079f43b): `qexec_is_cached_scan_eligible` 1 (`qexec_open_scan`);
`scan_open_heap_scan` 5 (`query_executor.c:12104`, `:12131`, `:17062`; `px_scan_pre_execution_info.cpp:182`;
`px_scan_task.cpp:215`); `heap_scancache_start(..., copy_to_local_cache)` with a true argument only from `scan_manager.c:4370`.

## Properties

| Name | Checked by | Claim |
|---|---|---|
| `NoStaleOwnRead` | TLC, Apalache (IndInv) | C1 |
| `NoSelfWait` | TLC, Apalache (IndInv) | C2 |
| `OrdinaryKeepsCache` | TLC, Apalache (IndInv) | C3 |
| deadlock check | TLC | another transaction's NEXT_VALUE waits only behind a fixed scan, which never waits |
| `IndInv` | Apalache `MvccDisabledScanInd.apalache-indinv` | `TypeOK`, `ModeOnce`, `HeldFixed`, `CopyCached`, `FixedNoWaits`, `SerNotCached`, `OrdCached`, `OwnBelowLive`, `OwnOnlySer`, `OtherOnlySer`, `OtherBudget` and the three claims |

## Fault model and environment assumptions

| Fault | Where | Modeled |
|---|---|---|
| error return | `xserial_get_next_value_internal` errors, a heap read error | not applicable: the statement fails and its scan ends (`scan_end_scan`); no read follows to be stale |
| interrupt / query cancel | the scan loop | not applicable: ends the statement as above |
| lock timeout, deadlock victim | — | not applicable: NEXT_VALUE takes no object lock on the uncached path (`serial.c` cached path comment "No OID X_LOCK"); `_db_serial` scans take no row lock (`mvcc_select_lock_needed` false for MVCC-disabled classes, `qexec_open_scan`) |
| conditional latch failure | — | not applicable: the scan and NEXT_VALUE fix unconditionally |
| OOM | `pgbuf_copy_buffer_alloc` | not applicable to the claims: the scan degrades to COPY (`heap_file.c:7176`), the design's mode for `ser` already |
| crash / `kill -9` | — | not applicable: the read mode is volatile; NEXT_VALUE's rewrite is logged as before |
| spurious wakeup | — | not applicable: no condition wait |
| concurrent DML | another transaction's NEXT_VALUE on any serial row | `OtherWant`, `OtherWrite` (MaxOther) |
| vacuum | — | not applicable: `_db_serial` rows carry no MVCC versions |
| checkpoint, page flush, page replacement | — | not applicable: a fixed page is pinned; a copy is private memory |
| HA log apply | `db_ha_apply_info` on a slave (applylogdb rewrites it in place) | the same `Other` writer; `cls` covers every MVCC-disabled class |
| nested statement (SP SQL from the client) | a stored function's `SELECT s.NEXT_VALUE` | an own write (`OwnNextValue`); counted in `waits` (`runs_query_per_row`); no snapshot is read by an MVCC-disabled scan |

Environment: serial cache (`CACHE n`) draws from memory and rewrites the row only at a block refill
(`serial.c:561 xserial_get_next_value`, `serial_entry_next_value`): the row's `current_val` is then the block end;
the model's `OwnNextValue` is the refill (or an uncached serial's every call). The `db_serial` view is not merged
since CBRD-28127 (`serial_current_value_by_oid`): its rows are built before the statement's NEXT_VALUE runs and
are outside this model.

## Mutants

| cfg | Removes | Expect | Claim |
|---|---|---|---|
| `mutant-develop` | the decision (DecideAt "none" = develop `087079f43b`) | `NoStaleOwnRead` | C1 |
| `mutant-option-eligible-px` | the decision at `scan_open_heap_scan`, kept only in `qexec_is_cached_scan_eligible`, with a parallel worker able to call NEXT_VALUE | `NoStaleOwnRead` | C1 |
| `mutant-fixed-despite-waits` | `qexec_block_waits_per_row` (a block that writes keeps a fixed scan) | `NoSelfWait` | C2 |
| `mutant-no-cache-any` | the class condition (every class loses the cached scan) | `OrdinaryKeepsCache` | C3 |

## Witnesses

`witness-own-seen` (a serial row the statement bumped is read back bumped), `-other-seen` (a read sees another
transaction's NEXT_VALUE after the open), `-other-waits` (another transaction's NEXT_VALUE waits behind a fixed scan of
`_db_serial`), `-ord-copy-read` (an ordinary class's row comes from the copy), `-ser-copy-with-writes` (a `_db_serial`
scan whose block writes runs to its end in COPY 읽기).

## Decisions (grill round 1, 2026-12-07, answered through the orchestrator)

| # | Decision | Settles | Evidence |
|---|---|---|---|
| D0 | Direction C (locked before the grill, JIRA body): a heap scan of an MVCC-disabled class (root, `_db_serial`, `_db_collation`, `db_ha_apply_info`; `mvcc_is_mvcc_disabled_class`) never uses the page copy; it reads row by row (COPY 읽기) as before CBRD-27041. Not env-gated: no new path, the pre-CBRD-27041 read comes back for these classes only | C1, C3 | `mutant-develop` (DecideAt "none") violates `NoStaleOwnRead`; `mutant-no-cache-any` violates `OrdinaryKeepsCache` |
| D1 | C1–C3 are the spec; trace-exempt; TLAPS 요청 없음 | the claim table | the record run below |
| D2 | DecideAt = "scanopen": one conjunct at `scan_manager.c:2805 scan_open_heap_scan` (`&& !mvcc_is_mvcc_disabled_class (cls_oid)`), the one function every heap scan open passes; the XASL `spec->cached_scan` (shown only by the XASL dump) may still read 1 for `_db_serial` | C1 over the parallel worker's inner scan | `mutant-option-eligible-px` (candidates A/B: `px_scan_pre_execution_info.cpp:150` bypasses `qexec_is_cached_scan_eligible`) violates `NoStaleOwnRead`; main cfg passes |
| D3 | The `db_serial` view's statement-start value (CBRD-28127) is outside CBRD-28684: C1 is stated of the base class `_db_serial` only | scope | the view is built by `serial_current_value_by_oid` before the statement's NEXT_VALUE runs and passes no scan this change touches |

No ADR: the decision is one conjunct that is cheap to reverse (domain-modeling's first ADR condition fails).

## Comparison cfgs (options not picked)

| cfg | Option | Result |
|---|---|---|
| `option-eligible-nopx` | DecideAt "eligible" when no NEXT_VALUE of the statement can complete between two rows of a parallel worker's inner scan | pass |
| `mutant-option-eligible-px` | DecideAt "eligible" when it can (the leader's select list under row-by-row gather) | violation `NoStaleOwnRead`: open by the worker (`px_scan_pre_execution_info.cpp:150`, no eligibility call) → cached; row 1 read, page 1 copied; the statement's NEXT_VALUE bumps row 2; row 2 read from the copy |

Runtime facts behind PxOwnWrite (develop `7ccb5bc867` optdebug, `parallelism=2`, `parallel_scan_page_threshold=4`;
`.git_ignored_dir/scratch/cbrd28684/px/out*/`): a PARALLEL_ENABLE function cannot call the DB server (compile
error "Stored functions declared with PARALLEL_ENABLE cannot use a feature that calls DB server"); a function that is
not PARALLEL_ENABLE in the select list of `t_big` NL `_db_serial` keeps the parallel driving scan with
"gather: row by row", the `_db_serial` inner scan under it, and the function evaluated by the leader (FUNC calls 2).
Whether the leader's NEXT_VALUE completes before a worker reads the next row is timing: [VERIFY] on the fix build
(P4 of `px2.sql` with the worker sleeping 1 s between `s_alpha` and `s_beta`).

## Dead expressions (pass cfgs)

| Cfg | Line | Expression | Why dead |
|---|---|---|---|
| `MvccDisabledScan`, `scale-4rows`, `option-eligible-nopx` | `MvccDisabledScan.tla:159`, `MvccDisabledScan.tla:160` | `OwnSelfWait`'s effect | violation ghost: the statement writes only when its block waits per row (`CanOwn` needs `waits`), and such a block is never fixed (`query_executor.c:27066–27073`, `qexec_block_waits_per_row`; px `px_scan_pre_execution_info.cpp:138–147`); fired by `mutant-fixed-despite-waits` |

## Bounds and limits

- TLC: NR = 3 rows on two pages (PerPage = 2), MaxOwn = 2, MaxOther = 1, every `cls`, `opener`, `innermost`, `waits`;
  scale NR = 4, MaxOwn = 3, MaxOther = 2.
- Apalache: NR = 3, PerPage = 2 fixed; MaxOwn, MaxOther and the versions over every integer IndInv admits.
- One scan per statement: a statement with two scans of `_db_serial` is two such scans sharing the writes.

## Counterexamples and findings

| Id | Cfg | Classification | Runtime |
|---|---|---|---|
| H1 | `mutant-develop` | the defect (develop = DecideAt "none"): open (cached, `query_executor.c:27107` + `:11944`) → row 1 read, page 1 copied (`heap_file.c:8426`) → the statement's NEXT_VALUE bumps row 2 (`serial.c:1573`) → row 2 read from the copy (`heap_file.c:8353`) | reproduced before this design (CBRD-28684 body; `.git_ignored_dir/scratch/cbrd27590-serial/out9`, develop 7ccb5bc867 release T1–T8: s_beta 2 of 3, s_near 1 of 2) |
| H2 | `mutant-option-eligible-px` | an option not picked: the worker's inner open (`px_scan_pre_execution_info.cpp:150`) turns the copy on without `qexec_is_cached_scan_eligible`; the leader's select-list NEXT_VALUE lands between two rows of the page | develop 7ccb5bc867 optdebug P4 (`.git_ignored_dir/scratch/cbrd28684/px/out2`): s_beta 2 with s_alpha nv 3 under "gather: row by row"; the fix build's rerun decides whether the leader's write precedes the worker's read [VERIFY] |
| — | `mutant-fixed-despite-waits` | the H2 of `docs/tla/CBRD-27579` (fixed scan held across the statement's NEXT_VALUE); closed on develop by `qexec_block_waits_per_row` | c412f5bd9 / 730b57c5d optdebug asserts in `pgbuf_latch_bcb_upon_fix` (`.git_ignored_dir/scratch/cbrd27590-serial/cores-analyzed.txt`) |

## Result

2026-12-07, `tools/tla/tla-check docs/tla/CBRD-28684/` → **RESULT: OK**, run dir
`.git_ignored_dir/scratch/tla/CBRD-28684-20261207-160407-3575114`.

- TLC: `MvccDisabledScan` pass, 10716 states / 5968 distinct, depth 13; `scale-4rows` pass, 772944 / 344400, depth 18;
  `option-eligible-nopx` pass, 6002 / 3426; the four mutants hit their expected violation (`mutant-develop` and
  `mutant-option-eligible-px` `NoStaleOwnRead`, `mutant-fixed-despite-waits` `NoSelfWait`, `mutant-no-cache-any`
  `OrdinaryKeepsCache`); the five witnesses reached.
- Apalache: `MvccDisabledScanInd.apalache-indinv` pass (IndInv inductive, NR = 3, PerPage = 2, MaxOwn / MaxOther and
  versions unbounded).
- TLAPS 요청 없음. Trace validation: trace-exempt (above).
- Spec sha256:
  `1774636c39b39fb1d17959ab059dc3a5ed19f1e1913c56ac285fa314be683744  MvccDisabledScan.tla`
  `02354a24edb4b7e4a33c7b7b024bb8a96636bb0fe054865dc150c0515eeb93fa  MvccDisabledScanInd.tla`

TLA+ 검증: 통과 — docs/tla/CBRD-28684
- 속성: C1 safety TLC 통과, IndInv 귀납성 Apalache (CBRD-28684 본문 Expected Result); C2 safety TLC 통과, Apalache (test.md 검증 포인트 4, CBRD-27579 C6); C3 safety(비용 ghost) TLC 통과, Apalache (design.md 바뀌지 않는 것)
- 결함: H1(develop) mutant-develop 이 재현, 런타임 재현 develop 7ccb5bc867 (본문); 설계 cfg 통과
- mutant: 4개 모두 위반 검출 / 살아남은 mutant: 없음
- 경계: NR 3 (두 페이지), MaxOwn 2, MaxOther 1; scale NR 4, MaxOwn 3, MaxOther 2; IndInv 귀납성은 Apalache로 MaxOwn·MaxOther·버전 전 범위(행·페이지 수는 고정); liveness 주장 없음
- trace validation: trace-exempt(구현 전 설계)
- 반례: H1 결함(재현됨), H2 고르지 않은 선택지(런타임 타이밍 [VERIFY])
