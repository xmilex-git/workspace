# SQL pitfalls — seven rules and the cases behind them

Every rule here once let a wrong, empty or flaky case through. Read the whole file before writing a
case (Step 3) and walk it again before saving.

**The check.** Step 3 ends with `<rundir>/pitfalls.md`: one line per rule per `.sql` file, written
after reading that rule's cases:

```
| rule | file | verdict | evidence |
| 1 | cbrd_<N>_index.sql | clear | Case 5 answer: key range (a>= ? and a<= ?) or (a>= ? and a<= ?), two ranges |
| 2 | cbrd_<N>_index.sql | hit → Case 15 reworked | rank() read one key, all ranks 1 |
| 6 | cbrd_<N>_index.sql | n/a | no parameter set |
```

`clear` needs evidence (an answer token, a probe log); a bare yes is not a verdict. A `hit` is fixed
before the file is saved.

**Adding a case.** A miss that a reviewer, a bot, or a three-point run exposes gets one line under
its rule in the same commit that fixes it:
`CBRD-N (date, caught by <reviewer|greptile|pre OK|fix NOK|dev run>): <what was written> → <what
actually ran or was missed> → <fix>`. Lines older than this file carry only what the old rule said.
A new rule only when no rule fits; a reviewer's find is the first thing to re-check next time, so
the "caught by" part is never dropped.

---

## Rule 1 — The server runs the shape the case claims (positive control)

Rulebook: the rulebook's `sql/rules/test-perspectives.md` "Evidence in the answer file" (a hint or parameter took effect); this rule is the CUBRID-internal form of it.

