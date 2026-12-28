# NkSort — PR #8906 (`e423ca470cb6`) TLA+ Verification Map

## Claim and sources

| ID | Kind | Claim | Source |
|---|---|---|---|
| C1 | safety | `sort_inphase_sort ()` keeps `index_buff == index_area - 1 - numrecs * (1 + nk_slots)` and `item_ptr <= index_buff` on every accept and `SORT_ELIM_DUP` reuse, and `sort_nk_run_sort ()` satisfies `ents + 2*n <= base` without allocating outside the sort buffer. | PR #8906 commit `a1d4298ae7`, `src/storage/external_sort.c:1675-1676, 2395-2398, 2444-2448, 2510-2519, 2677-2680` |
| C2 | safety | `qfile_compare_partial_sort_record ()` / `qfile_compare_all_sort_record ()` / `qfile_compare_sort_nk ()` match full key comparison: bypass NK when `nkeys < nk_key_cnt` (ROLLUP/analytic), cap `nk_nkeys` at `sort_prefix_size` on `use_cmp_dom` (MEDIAN), fall back to `first = 0` when both keys are truncated and prefix-equal, and fall back to `first = nk_nkeys` when `nk_nkeys < nkeys`. | CBRD-28357, PR #8906 body, `src/query/list_file.c:3455-3462, 4942-5187`, `src/query/query_executor.c:34619` |
| C3 | safety | `sort_nk_run_sort ()` sorts all `limit + sort_numrecs` slots (preserving already-sorted `SORT_ELIM_DUP` slots across reuse) and orders equal keys in descending slot index order (ascending input order), including on `asc` and `desc` fast paths. | CBRD-28358, PR #8906 body, `src/storage/external_sort.c:1680-1760` |
| C4 | safety | On `SORT_ERROR_OCCURRED`, `sort_inphase_sort ()` exits cleanly without accepting further records; on normal completion under `SORT_DUP`, every accepted record is emitted or flushed (`totalOut = totalIn`). | CBRD-28360, `src/storage/external_sort.c:2468-2471, 2523-2555, 2708-2741` |

## Refinement map

Every state variable is thread-local to one sort execution (`SORT_PARAM` + `SORTKEY_INFO`, read-only shared across parallel sort workers after `qfile_sort_nk_init ()` / `qfile_sort_nk_limit ()`).

| Action | Code site | Variables read/written | One step because |
|---|---|---|---|
| `InitSort` | `src/query/list_file.c:qfile_sort_nk_init` (`:3400-3449`) | `nkKeyCnt`, `nkNkeys`, `curNkeys`, `hasInterp`, `interpIdx`, `phase` | Single-threaded setup before any sort record is built or worker spawned. |
| `NkLimit` | `src/query/query_executor.c:qexec_plan_interpolation_sort_key` (`:34619`) -> `src/query/list_file.c:qfile_sort_nk_limit` (`:3456-3462`) | `nkNkeys`, `nkLimitHit` | Single-threaded setup during `qexec_initialize_analytic_state` before `sort_listfile`. |
| `AcceptRec` | `src/storage/external_sort.c:sort_inphase_sort` (`:2444-2457, 2671-2683`) | `itemPtr`, `indexArea`, `indexBuff`, `numrecs`, `chainedRecs`, `totalIn`, `bufViolation` | Thread-local sort buffer (`sort_param->internal_memory`), single owner. |
| `TriggerSort` | `src/storage/external_sort.c:sort_inphase_sort` (`:2478, 2697`) | `indexArea`, `phase` | Single-owner transition from filling to `sort_run_sort ()`. |
| `RunSort` | `src/storage/external_sort.c:sort_run_sort` (`:1680-1707`) -> `sort_nk_run_sort` (`:1545-1643`) | `itemPtr`, `indexArea`, `numrecs`, `chainedRecs`, `phase`, `bufViolation`, `tieOrderViolation` | Thread-local sort buffer, single owner. |
| `ReuseElimDup` | `src/storage/external_sort.c:sort_inphase_sort` (`:2505-2520`) | `indexArea`, `indexBuff`, `sortNumrecs`, `reuseHit`, `phase`, `bufViolation` | Thread-local sort buffer, single owner. |
| `FlushOrEmit` | `src/storage/external_sort.c:sort_inphase_sort` (`:2523-2555, 2708-2741`) | `totalOut`, `numrecs`, `chainedRecs`, `sortNumrecs`, `itemPtr`, `indexArea`, `indexBuff`, `flushedRuns`, `phase` | Single-owner flush/emit of one run. |
| `CompareNk` | `src/query/list_file.c:qfile_compare_partial_sort_record` (`:5000-5004`), `qfile_compare_all_sort_record` (`:5175-5180`), `qfile_compare_sort_nk` (`:4943-4988`) | `curNkeys`, `cmpMismatch`, `truncFallbackHit`, `partialBypassHit` | Pure read of immutable `SORT_REC` and `SORTKEY_INFO` fields. |
| `InputError` | `src/storage/external_sort.c:sort_inphase_sort` (`:2468-2471`) | `phase`, `errSwallowed` | Single-owner error return from `get_fn`. |

