# OvcPx — PR #8906 (`0cc66236aa`) parallel sort: which merges pick with the loser tree

Scope: the leader/worker hand-off 0cc66236aa adds to the parallel sort (`sort_listfile ()` after
`SORT_WAIT_PARALLEL`). A worker's runs carry offset-value codes (OVC) or not; each merge decides once, at its
start, whether it picks with the loser tree on the codes (`use_tree`). A merge without the tree copies each
record's code unchanged, so the code it writes is against the record before it in its *input* run; when two or
more input runs carry exact codes, the output's codes are false ("stale"). The sequential OVC logic itself
(`sort_ovc_cmp`, `sort_ovc_rebase`, `sort_ovc_compose`, the tree's matches) is single-thread code and is not
modeled here (review report: differential runs on optdebug, which asserts every code-decided match against the
comparator).

## Claim and sources

| # | Kind | Claim | Source |
|---|---|---|---|
| C1 | safety | No merge that picks with the loser tree reads a run whose codes a merge without it left stale. | `external_sort.c` comment at the combine in `sort_listfile ()` ("a run another merge wrote keeps the codes of its input when that merge did not use the loser tree"); PR body "병렬 정렬은 워커들의 판정을 합쳐 ... 섞이면 안 됨" |
| C2 | safety | Every merge after the join (merge-queue pool contexts, the leader's put merge) picks the same way. | same comment ("every merge of the worker runs from here on picks the same way"); PR body |
| C3 | safety | The leader reads and writes `px_sort_param[i].ovc_tree` / `nk_off` only after every worker finished its in-phase and its own merge. | data-race freedom of shared worker parameters (the leader/worker rule of cubrid-pr-review P5) |
| C4 | safety (cost) | A run that carries exact codes is merged with the tree: codes are not built for a merge that ignores them. | PR body "코드는 ... 만들고, 트리는 코드를 가진 런이 있거나 ... 씁니다"; `sort_run_flush ()` sets `ovc_tree` when it writes codes (P83 cost claim) |
| C5 | liveness | The sort finishes. | any query |

## Refinement map (model -> code, head `0cc66236aa`)

| Model | Code | One step because |
|---|---|---|
| `FlushCO(w, coded, off)` | worker thread: `sort_inphase_sort ()` -> `sort_run_sort ()` (`sort_nk_run_sort ()` may set `sort_param->nk_off`, gives codes when `ovc_want`) -> `sort_run_flush ()` (`codes != NULL` -> `sort_param->ovc_tree = true`) | `px_sort_param[w]` is written by worker `w` only until the join (single owner) |
| `EndIn(w)` | `sort_inphase_sort ()` returns (an empty worker flushed nothing) | single owner |
| `WMerge(w)` | `sort_listfile_internal ()`: `tot_runs > 1` -> `sort_exphase_merge ()` / `_elim_dup ()`, `use_tree = ovc_on && (ovc_tree \|\| nk_off)` read once at its start; all passes use it | single owner; one decision per call |
| `Combine` | `sort_listfile ()` after `SORT_WAIT_PARALLEL`: OR over `px_sort_param[i].ovc_tree \|\| nk_off` into `sort_param->ovc_tree`, written back to every `px_sort_param[i].ovc_tree` | runs in the leader after every worker signalled `complete_cond` under `px_mtx`; no worker thread is live |
| `Enqueue` | `sort_end_parallelism ()` -> `sort_merge_queue_enqueue_initial_runs ()` (one run per worker that has one) | leader, before any dispatch |
| `Dispatch(p, S)` | `sort_merge_queue_try_dispatch ()` under `qctx->mtx`: `k = MIN (queue, SORT_PX_MERGE_FILES, queue + in_flight - target + 1)`, `sort_merge_queue_acquire_ctx ()`, `sort_merge_queue_setup_ctx ()` | under `qctx->mtx` |
| `PoolMergeP(p)` | `sort_merge_nruns_queue_cb ()` -> `sort_merge_nruns ()` -> `sort_exphase_merge ()` on `px_sort_param[pool]` (reads that slot's `ovc_tree`, `nk_off`), then enqueue + release under `qctx->mtx` | the slot's flags are read-only after `Combine`; the result is enqueued under the mutex |
| `Final` | orderby (`SORT_ORDER_BY`): `sort_merge_queue_stage_final_run ()` + `sort_split_last_run ()` -> `sort_put_result_from_tmpfile ()` (no merge). put (`SORT_ORDER_WITH_LIMIT`, `SORT_GROUP_BY`, `SORT_ANALYTIC`): `sort_merge_worker_runs_for_put ()` (target `SORT_MAX_HALF_FILES`) then `sort_put_worker_runs ()` -> `sort_exphase_merge ()` on the leader's `sort_param` (`nk_off` false there) | leader, after `sort_merge_queue_run ()` saw `in_flight == 0` |
| `wrongOrder`, `wasted`, `race`, `methods` | ghosts for C1, C4, C3, C2 | |

Every function of the diff on this path: `sort_run_flush ()` (flag), `sort_exphase_merge ()` / `_elim_dup ()`
(`use_tree`), `sort_listfile ()` (combine), `sort_copy_sort_param ()` (resets `ovc_*` per slot; initial state of
the model), `sort_return_used_resources ()` (frees `ovc_codes` per slot after the join: not a step, each slot's
array is its worker's own).

## Properties

| Name | Kind | Claim |
|---|---|---|
| `TypeOK` | invariant | — |
| `NoWrongOrder` | invariant | C1 |
| `Uniform` | invariant | C2 |
| `NoRace` | invariant | C3 |
| `NoWaste` | invariant | C4 |
| `Finishes` | liveness (`FairSpec`, `OvcPx.finishes.cfg`) | C5 |
| `IndInv` | inductive invariant (Apalache, `OvcPxInd.apalache-indinv.cfg`) | C1-C4 as conjuncts `InvGhosts`, `InvMethods` |

## Fault model

| Fault | Modeled as / not applicable |
|---|---|
| error return | not modeled: a worker or merge error ends the sort with the error (`px_status`, `has_error` drains the queue); no merge runs after it, so no code is read |
| interrupt / query cancel | same as an error |
| OOM of `ovc_codes` (`realloc` fails) | `FlushCO` with `coded = FALSE`: `codes_on` is false and the run is flushed with unknown codes |
| a worker with no rows | `EndIn` with `wRuns = 0`; `Enqueue` skips it |
| lock timeout, latch, crash, vacuum, DML, HA, nested statement | not applicable: temp files of one sort, no shared page latch or lock in this hand-off |
| spurious wakeup | the join and the queue wait loop on their predicates (`SORT_WAIT_PARALLEL`, `sort_merge_queue_run ()`); modeled by the enabling conditions |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-no-propagate` | the combined value is not written back to `px_sort_param[i]` | `NoWrongOrder` violated | C1 |
| `mutant-early-combine` | the leader combines before the join | `NoRace` violated | C3 |
| `mutant-no-nkoff` | `nk_off` left out of the OR | `Uniform` violated | C2 |
| `mutant-no-flush-flag` | `sort_run_flush ()` does not set `ovc_tree` | `NoWaste` violated | C4 |
| `mutant-no-release` | a queued merge does not release its pool context (`sort_merge_queue_release_ctx ()` left out) | deadlock: no free context, `sort_merge_queue_run ()` waits forever | C5 |

`mutant-no-nkoff` violates only C2: without codes anywhere no run is stale, so the pool that picks with the tree
reads only unknown codes (correct, the comparator decides). C2 is the PR's own text; the review session narrows
it to consistency (P41).

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-tree-in-queue` | a merge after the join picks with the tree |
| `witness-mixed-workers` | one worker merged its runs without the tree, another with it |
| `witness-tree-over-plain` | the sort ends after a tree merge read a worker's run that worker merged without the tree |
| `OvcPxTrace.witness-trace-*` | the four recorded runs below are behaviors of the spec |
| `OvcPxTrace.reject-combine-early` | `traces/orderby_q-combine-early.log` (Combine moved before the last WMerge) is refused |

## Trace validation (cubrid-tla P97)

Head `0cc66236aa` gha-ci optdebug tarball (`libcubrid.so` sha256 `023e8d0b5f95c585...`), uprobes at source lines
(`traces/record.sh` in the review scratch, `r6fl` `sort_run_flush:20`, `r6mg` `sort_exphase_merge:66`, `r6md`
`sort_exphase_merge_elim_dup:68`, `r6cb` `sort_listfile:206`, `r6pb` `sort_copy_sort_param`), CS server,
`sort_buffer_size=64K`, `parallelism=8`, `parallel_sort_page_threshold=16`, table `t6a` (200,000 rows);
`traces/conv.py` maps each event's `sort_param` to its `px_sort_param` slot (`sizeof (SORT_PARAM)` = 1224).

| run | query | workers | events |
|---|---|---|---|
| `traces/orderby.log` (`TrOrderByLimit`) | `order by mk limit 100000000` (put) | 5 (4 with rows) | 114 Flush (69 coded), 4 WMerge, Combine, Final |
| `traces/groupby.log` (`TrGroupBy`) | `group by mk` | 2 | 6 Flush, 2 WMerge, Combine, Final |
| `traces/orderby_lp.log` (`TrNkOff`) | `order by lp` (250-byte common prefix: `nk_off`) | 7 | 171 Flush (0 coded, nk_off), 7 WMerge with the tree, Combine, Final |
| `traces/orderby_q.log` (`TrOrderByQueue`) | `select mk, id from t6a order by mk` (merge queue) | 6 | 131 Flush (72 coded), 6 WMerge, Combine, 3 PoolMerge |

## Bounds and limits

- TLC: N = 3 workers, MaxFlush = 2, K = 2, PutTarget = 2, PoolN = 2 (main); N = 4, MaxFlush = 3, K = 3 (scale);
  OvcOn = FALSE (`ovc-off`); liveness at N = 2.
- Apalache: IndInv inductive with N = 3, PoolN = 2 fixed; MaxFlush, K, PutTarget over every natural, OvcOn both.
- TLAPS 요청 없음.

## Result

2026-12-09, `RESULT: OK` — run dir `.git_ignored_dir/scratch/tla/ovc-px-20261209-013217-3393278`.

| cfg | result |
|---|---|
| `OvcPx` | pass, 175,350 / 57,692 states, depth 20 |
| `OvcPx.scale-4w` | pass, 27,057,850 / 5,586,216 states, depth 28, 287 s |
| `OvcPx.ovc-off` | pass, 25,226 / 9,244 |
| `OvcPx.finishes` (C5, FairSpec) | pass, 4,834 / 2,328 |
| mutants | no-propagate -> NoWrongOrder, early-combine -> NoRace, no-nkoff -> Uniform, no-flush-flag -> NoWaste, no-release -> deadlock |
| witnesses | tree-in-queue, mixed-workers, tree-over-plain reached |
| `OvcPxInd.apalache-indinv` | pass (Apalache, 393 s): IndInv inductive with N = 3, PoolN = 2; MaxFlush, K, PutTarget over every natural |
| trace | 4 recorded runs accepted (depth 14, 128, 148, 190), `reject-combine-early` refused (stops at depth 139) |

Counterexamples on the way, all classified: 3 Apalache CTIs from unreachable states (an OvcOn = FALSE state with an exact run, a worker run whose fields differ from `wOut`, a worker with no run but `wExact`) -> IndInv strengthened; a liveness model error (a worker with no rows could not reach `EndIn`) -> `EndIn` without a run; a step too coarse (`PoolMerge` took dispatch and merge as one step, the 6-worker queue run needs 4 + 2 + 2) -> `Dispatch` / `PoolMergeP` (cubrid-tla P24 case). TLAPS 요청 없음. Engine sha `0cc66236aa`, build gha-ci optdebug `libcubrid.so` `023e8d0b5f95c585`.

spec sha256 (summary.txt): `OvcPx.tla` a1d78ed4a2e1aaad..., `OvcPxInd.tla` 804edc92a7e7d9bd..., `OvcPxTrace.tla` dfc73545d93f3b50..., `OvcPxTraceData.tla` 22cb27085b5662fb...