A case that claims a shape — stays serial, stays parallel, reads the index, reads overlapping
ranges, reads keys spread over the index — names the answer line that proves the server saw that
shape: the number of ranges in `key range:`, the `rewritten query` line, `INDEX SCAN` against
`agl:`/`noscan`, `min_max_only: true`, `skip order by: true`, `ANALYTIC (sort: false)`, the
`parallel workers` line, `PARTITION`. When no answer line shows it, a control probe does: the same
data under the opposite setting (no ORDER BY, `PARALLEL(n)`, the hint dropped) must change the
result, and the PR body records the probe. The claim is otherwise hollow, and the three-point run
still says OK (the shell analogue is the first check of every shell case; this is the case's positive control, 양성 대조).

The usual reason the shape never arrives: **the client rewrites constants before the server sees
the query.** Overlapping constant ranges are merged into one, a constant LIKE becomes `=`, `BETWEEN`
or `IS NOT NULL`, MIN/MAX over an indexed column with no range becomes an aggregate lookup
(`noscan`, `agl:`) that opens no scan. A shape that must reach the server as written is bound as a
host variable (`prepare st from '... where (a between ? and ? or a between ? and ?) ...'; execute st
using 10, 100, 50, 200;`).

- CBRD-26722 (2026-10-13, caught by reviewer): overlapping OR ranges as constants in three cases →
  the client merged them, the answer's `key range` showed disjoint ranges, no parallel scan ever read
  an overlap → host variables through `prepare`/`execute using`; one shape (descending index) then
  exposed an engine defect (rows read twice), filed as CBRD-27593, which carries that case.
- CBRD-26722 (2026-10-13, caught by reviewer): `min(a), max(a) from t_idx` under `PARALLEL(4)` as
  the "MIN/MAX keeps the index scan serial" check → `noscan` (`agl: i_a`), no index scan at all → a
  range on the indexed column (`where a >= 0 using index i_a`), which is a min/max-only index scan
  (`min_max_only: true`) that stays serial. CBRD-26931 had the other side: a case that needs the
  *heap* scan keeps the MIN/MAX column unindexed.
- CBRD-29198 (2026-12-22, caught by the develop control run): a probe for parallel subquery jobs ran `update
  statistics` on its small tables → the new plan ran the subqueries one after another, and develop, which returns
  wrong rows as a job, looked right in all 54 executions → no statistics on those tables, and a line in the file that
  says why; `(parallel workers: 2, ...)` right under `SUBQUERY (uncorrelated)` is the control.
- CBRD-27181: a constant LIKE pattern never reaches the matcher (`qo_rewrite_like_terms`) → a case
  about LIKE evaluation keeps its patterns in a table column (join) or in the select list.
- CBRD-26722: `USING INDEX` must be the last clause, after WHERE, so it cannot be combined with
  GROUP BY or ORDER BY (-493). May-2026 points ignore `USING INDEX` on a narrow 2-column table and
  scan the heap while develop honors it → `FROM t FORCE INDEX (idx)` when an old point must read the
  index; the heap twin uses `IGNORE INDEX (idx)`.
- An index scan with no key range cannot be forced: `USING INDEX` is ignored and the heap is
  scanned. `FORCE INDEX` with a predicate only on a non-leading column of a composite index falls
  back to a heap scan; `INDEX_SS` reads every key, including keys with a NULL leading column.
- CBRD-27041: `ORDER BY` on the tested table's primary key let the optimizer read through the index
  and skip the sort, bypassing the heap-scan path under test → heap-path cases use a table without an
  index or order by a non-indexed column.
- CBRD-27100: a parallel index scan opens only under a buildvalue or mergeable-list gather (an
  aggregate without GROUP BY); a case that wants the index line keeps that shape.
- Hints apply per query block: a reference twin puts `no_parallel_scan` on every block (derived
  tables, subqueries), not only the outermost, or the twin is not serial.
- CBRD-27299: an outer-join case must not null-reject the inner side — `y.a is not null` turns the
  LEFT JOIN into an inner join and moves its ON terms into the residual set, so the ON path is no
  longer tested. A parallel hash join is sql-observable: under `test_mode` its floor is 2 pages and
  the trace shows `PROBE` with a `parallel workers` line.
- CBRD-27299 Case 10: a case that checks that sibling blocks stay parallel puts the tainted block
  (e.g. an undeclared function) in a **later** derived table, not the first: the main thread runs the
  first block itself, so a checker that misses that position changes neither the trace nor the
  result. The parallel subquery executor exists only with 2 or more clean sibling blocks.
- A path with no trace token (CREATE INDEX, a page-copy branch) is proved under gdb or by
  `er_log_debug` counts: verify.md §6a.
- CBRD-27664 (2026-10-19, caught by the lead's smoke): a GROUP BY skip inside a correlated subquery
  written as `where g = outer.k group by g` → the trace showed `SORT (group by)` with `hash: true`:
  a key bound by equality leaves nothing to skip → a range `g between outer.k and outer.k + 3`,
  checked for `group by nosort: true` in the subquery's plan.

- CBRD-28031 (2026-11-14, caught by a per-statement probe on an instrumented build): two join cases
  (`b.grp = a.grp`, `b.k between a.k and a.k + 20`) claimed the new path of the inner covered index
  scan → both read through the old list, because the executor memoizes every NL inner unless the
  planner drops it (`qo_nl_inner_memoize_is_useless`: a unique or near-unique outer key, or an
  expected hit ratio under 10%), and a memoized inner whose results exceed the memory limit prints no
  `MEMOIZE` line → the join cases use a unique outer key (`b.grp = a.id`), and a separate case keeps
  the memoized side with keys that repeat and small results, so that its trace prints `MEMOIZE`. The
  trace has no token for the new path, so the PR body records the probe (events counted for each
  tested statement).

- CBRD-28141 (2026-11-19, caught by reading the answer plans and gdb first hits): a descending sweep
  put `use_desc_idx` on a join with GROUP BY → the hint was dropped (absent from `Query stmt`) and the
  scan ran ascending; an exclusive range written on outer expressions (`i.k > n.x and i.k <= n.x + 10`)
  kept one bound as a key filter, so the scan had no upper key at all → the descending scan sits in a
  correlated scalar subquery (plan shows `desc_index forced`), and both bounds come from columns of one
  outer table (`i.k > r.lo and i.k <= r.hi`), so the plan shows them in one key range. A range whose
  bounds come from two outer tables made the inner a heap scan (190 s): one outer table carries both.

- CBRD-28032 (2026-11-25, caught by reading the first CTP result): an index join meant to show its outer
  index scan (`ordered use_idx`) had been drafted on `csql -S` plans → under CTP (CS mode, workers) the
  plan was `parallel idx-join` with a heap scan outside, so the claimed index line was absent → a plan
  case drafted in SA is read again in the first CTP result before its label is trusted; `parallel(0)`
  with a comment when the serial plan is the one the case is about.

- CBRD-28426 (2026-11-27, caught by reading the generated answer): a case claiming "this shape stays
  serial" got a twin meant to show the parallel plan (`... using index i(+) order by 1`) → the twin took
  `skip order by: true` and ran serial too, so the absent workers line proved nothing; the first draft of
  the tested query (ORDER BY over a serial in a select list subquery) also gave the pre build's answer →
  the twin is the nearest shape the fix keeps parallel (the same subquery as an operand), and both
  `parallel workers` lines are read in the answer before the label is written.

- CBRD-28430 (2026-11-28, caught by gha-ci on PR 8782): a shell case kept the heap lookup of its parallel
  index scans in key order with a PARALLEL_ENABLE stored function in the select list (a call bars the
  bitmap heap scan) → since CBRD-28426 the index scan of a block that calls a stored function runs no
  workers, so the positive control read `px_workers=none` → `cost_heap_fetch_per_oid=1` (a client
  parameter: conf or `set system parameters`) leaves a bitmap heap scan no gain at any size, and the scan
  stays parallel with the lookup in key order on develop and on the PR; the check that wants the bitmap
  sets the default 5 in its own session.

- CBRD-27041 (2026-12-05, caught by reviewer on cubrid-testcases#4758): Case 7 ran its own uncommitted
  changes through a `parallel(4)` query with no `show trace`, compared with a twin grouped by `grp` while
  the query summed the whole table, and the header said every tested query has a twin while Cases 11 and
  14 have none → a scan that went serial in such a transaction would still pass, and the blocks could not
  be compared line by line → each parallel query a case claims gets `recompile`, `show trace` and a
  `no_parallel_scan` twin with the same select list; one that must also read OOS values keeps the trace on
  a copy that skips those rows (Rule 4) and an untraced same-shape pair for the full table; the header
  names the cases without a twin.
- CBRD-28345 (2026-12-07, caught by reviewer on cubrid-testcases#4780): the serial twins of Cases 1-3 and
  the traced Case 9 queries carried `NO_PARALLEL_HEAP_SCAN`, the name CBRD-26722 replaced with
  `NO_PARALLEL_SCAN` → the engine ignored it, the answer's `rewritten query` printed only `ORDERED USE_HASH
  NO_PARALLEL_HASH_JOIN`, and the output was right only because `NO_PARALLEL_HASH_JOIN` keeps the driving
  scan serial too → `NO_PARALLEL_SCAN` (P22). The same session's shell case (private-ex #5512) carried the
  old name in four statements, serial only because its tables sat under `parallel_scan_page_threshold`.

## Rule 2 — The data must change the output when the path is wrong

Rulebook: the rulebook's `sql/rules/test-perspectives.md` "Evidence in the answer file" (data that takes the *bug path*, columns that tell rows apart).

Choose data so a lost row, a doubled row, a wrong key or a wrong order changes a result row. A
total that averages out, a single key, a 0-row DML, or a float printed by the driver passes a broken
path.

- Every group gets a **different row count**, and a count that equals no group's average; #3655
  (greptile): totals 108 and 24 hid a missing `o0.g` in the memo key because the groups averaged out.
- Output **groups or rows with `order by`**, not one total; `count(*)` alone only for an
  all-or-nothing check (0 vs all).
- CBRD-26722 (2026-10-08, caught by greptile): the order-skip and `rank()` queries read one key
  (`a >= 3999 and b = 5`), every row `(3999, 5)`, every rank 1 → a serial fallback lost to a parallel
  scan would still pass; widening to `a >= 3961` (one or two leaves) still came back in index order
  3/3 → distinct keys spread over the whole index with different row counts per key
  (`a >= 0 and mod(a, 400) = 1 and b <= 2`), proved by a control probe: the same scan without ORDER
  BY or the analytic under `PARALLEL(4)` prints the parallel line and returns keys out of order
  (5/6 on post, 6/6 on dev). Any "stays serial for an ordering reason" case (ORDER BY skip, analytic
  skip sort, KEYLIMIT, ROWNUM) is built this way.
- Float-producing aggregates (`AVG`, `STDDEV*`, `VAR*`) are wrapped (`round(avg(v), 2)`) or
  compared as integers: the CCI driver prints floats with another precision (cbrd_26711 needed a
  second `.answer_cci`). The 2026-10-08 "no CCI runs" decision is superseded (2026-11-03): the
  rulebook's `run_cci` step runs as verify.md §4's `sql_by_cci` run, and a differing output adds
  `.answer_cci`; the rounding keeps that file rare.
- A token that appears only when something happened at runtime (`MEMOIZE` prints only with hits)
  needs data that makes it happen (repeated keys).
- CBRD-26931 Case 8 (greptile): a DML statement under test is followed by a select of its target
  rows **before any cleanup**, and that block must equal the select after the twin DML; an
  affected-row count alone passes a wrong value with the same count. A DML WHERE that matches 0 rows
  proves only the trace line (a NULL subquery value also matches 0 rows): every DML gets at least one
  statement whose matched rows depend on the exact value.
- cbrd_26711 cases 19/22: an error case still runs the twin so the error comes from the same place
  in both; an error raised in a serial fallback would pass a parallel-merge bug.
- CBRD-26931: **execution counts in sql** — put `(select s.next_value from db_root) * 0` in the
  subquery and read the serial's current value as a result row (rows are not masked): +4 per query
  (one per worker) before the fix, +1 after.
- CBRD-27181 ESCAPE twins: a twin for escape semantics replaces the escape character in both target
  and pattern with a multi-byte character absent from the data (replacing it only in the pattern
  changes `!!`). The old loop decides "last escape" by the next byte, so a multi-byte escape at the
  end is never trailing: trailing-escape shapes get literal values.
- Invalid byte sequences: a varchar column drops a truncated last character on insert; build the
  bytes with `from_base64()` at evaluation time (there is no `unhex()`; `hex()` prints them).
- CBRD-27664 (2026-10-19): a group order the outer query cannot see (thousands of groups summed into
  one row) is made visible by weighing each group by its position: `rownum r` in a middle derived
  table and `sum(r * key)` outside it (`rownum * col` in one expression is rejected); a probe with the
  opposite order must print a different sum.
- CBRD-27668 (2026-10-20, caught by greptile): "a typed NULL keeps its type" was checked with
  `cast(null as int)` next to `2` and `cast(null as varchar(3))` next to `'abcdef'`, values only →
  an untyped NULL also gives an INT column there, and VARCHAR versus CHAR shows only in the type →
  a type claim pairs the typed value with a value of another type (DOUBLE next to `3`) and prints
  `typeof(a)`.
- CBRD-27668 (2026-10-20, caught by greptile): "the NUMERIC(3,2) domain is kept" was checked with
  the literal `3.25` → develop's `typeof` prints a numeric literal as plain `numeric` without
  precision and scale (11.4 printed them) → a domain claim uses an explicit
  `cast(3.25 as numeric(5,2))`, which `typeof` prints as `numeric (5, 2)`.
- CBRD-27802 (2026-10-28, caught by the §4 readers and the full sql gate): a NO_HASH_AGGREGATE twin was
  used for order-dependent aggregates (`JSON_ARRAYAGG`, `JSON_OBJECTAGG`, tie values of `MIN`/`MAX`) on a
  one-page table and matched → "hash equals the sort GROUP BY" was written into the spec, but the sort
  re-orders the rows of a group (`json_host_variables`: input `order by 1 desc, 2 desc` gave another
  value) and shows equal-but-different keys from the group's last sorted row → a sort twin is valid
  for order-dependent aggregates only on the data it was run on; state such a twin's limit in the
  header, and before changing aggregation order grep the suite for these aggregates (5 existing
  answers changed).

- CBRD-28426 (2026-11-27, caught by the pre run): a case meant to show that every worker of a parallel
  scan ran a select list subquery selected 20 rows that all lie in the first fifth of the heap
  (`b = 999 and a <= 20000`) → one worker output them all, the subquery ran once, and pre gave the fix's
  answer → the rows a per-worker effect needs are spread over the whole table (`b = 999`, one row in
  every 1000), and the output is made short another way (`distinct`).

- CBRD-28684 (2026-12-07, caught by the lead's csql smoke on pre and fix): `min (x.nv), max (x.nv)` over a
  derived table whose `nv` called NEXT_VALUE in a correlated subquery → the optimizer merged the derived
  table and each reference ran NEXT_VALUE again (four bumps a case instead of two) → a column with a side
  effect (NEXT_VALUE, a stored function that writes) is referenced once, e.g. in one `sum ()`.

## Rule 3 — Stay far from every threshold, estimate and placement

Rulebook: the rulebook's `sql/rules/test-perspectives.md` "Plans, hints, and data size" (cross a *threshold* with a margin); the margins below are ours.

Under CTP `test_mode=yes` lowers thresholds: `parallel_scan_page_threshold` 32 pages (≈100,000 rows
of `(int, int)`), parallel sort / hash-join thresholds 0 → raised to 2 pages by
`compute_parallel_degree`. Data sized at a threshold flakes, heap placement changes page counts
between builds, and estimates come from samples: every page threshold gets ≥3x margin, every
estimate ≥5x above or ≤1/5 below its threshold, with uniform data so no single page or sample
decides it, `update statistics on <t> with fullscan` where the build allows, and every point run 3
times before it is trusted (user, 2026-10-08, CBRD-27100). The margin is stated in the `Setup:`
comment of the file.

- #3661: 64k vs 32k `max_hash_list_scan_size` flaked; #4312: 500 rows = 1 page fell under the
  2-page floor.
- CBRD-27177: **heap order is not insertion order** — a later INSERT fills free space left in
  earlier pages, and the placement differs between builds (1701 vs 1710 distinct keys among the first
  2000 rows scanned). A property that depends on the first N rows read (hash aggregation giving up,
  LIMIT without ORDER BY) must hold in any order, e.g. by capping how many rows repeat a key.
- Row and key size come from incompressible values: concatenated `sha2(...,512)` hex or `BIT(n)`.
  Never rely on CHAR padding: develop stores CHAR as variable-length and compressed
  (CBRD-26663/26956), and CHAR is capped at 2048 bytes (CBRD-26799).
- CBRD-27100: an `int` sum over 100k rows overflows (-458): sum `cast(k as bigint)`. To get the
  default (non-histogram) selectivity on a build that keeps histograms, end the range at a subquery
  (`k > (select c from t_bound)`); every point then estimates it the same way. IN-list elements use
  values present in the data; an absent value can make a histogram estimate fall back.
- An overflow key is longer than DB_PAGESIZE/8 (2,048 bytes on 16K pages). `repeat(md5(...))`
  compresses to a short key; join distinct md5 values with `group_concat` after raising
  `group_concat_max_len`.
- CBRD-26799: **row placement for branches that need a neighbour on the same page** — size rows so
  exactly two fit a page (two rows + unfill ≤ page < three rows), e.g. a skipped row then the key
  row, and prove the placement with gdb branch counts. csql cannot print OIDs of a REUSE_OID table,
  and develop's heap capacity output counts the header page (3001 vs 3000).
- CBRD-26799: **keys longer than a sort page** (~16 KB) never fit the sort buffer, so every parallel
  worker's first row takes the long-record path: build them from ~136 SHA-512 digests with
  `group_concat` (its ORDER BY takes only the argument or a position) and set them by UPDATE after
  the load so home slots stay put.
- CBRD-27177 **hash GROUP BY internals**: each group's first row (all list columns) goes to the main
  sort input, and partial results (key + accumulators) of groups with 2+ rows go to the partial list;
  both sorts print one shared `parallel workers` line. Hash memory counts the first row and the key,
  so a wide column in the key counts twice; to grow only the main sort input, read the wide column
  with `count(col)`. Prove margins with variants: a 1/3-size table that still prints the parallel
  line proves a 3x page margin, a 6x-wider key that still prints `hash: true` proves the memory
  margin; first check that the detector line has no other source.
- A recursive CTE stops at 2000 rows (`cte_max_recursions`); generate big tables by cross join:
  `insert into t select rownum, mod(rownum, 6) from db_class a, db_class b, db_class c, db_class d limit 100000;`

- CBRD-28684 (2026-12-07, design): two new `_db_serial` rows — which one a scan reads first and whether
  they share a page — follow the free slots other TCs left in the shared catalog → the case prints
  order-independent aggregates (min and max of current_val, a sum of returned values) instead of the rows.

## Rule 4 — The three points give the same answer, or the file says which point cannot

Rulebook: `sql/AGENTS.md` "Before the PR" (run on a build without and with the change, answer from the target branch); the third point and its drift are ours.

**The answer comes from the post point, but CI runs develop.** Before writing traced queries, run
the planned shapes with a placeholder answer on pre, post and dev, and trace only shapes whose post
and dev output match. A shape that a known develop assert kills on optdebug is left out with the
JIRA key as the reason. A shape that only the **post** point cannot run (an assert or defect that
develop fixed later, a syntax that changed after the fix) is not left out: it goes into a
develop-only file `cbrd_<N>_<topic>.sql` whose answer comes from develop (verify.md §5), and the PR
body shows what post did with it. A result the fix itself changed against the issue's promise is
verify.md §6b.

- CBRD-26722 (2026-10-13, caught by reviewer): the overflow OID chain path the engine PR added
  (`px_scan_index_overflow_*`) asserted on the post point (`overflow_chain_pool::try_publish`,
  relaxed on develop by CBRD-26863) → every index was kept at 50 rows a key, so no case reached the
  PR's own new code → `cbrd_26722_index_overflow.sql`, develop-only, answer from develop, post's
  assert recorded in the PR body.
- CBRD-27100 (user, 2026-10-08): `ANALYZE TABLE ... UPDATE HISTOGRAM` became `UPDATE STATISTICS`
  (532ce4b6d) after the fix → develop-only histogram file; pre and post rows read "해당 없음".
- Shapes that moved after mid-2026 (trace only shapes whose post and dev output match): GROUPBY
  lines (readrows, parallel sort lines), hash joins, the parallelism of an outer index scan keyed by a
  subquery, the `IS NOT NULL` CBRD-27058 (e23a9e513) adds to a MIN/MAX subquery with WHERE in
  `rewritten query` (CBRD-26931), the outer `SCAN (temp ...)` parallel line over a large hash-join or
  analytic result list (printed by Sep-2026 points only), `EXISTS` rewritten into a semi join on
  develop (CBRD-27299). Keep traced join and analytic results small, and use scalar correlated
  subqueries instead of `EXISTS`.
- Under a mergeable-list gather, `ORDER BY` over a small result prints the parallel sort line only
  when the merged list spans 2+ pages, which depends on how many workers returned rows and changes
  run to run: check gathered rows through a derived table with aggregates outside, or keep the sorted
  list well above 2 pages.
- CBRD-26722: on May-2026 points a 3-level nested derived query over a parallel heap scan prints
  `fetch: -?` in its top SELECT line where develop prints a count: trace list shapes at 2 levels.
- CBRD-27572: GROUP BY subqueries assert on develop optdebug → kept out of cbrd_27567 with the key
  as the reason.
- CBRD-27181: a binary-collation pattern whose escaped byte is followed by a trailing escape makes
  `lang_strmatch_binary` assert (`size1 == 0 || size2 == 0`) on optdebug, and develop still reaches
  it with ESCAPE '_' or '%' → never in the same literal run.
- A pre-build abort whose position varies between runs (cross-thread free: Case 3 in one run, Case
  11 in the next, CBRD-27299) is described in the header by its shape and every case number that has
  the shape, never by one case number.
- CBRD-27548 (2026-10-19, caught by the lead's smoke): a left outer hash join and a merge join over
  3-row tables printed `(parallel workers: ...)` on their two input subqueries (`SUBQUERY` /
  `MERGELIST`), a line worker reservation can drop under load → their traces were left out, the
  results stay compared, and the plan shape (`HASH JOIN (left outer join)`) is a probe in the PR body.
- CBRD-28126 (2026-11-18, caught by the fix x3 run): an error case over parallel subquery arms
  (`col / 0` in one arm) was traced → whether the other arm scanned before the error stopped the
  statement depends on timing: its `SCAN` printed `heap` in two runs and `noscan` in one → an error case
  under parallel jobs is judged by its error code and the next statement, with no `show trace`.
- CBRD-28345 (2026-12-01, caught by the third CTP run of the same answer): a hash join whose rows
  reach workers through the exchange queue (serial index scan; `test_mode` sets the page threshold to
  0) was traced with a GROUP BY → the `GROUPBY` line had its `(parallel workers: ...)` sort line in one
  run and not in two: the sort goes parallel by the pages of the partial lists, one per worker that
  received rows → a traced statement over exchange workers aggregates without GROUP BY or ORDER BY,
  and the GROUP BY form is compared with its twin with trace off.

- CBRD-28141 (2026-11-19, caught by running the case on 11.3.6 release as an oracle): an R5 case has
  no twin, and pre, fix and dev printed the same wrong rows in a key-filter case (a GE_LE upper key
  equal to a key the key filter drops returns the next key; 11.4 regression) → an R5 answer is also
  checked against a release older than the code area it covers (SA result rows only, plans differ),
  and a shape that hits an unrelated develop defect is changed to avoid it and named in the PR.
- CBRD-27041 (2026-12-05, caught by the dev run): Case 3 traced parallel scans over a table with three
  20480-character values → on develop those values are OOS, the record can no longer be an overflow record
  ("A record must fit in one page"), and the SCAN line gains `(oos time: ?, fetch: ?, ioread: ?)`
  (CBRD-28011), so dev was NOK on 4 trace lines → the traced queries and their twins skip those rows and an
  untraced case still reads them in parallel; a traced scan never reads a value large enough to go OOS.
- CBRD-27596 (2026-12-21, caught by reviewer on cubrid-testcases#5258): Case 15 put an undeclared function in
  the WHERE of a covering-index subquery as the fix's key filter check, answered on develop → post printed
  `key filter: [dba.f_pn](k.b)>?`, dev `key filter: k.b is not null`: CBRD-28426 sends a stored-function term
  of a covering scan to the block's `if_pred`, which the checker read before the fix (pre b394c89: the same
  subquery with an outer-only `f_pn` term serial, `abs` parallel), and the `f_pp` twin staying parallel showed
  only that the declaration decides, not which list → a case that claims a checker list compares its plan line
  on post and dev and names the list dev reaches; no SQL puts a stored function in a key filter since CBRD-28426.

## Rule 5 — Coverage comes from the code, and new code always has a case

Rulebook: the rulebook's `sql/rules/test-perspectives.md` "Scenarios to cover" (every scenario of the issue, boundaries, siblings); reading the coverage from the diff is ours.

The coverage list (judge.md §3–§4) is read from the diff: every branch, every boundary, both sides
of every guard. A file or function the PR **adds** must have a case or a develop-only file; the
reviewer opens the new file first. The only exclusion reasons a row may carry: unobservable from
SQL (with why), nondeterministic (R6), timing-only, a develop assert that kills CI (JIRA key). "The
post point asserts" is not one — that is Rule 4's develop-only file.

- CBRD-26722 (2026-10-13, caught by reviewer): row R108 "overflow OID chains" excluded as "post
  asserts by a race" → the PR's own new files went untested → develop-only file (Rule 4).
- CBRD-27181 (user, 2026-10-08): the TC followed the attached test plan, depth tested at 150/300
  but not at the code's own 256/257, memchr candidate retry and escape forms untested → boundaries
  are read from the code, the issue's scenarios are an input, never the list.
- Partition, NULL key, empty input, and the parameter-off fallback are separate cases when the diff
  has a branch for them.
- Many paths and a header capped at 30 lines: group close shapes as several test/twin pairs inside
  one case (CBRD-27041: 18 cases → 15).
- CBRD-27664 (2026-10-19, caught by the A/B bench, scenarios 6 and 25): the TC had GROUP_CONCAT only
  without SEPARATOR → a SEPARATOR left a regu in the scan regu list that the new path reads (develop
  reads it only for hash aggregation), so the operand landed in the group key slot → when the diff
  starts reading an existing XASL list on a new path, each aggregate takes every argument form
  (SEPARATOR, ORDER BY, DISTINCT, two arguments), with an int and a string operand.
- CBRD-27548 (2026-10-19, caught by the lead's smoke): the TC PR excluded SELECT ... FOR UPDATE as
  "a locking scan is not a select scan, the fix does not reach it" → FOR UPDATE opens with
  scan_op_type S_SELECT (only mvcc_select_lock_needed differs), and a zero-partition FOR UPDATE failed
  on pre like a plain select; INSERT ... SELECT failed there too → an exclusion that names an engine
  path is checked by running the shape on pre, never by the statement's SQL kind.
- CBRD-27668 (2026-10-20, caught by the engine PR reviewer): the fix changed an existing answer's
  column header only (cbrd_22979: `null` → `cast( to_number(null) as integer)`) and the TC took it as
  cosmetic → the same change renamed `t_1` of `(values (null),(1)) t`, so `t.t_1`, `"null"`, CTAS and
  view columns broke → an answer whose header changes is a behavior change: run references to the
  old name (derived table, CTE, CTAS, view) on pre and post, and pin them in a case.

## Rule 6 — The session leaves as it came

Rulebook: `sql/rules/writing-rules.md` "Cleanup" (drop every object, `=default` every parameter,
`set trace off`, isolation level, `set names`, optimization level, `deallocate prepare`). What it lacks:

- **`set trace off` right after the last `show trace`**, before any later query, or the last plan stays
  in the session and the next case's first `show trace` over a cached plan prints it.
- **`deallocate variable` every `@name`**: the session holds at most 20; leaked ones push a later case
  over the limit (-1071).

Cases:
- 2026-10-06: trace left on in `cbrd_24876` made `cbrd_27485` print a foreign plan.
- 2026-09-26: 7 leaked session variables pushed a later case over the 20-variable limit (-1071).
- cbrd_27509 (2026-09-30): a traced query without `recompile` printed a plan left by an earlier case.

## Rule 7 — CTP reads the file its own way

Rulebook: `sql/rules/writing-rules.md` "Statements and comments" (a statement ends only at a line ending
in `;`; no `;`, `'` or `?` in a block comment; no `--` in the header; the control words `autocommit`,
`holdcas`, `server-message` with `on`/`off` anywhere in a statement; `$` bind lines) and "Plans and
traces" plus `test-perspectives.md` "What sql TCs cannot check" (every digit of a plan or trace masked
to `?`, so names differ in letters). What it lacks:

- **No `.answer` → the case is skipped and the run still says PASSED.** Seed a wrong placeholder
  answer so the case runs NOK and writes its `.result` (verify.md §2).
- A table alias equal to a column name fails with -494.
- An engine function named in a comment must exist
  (`tools/code-index/code-index ~/dev/cubrid-worktree/develop definition <name>`).
- The digit masking covers the first `rewritten query` line and error messages too; result rows are
  not masked, so a count of workers, pages or readkeys needs a shell TC.

- `--@queryplan` prints the main plan of a hierarchical query only: the "Plan for single table
  hierarchical iterations" that `csql` `;plan detail` shows is not in the CTP output (CBRD-28032,
  2026-11-25: a CONNECT BY case added to pin the iteration plan printed the START WITH scan alone and
  was dropped; such a plan is a probe in the PR body).

Cases:
- cbrd_27465 (2026-09-22): a `/** */` header line ending in `;` became a statement and printed `Error:-493`.
- CBRD-27299: a header saying "server-message on" silently skipped the first `drop table`; the result
  had one block fewer than the statements (`ConsoleBO.isPropOn/isPropOff`).
- #3642: a comment named an engine function that does not exist.
- CBRD-28032 #8808 (2026-11-28): a header line ending in `;` printed two `Error:-493` and swallowed the
  first `drop table`; the same case, committed without an `.answer`, was listed as (2/5) and skipped while
  the run reported 4 of 5 passed.
- CBRD-27041 (2026-12-05, caught by the first dev run): `drop function if exists f_del;` printed `Error:-493`
  (CUBRID has no IF EXISTS for functions) → the file creates its functions with `create or replace function`
  and drops them by name at the end, as the other TCs do.
- CBRD-28345 (2026-12-07, caught by reviewer on cubrid-testcases#4780): Case 9 named its join keys `k1` and
  `k2` (against sql-rules rule 8) → the traced `rewritten query` printed `p.k?=bone.k? and p.k?=btwo.k?`, so
  the answer could not say which key met which build → `ka` and `kb`.
- CBRD-28684 (2026-12-07, caught by the lead's csql smoke): `na` as a column alias is reserved → `Syntax
  error: unexpected 'na'` in five cases → aliases spelled out (`alpha_v`, `beta_v`); run the file once in
  csql before the first CTP run.