Not modeled as state-machine steps (verified statically and by BASE-vs-HEAD differential runtime probe on optdebug CS server):
- `src/object/object_primitive.c:mr_data_cmpdisk_numeric` (pure byte comparator, verified by code inspection and 25-query differential probe).
- `src/base/language_support.c:lang_sort_key_kind`, `lang_sort_key_put` (pure byte encoder, verified by code inspection and all-collation differential probe).
- `src/query/list_file.c:qfile_sort_nk_put_*`, `qfile_build_sort_rec` (pure record serialization, verified by code inspection and differential probe).

## Properties

| Property | Claim | Checked by |
|---|---|---|
| `NoBufViolation` | C1 | `NkSort.cfg`, `NkSort.scale-1.cfg`, `NkSort.apalache-indinv.cfg` (`IndInv`) |
| `NoCmpMismatch` | C2 | `NkSort.cfg`, `NkSort.scale-1.cfg`, `NkSort.apalache-indinv.cfg` (`IndInv`) |
| `NoTieOrderViolation` | C3 | `NkSort.cfg`, `NkSort.scale-1.cfg`, `NkSort.apalache-indinv.cfg` (`IndInv`) |
| `NoErrSwallowed` | C4 | `NkSort.cfg`, `NkSort.scale-1.cfg`, `NkSort.apalache-indinv.cfg` (`IndInv`) |
| `NoLostRecords` | C4 | `NkSort.cfg`, `NkSort.scale-1.cfg`, `NkSort.apalache-indinv.cfg` (`IndInv`) |

## Fault table

| Fault | Status | Reason / where modeled |
|---|---|---|
| error return | modeled | `InputError` (`SORT_ERROR_OCCURRED` from `get_fn`, e.g. OOM/decompress error in `qfile_sort_nk_put_string`) |
| interrupt / query cancel | N/A | Checked inside `get_fn` / `put_fn` and surfaced as `SORT_ERROR_OCCURRED` (covered by `InputError`) |
| lock timeout, deadlock victim | N/A | Sort operates on private temp list files and sort buffers; takes no transaction locks |
| conditional latch failure | N/A | PR 8906 changes no page-buffer latch calls |
| OOM | modeled | `qfile_sort_nk_put_string` `db_private_alloc` failure returns `-1` -> `ER_FAILED` -> `SORT_ERROR_OCCURRED` (`InputError`); `sort_nk_run_sort` allocates nothing outside the sort buffer |
| crash / `kill -9` | N/A | Sort temp files are ephemeral per query and cleaned up on restart; PR 8906 changes no WAL or durable writes |
| spurious wakeup | N/A | PR 8906 adds no condition waits or locks |
| concurrent DML | N/A | Input list file is materialized before sorting; sort buffers are per-thread |
| vacuum | N/A | Sort reads materialized list tuples, not heap MVCC versions |
| checkpoint, page flush, page replacement | N/A | Sort temp pages are private to the sort run |
| HA log apply | N/A | Query-local sort path; no replicated state |
| nested statement (SP SQL) | N/A | Sort uses no statement snapshot directly |

## Mutants

| Cfg | Mutant | Target claim |
|---|---|---|
| `NkSort.mutant-no-nk-slots.cfg` | `"no_nk_slots"` | C1 (`NoBufViolation`) |
| `NkSort.mutant-no-reuse-nk-slots.cfg` | `"no_reuse_nk_slots"` | C1 (`NoBufViolation`) |
| `NkSort.mutant-nk-on-partial-nkeys.cfg` | `"nk_on_partial_nkeys"` | C2 (`NoCmpMismatch`) |
| `NkSort.mutant-no-trunc-fallback.cfg` | `"no_trunc_fallback"` | C2 (`NoCmpMismatch`) |
| `NkSort.mutant-no-nk-limit.cfg` | `"no_nk_limit"` | C2 (`NoCmpMismatch`) |
| `NkSort.mutant-wrong-asc-tie.cfg` | `"wrong_asc_tie"` | C3 (`NoTieOrderViolation`) |
| `NkSort.mutant-drop-sort-numrecs.cfg` | `"drop_sort_numrecs"` | C3 (`NoTieOrderViolation`) |
| `NkSort.mutant-swallow-error.cfg` | `"swallow_error"` | C4 (`NoErrSwallowed`) |

## Witnesses

