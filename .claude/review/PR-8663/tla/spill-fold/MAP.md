# SpillFold — PR 8663 (CBRD-28181), head 615d10946b

Code: PR head `615d10946b73d24ca13bb174a1b175b2d318701c` (merge-base develop `030b650ff7`), `src/query/query_executor.c`
(`qexec_hash_gby_agg_tuple` eviction loop, `qexec_gby_spill_check`, `qexec_gby_spill_group`, `qexec_gby_spill_table`,
`qexec_gby_spill_open`, `qexec_gby_spill_link`, `qexec_gby_hash_merge` from `fold:`), `src/query/list_file.c`
(`qfile_connect_list`). State-shaped: the serial hash GROUP BY of one scan (a spill exists only on the serial path:
`qexec_gby_hash_merge` sets `parallel = false` when `spill != NULL`). Scope: the spill and the fold of r2's commit
`615d10946`; `g_order_free`, COUNT(DISTINCT) in memory and the parallel merge are outside the model (r1 relied on CI
and the other reviewers for them, this round too).

## Claim and sources

| # | Claim | Kind | Source |
|---|---|---|---|
| C1 | The groups and their aggregates are develop's (no row lost or counted twice across eviction, partitions and fold) | equivalence | PR Purpose, JIRA CBRD-28181 Expected Result |
| C2 | A group's first tuple (a column neither key nor aggregate) is the first row of its key, as develop's | equivalence | `615d10946` message, HyunukLee review 4673340987 |

## Refinement map (model -> code, head)

| Model | Code | One step because |
|---|---|---|
| `Row` (hit) | `qexec_hash_gby_agg_tuple`: the key's entry found, accumulators updated, the entry moved to the LRU tail | one thread, one row |
| `Row` (new group, evict) | the eviction loop: `lru_head`; `to_parts = spill->active`; `qexec_gby_spill_group` (partition `qexec_gby_merge_part_of_hash (key_hash, 64, 1)`) or `qdata_save_agg_hentry_to_list` + the first tuple to `groupby_list` | one row |
| `Step.active` | `qexec_gby_spill_check`: every 1024 evictions, `group_count * (keep_first ? 2 : 1) >= 3 * key sketch` -> `spill->active` (the model: re-creations reach `Th`, the same monotone switch) | one call |
| `End` (table) | `qexec_gby_spill_table`: the table's groups to their partitions after the evicted ones | end of input |
| `End` (fold) | `qexec_gby_hash_merge` `fold:`: with leftovers, new lists per partition from `qexec_gby_spill_open`, `qexec_gby_merge_split_list` / `qexec_gby_spill_hash_partials` of the unsorted and partial lists into them, then `qexec_gby_spill_link` puts the partition's own list behind (`qfile_connect_list`, both `QFILE_FLAG_NO_MEMBUF`); the merge reads each partition in list order, the first entry giving the first tuple | the leader alone |
| `End` (no partitions) | develop's sort of the unsorted list in eviction order | |

## Fault model

| Fault | Modeled as |
|---|---|
| error in a list write, open or link | the statement fails, `end:` frees `row_parts`/`part_parts` and the spill lists apart (a linked list is owned by its base through `dependent_list_id`): not modeled, no answer |
| interrupt | the statement fails: not modeled |
| OOM in the spill structures | `er_set` + failure (r1 review fix): not modeled |
| concurrency, lock, latch, crash, DML, vacuum, HA | not applicable: the leader's private lists |
| parallel merge | not reached with a spill (`parallel = false`) |

## Properties

`SameGroups` (C1), `FirstTuple` (C2), `IndInv` (TLC inductive: the state is the replay of the rows read so far).

## Mutants

| cfg | Variant | Rejected by | Claim |
|---|---|---|---|
| `mutant-partitions-first` | `1d41976a2` (r1 head): the partition's own list before the leftovers | `FirstTuple` | C2 |
| `mutant-table-first` | the table's groups written before the evicted ones | `FirstTuple` | C2 |
| `mutant-drop-leftovers` | the leftovers left out of the fold | `SameGroups` | C1 |

## Witnesses

`witness-left-and-parts` (the partitions turn on after some groups went to the leftovers: the case `615d10946` orders).

## Dead expressions

None reported.

## Bounds

N = 6 rows over 3 keys, a table of 2 groups, the partitions on at the first re-creation; scale N = 7 over 4 keys,
on at the second. Two partitions (`Part(k) = k % 2`); the code's 64 partitions only spread keys further. Inductive:
TLC from every replay state at N = 5 (Apalache takes no `Seq`, cubrid-tla P42/P59).

## Trace validation

Instrumented build: `615d10946b` + `TLATRACE` (scratch worktree `pr8663-tla`, additions only, script
`.git_ignored_dir/scratch/batch1124/tla/instr8663.py` plus `Open` and `partial=`): `Open` at the spill's allocation,
`Evict` in the eviction loop of `qexec_hash_gby_agg_tuple` (`act` = `to_parts`), `Spill` in `qexec_gby_spill_group`
(`partial` = whether it writes a partial entry: `tuple_count > 0`), `Activate` in `qexec_gby_spill_check`,
`SplitLeft` before the leftovers' split, `Link` before `qexec_gby_spill_link` of the partial lists. optdebug, SA mode,
`max_agg_hash_size=32K`, 9,000 rows over 800 keys (`mod (mod (rownum * 7919, 5003), 800)`).

| cfg | Run | Result |
|---|---|---|
| `witness-trace-r9000` | `select sum (id), count (*) from (select k, id from f group by k) x`: 1,024 evictions to the leftovers, Activate, 154 to the partitions, the table's groups, SplitLeft (1,024 partial entries), 64 Links; then the second statement's hash GROUP BY (no partitions). 2,954 events; first-row sum 1942314 = develop's | accepted |
| `reject-drop-spill` | one partial-writing Spill dropped: its partition's Link carries one entry more | refused |
| `reject-left-after-activate` | an eviction after Activate logged as one to the leftovers | refused |
| `reject-link-before-split` | the first Link before SplitLeft (`seq` renumbered: `trace2tla` orders events by `seq`) | refused |

Develop comparison (merge-base `030b650ff` optdebug, the same conf): 6,000 rows give 2802270 on both develop and the
head (the partitions do not turn on; develop's own first-row choice), 9,000 and 200,000 rows give 1942314 on both.

## Counterexamples

None on the head.

## Findings

None.

## Result

- 2026-11-24, `tools/tla/tla-check .claude/review/PR-8663/tla/spill-fold` -> `RESULT: OK` (11 cfgs: main, scale, 3
  mutants rejected, 1 witness, TLC inductive, 1 trace run accepted, 3 corrupted runs refused). Run dir
  `.git_ignored_dir/scratch/tla/spill-fold-20261124-141228-1823944`.
- spec sha256: `SpillFold.tla` 1cf228aa34fc40cc; `SpillFoldTrace.tla` b2d10bc0eb350b4d; `SpillFoldTraceData.tla` b989f7a3892915dd.
- Engine: `615d10946b` + TLATRACE, optdebug, SA. TLAPS 요청 없음.
