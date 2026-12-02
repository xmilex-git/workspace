# PartitionCacheReset — PR 8603 (CBRD-28157, CBRD-28158), head f5e605f98

Code: PR head `f5e605f9831b63a3bfa15c3eb6479717de5f45e0` (merge-base develop `5755e1c95`):
`src/query/query_executor.c` (`qexec_init_next_partition`, `qexec_reset_pred_expr`, `qexec_reset_regu_variable`,
`qexec_reset_regu_variable_list`), `src/query/fetch.h` (`fetch_peek_dbval` inline), `src/query/fetch.c`
(`fetch_peek_dbval_slow`, TYPE_ATTR_ID). One thread runs the scan of the spec (the leader of a statement); a
parallel heap scan of a partition unpacks its own clones per partition, so it holds no cache of the leader.

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | No column read of a partition scan goes through a values array its attrinfo no longer holds (the previous partition's, freed) | safety | JIRA CBRD-28157 comment 2026-11-18 (원인: 이전 분할의 해제된 attrinfo 값); PR body Implementation |
| C2 | Every column read returns the current partition's value, so the partitioned table answers what its plain copy answers | equivalence | JIRA CBRD-28157 Expected Result (세 count 모두 107), comments 11-17 (cast, LIKE), 11-18 (`is null`), 11-19 (단순 CASE); CBRD-28158 (debug assert); PR body Remarks table |

C2 is C1 seen from the result: the model has no value beyond "which array the read went through", and a read through
the current array is the current row's value.

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `Switch` | `qexec_init_next_partition`: `scan_end_scan` / `scan_close_scan` (not on `fast_switch`), the choice of `spec->curent`; the next open's attrinfo arrays (`heap_attrinfo_start`) | single thread; nothing reads between the close and the next open |
| `Switch` `keep` | the fast index switch keeps the attrinfo; the allocator may hand a freed address out again (the trace shows both) | |
| `ResetNode(n)` | `qexec_reset_regu_variable` TYPE_ATTR_ID: `cache_dbvalp = NULL`, `cache_slot = NULL`, reached from `cls_regu_list_pred/rest/key/range`, `where_pred`, `where_key`, `where_range`, and (head) `arithptr->pred` | one assignment pair |
| `Reached` | the walk: `qexec_reset_pred_expr` (T_PRED, T_EVAL_TERM comp/alsm/like/rlike, T_NOT_TERM), `qexec_reset_regu_variable` (INARITH/OUTARITH left/right/third/pred, SP args, FUNC operands) | |
| `EndReset` | the walk returns; the scan of `spec->curent` opens | |
| `Read(n, 0)` | `fetch_peek_dbval_slow`: `heap_attrinfo_access` or `heap_attrvalue_locate`, then `cache_dbvalp = *peek_dbval` (and `cache_slot` in a lazy scan) | |
| `Read(n, 1)` | `fetch_peek_dbval` inline `REGU_VARIABLE_FAST_PEEK` hit; `fetch_peek_dbval_slow` "we have a cached pointer already" | |
| `Read(n, 2)` | `fetch_peek_dbval_slow` deferred-slot branch `heap_attrvalue_peek_lazy (cache_slot)`; the inline path's refresh from `cache_slot` | |
| `Finish` | the call after the last partition finds no next one (`S_END`) | |
| `Owner[n]` | `attr_descr.cache_attrinfo`: one of `cls_node.cache_pred`, `cache_rest`, `cache_key`, `cache_range` | |

Functions of the diff: `qexec_reset_regu_variable` (`ResetNode`, `Reached`). Callers: `qexec_reset_regu_variable_list`,
`qexec_reset_pred_expr` (itself called from `qexec_init_next_partition` for `where_pred`, `where_key`, `where_range`,
and for `isidp->range_pred.pred_expr` of an index scan). Other cache clears, not changed: `qexec_clear_regu_var`
(end of query, walks `arithptr->pred` through `qexec_clear_arith_list`), `fetch_init_val_list`,
`partition_set_cache_dbvalp_for_attribute` (partition key evaluation; walks no pred, no CASE in a partition key path
reaches it in the runs).

## Fault model

| Fault | Modeled as |
|---|---|
| error return, interrupt | not modeled: the walk has no error path; a scan stopped by an error or an interrupt ends the statement, and the end-of-query clear (`qexec_clear_regu_var`) covers `arithptr->pred` |
| address reuse | `Switch` `keep`: an attrinfo may get the freed address again (the merge-base's "accidentally right" case) |
| lazy deferred column | `slot` and `Read(n, 2)`; the mutant `no-slot-reset` shows the lock-step reset matters |
| fast index partition switch | `Switch` `keep` (the attrinfo stays) |
| concurrency, lock, latch, crash, DML, vacuum, checkpoint, HA, nested statement | not applicable: the diff touches one thread's executor state, no page or durable state |
| inner scan rescanned per outer row | not modeled (restart of the partition list); the TC's GROUP BY derived table and the review runs read the partitioned table as the outer scan |

## Properties

`NoFreedRead` (C1), `ReadsCurrent` (C2), `IndInv` (`TypeOK`, `ReadsCurrent`, `NoFreedRead`, `CurOnly`, `PendingReached`,
`BufLive`, `StartIdle`, `ScanPart`, `DoneLast`).

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-merge-base` | merge-base 5755e1c95: the walk of an arithmetic node skips `pred` | `NoFreedRead` | C1 |
| `mutant-merge-base-result` | the same | `ReadsCurrent` | C2 |
| `mutant-no-reset` | no reset at the switch | `NoFreedRead` | C1 |
| `mutant-reset-first-only` | caches reset only before the first partition | `ReadsCurrent` | C2 |
| `mutant-no-slot-reset` | `cache_slot` not reset with `cache_dbvalp` | `NoFreedRead` | C1 |

## Witnesses

`witness-predlater`: a CASE-condition leaf resolves its cache again on a later partition (the head's new reset fires).

## Dead expressions

None reported.

## Bounds

Main: leaves {a, b, c} with c under a CASE condition, two attrinfos (pred, rest), 3 calls. Scale: 4 leaves (two under a
condition), 4 calls. Apalache: `CInit` (main constants), one step from any IndInv state. Values are not modeled: a read
is right when it goes through the current array.

## Trace validation

Instrumented build: `f5e605f98` + `TLATRACE` (scratch worktree `pr8603-tla`, additions only, 59 lines, patch script
`.git_ignored_dir/scratch/pr8603/tla-instr/instr.py`): `Switch` at the top of `qexec_init_next_partition` (which also
registers the spec's four attrinfos), `Reset` in `qexec_reset_regu_variable` TYPE_ATTR_ID with `k=pred` while the walk is
inside `arithptr->pred`, `Read` in the inline and slow fetch paths for a leaf of a registered attrinfo, with the array
address (`base`) and whether the pointer lies inside it (`cur`). optdebug, `libcubrid.so.11.5` sha256
`c4cfebcc52b6004c...`; CS mode, 3-partition table with 6 rows, one statement per run (trace file truncated between).

| cfg | Run | Result |
|---|---|---|
| `witness-trace-case` | `(case when b = 1 then 1 else 0 end) = 1` (22 events; partitions 1 and 2 got the same array address) | accepted |
| `witness-trace-isnull` | `(a + 1 = -1) is null or b = 4` (36) | accepted |
| `witness-trace-exists` | CASE with a correlated NOT EXISTS plus a second CASE (30; two attrinfos) | accepted |
| `witness-trace-ifcast` | `if (cast(0 as varchar) = '3' or x.b = 1, 1, 0) = 1` (22) | accepted |
| `reject-drop-pred-reset` | the CASE run without the condition leaf's Reset at the second partition | refused (depth 11) |
| `reject-hit-after-reset` | the first read after the third partition's reset logged as a cache hit | refused (depth 20) |
| `reject-stale-read` | a read logged outside its attrinfo's current array | refused (depth 21) |

## Counterexamples

Correct-variant counterexamples during modeling, both model errors: `CurOnly` held during the walk (a leaf not yet
reached still points into the freed array, and nothing reads then: `qexec_init_next_partition` runs the walk before the
next open), and one array per spec (`witness-trace-exists` refused at event 7: the spec holds `cache_pred` and
`cache_rest`, each with its own array). Fixed in the spec; none left.

## Findings

None from the model.

## Result

- 2026-11-19, `tools/tla/tla-check .claude/review/PR-8603/tla/partition-cache-reset` -> `RESULT: OK` (16 cfgs), run dir
  `.git_ignored_dir/scratch/tla/partition-cache-reset-20261119-141044-3490930`.
- main 7,003 generated / 2,084 distinct, depth 20; scale 80,545 / 18,668, depth 30; Apalache IndInv inductive (4 s);
  5 mutants rejected; 1 witness reached.
- Trace: 4 runs (22 + 36 + 30 + 22 events) accepted, 3 corrupted runs refused, on f5e605f98 + TLATRACE, optdebug CS.
- spec sha256: `PartitionCacheReset.tla` a54f8266...7c5a76, `PartitionCacheResetTrace.tla` 3929ddf5...87192f.
- TLAPS 요청 없음.