| Cfg | Property | Outcome reached |
|---|---|---|
| `NkSort.witness-elim-dup-reuse.cfg` | `NotReuseHit` | `SORT_ELIM_DUP` buffer reuse with `sort_numrecs > 0` |
| `NkSort.witness-trunc-fallback.cfg` | `NotTruncFallback` | Both-truncated prefix-equal fallback to `first = 0` |
| `NkSort.witness-partial-nkeys.cfg` | `NotPartialBypass` | Partial-key (`nkeys < nk_key_cnt`) NK bypass |
| `NkSort.witness-nk-limit.cfg` | `NotNkLimit` | `qfile_sort_nk_limit ()` cap on interpolation key |

## Trace validation

Recorded on instrumented optdebug build `/home/cubrid/optdebug/CUBRID-pr8906-instr` (PR #8906 HEAD `e423ca470cb622243fb449783a1d9e22e29162cf`, `libcubrid.so.11.5` sha256 `3d9eb69cc28f0bb1be6ba6b4d1083befbdbecd52a463760df7623de48686cadd`, pure-addition instrumentation):
- Accepted:
  - `NkSortTrace.witness-trace-trunc-tail.cfg` (`TruncTailRun`, 18 events: >240B truncated key + BIT tail fallback)
  - `NkSortTrace.witness-trace-median-limit.cfg` (`MedianLimitRun`, 20 events: `qfile_sort_nk_limit` + `tail` + `partial_bypass` + `SORT_DUP` chaining `n=5 -> m=3`)
  - `NkSortTrace.witness-trace-presorted.cfg` (`PresortedRun`, 9 events: pre-sorted fast path `desc`)
  - `NkSortTrace.witness-trace-elim-dup-reuse.cfg` (`ElimDupReuseRun`, 458 events: 2x `ReuseElimDup` + 3x `RunSort` on 64K sort buffer)
- Rejected:
  - `NkSortTrace.reject-late-nklimit.cfg` (`CorruptLateNkLimit`: `NkLimit` swapped after first `AcceptRec`)
  - `NkSortTrace.reject-emit-without-sort.cfg` (`CorruptEmitWithoutSort`: `RunSort` dropped before `EmitDirect`)

## Dead expressions

- `NkSort.tla:287`, `NkSort.tla:288`: mutant-only branch (`Mutant = "swallow_error"`) in `InputError`; exercised and killed by `NkSort.mutant-swallow-error.cfg`.

## Bounds

- Main cfg: `BufCap = 24, NkSlots = 4, RecSlots = 4, MaxIn = 4, MaxKeys = 2, Faults = TRUE`
- Scale cfg: `BufCap = 36, NkSlots = 4, RecSlots = 4, MaxIn = 5, MaxKeys = 3, Faults = TRUE`
- Apalache inductive check: `BufCap, NkSlots, RecSlots, MaxIn, MaxKeys \in Nat` (unbounded integers), `Faults = TRUE`, `Mutant = "none"`
- TLAPS: 요청 없음

## Result

- Date: 2026-12-04
- Verdict: `RESULT: OK`
- Run dir: `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/nk-sort-20261204-013007-3001362`
- Engine build for trace validation: PR #8906 HEAD `e423ca470cb622243fb449783a1d9e22e29162cf`, optdebug `/home/cubrid/optdebug/CUBRID-pr8906-instr`, `libcubrid.so.11.5` sha256 `3d9eb69cc28f0bb1be6ba6b4d1083befbdbecd52a463760df7623de48686cadd`
- Per-cfg summary:
  - `NkSort`: PASS, states=13215/2718, depth=18, 2s
  - `NkSort.scale-1`: PASS, states=61682/11312, depth=19, 3s
  - `NkSort.apalache-indinv`: PASS (Apalache 0.62.4, `--cinit=CInit --length=1 --no-deadlock`, 5s)
  - 8 mutants (`no-nk-slots`, `no-reuse-nk-slots`, `nk-on-partial-nkeys`, `no-trunc-fallback`, `no-nk-limit`, `wrong-asc-tie`, `drop-sort-numrecs`, `swallow-error`): 8/8 PASS (all killed)
  - 4 witnesses (`elim-dup-reuse`, `trunc-fallback`, `partial-nkeys`, `nk-limit`): 4/4 PASS
  - 4 trace witnesses (`trunc-tail` 18 ev, `median-limit` 20 ev, `presorted` 9 ev, `elim-dup-reuse` 458 ev): 4/4 PASS
  - 2 trace rejects (`late-nklimit`, `emit-without-sort`): 2/2 PASS
- TLAPS: 요청 없음
- Spec sha256:
  - `238fdeab17cc252f903ba6dffa68c5183855b8e9e2e017d087ec5534d95e802f  NkSort.tla`
  - `e4d5e156abb7f369479b11977b17dca07732458fd416051a6502dd032886b3e6  NkSortTrace.tla`
  - `c341ff2dc63b32f74e09af151a66cb3b224f017e0794dc788f023efcc6111033  NkSortTraceData.tla`
  - `6bc6417e5e09f57b3b7a50bf8c404c9ba31ac5992361153fa89159db02dbff35  NkSort.apalache-indinv.cfg`
