# SQL pitfalls: seven rules about what a case proves

Read all of it before you write a case, and walk it again before you save. The cases behind each rule are in `../PITFALLS.md` under "sql Rule <n>", by CBRD key. The rulebook of QA has the general form; these are our CUBRID-internal rules.

**The record** `<rundir>/pitfalls.md` has one line for each rule and file. `clear` needs evidence (an answer token, a probe log). Correct a `hit` before you save.

```
| rule | file | verdict | evidence |
| 1 | cbrd_<N>_index.sql | clear | Case 5 answer: key range (a>= ? and a<= ?) or (a>= ? and a<= ?), two ranges |
| 2 | cbrd_<N>_index.sql | hit → Case 15 reworked | rank() read one key, all ranks 1 |
| 6 | cbrd_<N>_index.sql | n/a | no parameter set |
```

**A new miss**: write the case line into `../PITFALLS.md` under its rule. Keep the "caught by" part. Add a rule here only when no rule fits.

## Rule 1: the server runs the shape that the case claims

Name the answer line that proves the shape: the number of ranges in `key range:`, `rewritten query`, `INDEX SCAN` against `agl:`/`noscan`, `min_max_only: true`, `skip order by: true`, `ANALYTIC (sort: false)`, `parallel workers`, `PARTITION`. When no line shows it, run a control probe: the same data under the opposite setting must change the result. Record the probe in the PR body.

**Constants.** The client rewrites constants before the server sees them. It merges overlapping ranges, changes a constant LIKE, and makes MIN/MAX over an indexed column an aggregate lookup.

- Bind a shape that must arrive as written: `prepare st from '... where (a between ? and ? or a between ? and ?) ...'; execute st using 10, 100, 50, 200;` (CBRD-26722).
- For MIN/MAX as an index scan, give a range on the indexed column (`min_max_only: true`). For MIN/MAX as a heap scan, leave the column without an index (CBRD-26931).
- For LIKE evaluation, keep the patterns in a table column or in the select list (CBRD-27181).

**Index scans**

- `USING INDEX` is the last clause, after WHERE; it does not go with GROUP BY or ORDER BY (-493). An index scan without a key range cannot be forced. Points from May 2026 ignore it on a narrow table: use `FROM t FORCE INDEX (idx)`, and `IGNORE INDEX (idx)` for the heap twin.
- `FORCE INDEX` with a predicate only on a non-leading column gives a heap scan. `INDEX_SS` reads every key.
- `ORDER BY` on the primary key can make the optimizer read the index. For a heap path, use a table without an index, or order by another column (CBRD-27041).
- `USE_DESC_IDX` is dropped on a join with GROUP BY. Put the descending scan into a correlated scalar subquery (`desc_index forced`). Take both limits of a range from columns of one outer table, so that the plan has them in one key range (CBRD-28141).
- In a correlated subquery, a key bound by equality leaves no GROUP BY to skip. Use a range, and check `group by nosort: true` (CBRD-27664).

**Parallel scans and joins**

- A parallel index scan opens only under a buildvalue or mergeable-list gather: an aggregate without GROUP BY (CBRD-27100).
- A hint applies to one query block. The twin has `no_parallel_scan` on every block. Read each hint in the `rewritten query` line (CBRD-28345).
- A parallel hash join shows in sql: under `test_mode` its floor is 2 pages, and `PROBE` has a `parallel workers` line (CBRD-27299).
- Put a tainted sibling block into a **later** derived table: the main thread runs the first one itself. The parallel subquery executor needs 2 or more clean blocks (CBRD-27299).
- For parallel subquery jobs, do not run `update statistics` on the small tables, and say why in the file. The control is `(parallel workers: 2, ...)` under `SUBQUERY (uncorrelated)` (CBRD-29198).
- For a claim "stays serial", the twin is the nearest shape that the fix keeps parallel. Read both `parallel workers` lines before you write the label (CBRD-28426).
- To keep the heap lookup of a parallel index scan in key order, set `cost_heap_fetch_per_oid=1`. A stored function in the select list removes the workers (CBRD-28430).
- Give each parallel query that a case claims `recompile`, `show trace` and a `no_parallel_scan` twin with the same select list. Name the cases without a twin in the header (CBRD-27041).

**Other shapes**

- Do not null-reject the inner side of an outer join (`y.a is not null` makes an inner join) (CBRD-27299).
- An NL inner is memoized unless the planner drops it. For the plain inner path, use a unique outer key. For the memoized side, use keys that repeat and small results, so that the trace prints `MEMOIZE` (CBRD-28031).
- A plan drafted in SA can differ under CTP. Read the first CTP result before you trust the label. Use `parallel(0)` with a comment when the case is about the serial plan (CBRD-28032).
- Prove a path without a trace token by verify.md §6a.

## Rule 2: the data changes the output when the path is wrong

- Give each group a **different row count**, and no group the average count (#3655).
- Use distinct keys over the full index, with different row counts for each key. A case "stays serial because of the order" needs a control probe under `PARALLEL(4)` that returns keys out of order (CBRD-26722).
- Spread the rows of an effect for each worker over the full table, and shorten the output with `distinct` (CBRD-28426).
- Round floats (`round(avg(v), 2)`), or compare integers: the CCI driver prints another precision (cbrd_26711).
- **DML**: select the target rows after the statement and before the cleanup. At least one statement matches rows by the exact value. A DML with 0 rows proves only the trace line (CBRD-26931).
- **Error case**: run the twin, so that the error comes from the same place (cbrd_26711).
- **Execution counts**: put `(select s.next_value from db_root) * 0` into the subquery, and read the serial as a result row (CBRD-26931).
- Reference a column with a side effect (NEXT_VALUE, a function that writes) one time only: the optimizer merges the derived table (CBRD-28684).
- **ESCAPE twins**: replace the escape character in target and pattern with a multi-byte character that is not in the data. Give a trailing escape literal values (CBRD-27181).
- **Invalid bytes**: build them with `from_base64()` at evaluation time. A varchar column drops a cut last character.
- **A hidden group order**: weigh each group by its position: `rownum r` in a middle derived table, `sum(r * key)` outside. A probe with the opposite order prints another sum (CBRD-27664).
- **A type claim**: pair the typed value with a value of another type and print `typeof(a)`. For a domain, use an explicit `cast(3.25 as numeric(5,2))` (CBRD-27668).
- **Order-dependent aggregates** (`JSON_ARRAYAGG`, `JSON_OBJECTAGG`, ties of `MIN`/`MAX`): a sort twin is valid only on the data that it ran on. State that in the header. Before a change of the aggregation order, search the suite for these aggregates (CBRD-27802).

## Rule 3: stay far from each threshold, estimate and placement

A page count has ≥3x margin. An estimate is ≥5x above or ≤1/5 below its threshold. Use uniform data and `update statistics on <t> with fullscan`. Run each point 3 times. State the margin in the setup comment (user, 2026-10-08).

- Under CTP, `test_mode=yes` sets `parallel_scan_page_threshold` to 32 pages (about 100,000 rows of `(int, int)`), and the floor of parallel sort and hash join to 2 pages.
- **Heap order is not insertion order.** A property of the first N rows must hold in any order (CBRD-27177). Rows of a shared catalog (`_db_serial`) follow free slots: print aggregates that do not depend on order (CBRD-28684).
- Get row and key size from incompressible values: joined `sha2(...,512)` hex or `BIT(n)`. CHAR is stored compressed and has 2048 bytes at most (CBRD-26663, CBRD-26799).
- Sum `cast(k as bigint)`: an `int` sum over 100k rows overflows (-458).
- For the default selectivity on each build, end the range at a subquery (`k > (select c from t_bound)`). Use IN-list values that are in the data (CBRD-27100).
- An overflow key is longer than DB_PAGESIZE/8 (2,048 bytes). Join distinct md5 values with `group_concat` after you raise `group_concat_max_len`.
- For a neighbour on the same page, size rows so that exactly two fit, and prove the placement with gdb branch counts (CBRD-26799).
- For the long-record path of a parallel sort, use keys over ~16 KB: ~136 SHA-512 digests with `group_concat`, set by UPDATE after the load (CBRD-26799).
- **Hash GROUP BY**: the first row of each group goes to the main sort, partial results of groups with 2 or more rows to the partial list. Both print one `parallel workers` line. A wide column in the key counts two times; to grow only the main sort, read it with `count(col)`. Prove a margin with variants: a table of 1/3 size, a key 6x wider (CBRD-27177).
- Generate large tables with a cross join: `insert into t select rownum, mod(rownum, 6) from db_class a, db_class b, db_class c, db_class d limit 100000;`

## Rule 4: the three points give the same answer, or the file says which cannot

The answer comes from fix, but CI runs develop. First run the planned shapes with a placeholder answer on pre, fix and dev. Trace only shapes whose fix and dev output match.

- A shape that a known develop assert kills: leave it out, with the key as the reason (CBRD-27572, CBRD-27181).
- A shape that only **fix** cannot run: put it into a develop-only file (verify.md §5) (CBRD-26722, CBRD-27100).
- **Traces that moved after mid-2026**: GROUPBY lines, hash joins, an outer index scan keyed by a subquery, `IS NOT NULL` in a MIN/MAX subquery, `SCAN (temp ...)` over a large list, `EXISTS` as a semi join. Keep traced join and analytic results small. Use scalar correlated subqueries instead of `EXISTS`.
- **Lines that depend on load or on worker counts**: leave the trace off and compare the results.
  - the sort line over a gathered list below 2 pages, a `GROUPBY` over exchange workers (CBRD-28345), `(parallel workers: ...)` on the inputs of a join over tiny tables (CBRD-27548),
  - an error case under parallel jobs: judge the error code and the next statement (CBRD-28126).
- Trace a list shape at 2 levels, not 3 (CBRD-26722). A traced scan never reads a value that is large enough to go OOS (CBRD-27041).
- An abort whose position changes between runs: describe it in the header by its shape and by every case number that has it (CBRD-27299).
- **An R5 answer** is also compared with a release older than the code area (SA result rows). When a shape hits another develop defect, change the shape and name the defect in the PR (CBRD-28141).
- A case that claims a checker list compares its plan line on fix and dev. Since CBRD-28426, no SQL puts a stored function into a key filter (CBRD-27596).

## Rule 5: coverage comes from the code

Read each branch, each limit and both sides of each guard from the diff (judge.md §3, §4). A file or function that the PR **adds** always has a case or a develop-only file.

- Partition, NULL key, empty input and the fallback with the parameter off are separate cases when the diff has a branch for them.
- With many paths, put close shapes as several test/twin pairs into one case (CBRD-27041).
- When the diff starts to read an existing XASL list on a new path, give each aggregate every argument form: SEPARATOR, ORDER BY, DISTINCT, two arguments, with an int and a string operand (CBRD-27664).
- Before you exclude an engine path, run the shape on pre. Do not judge by the SQL kind of the statement (CBRD-27548).
- **A changed column header in an answer is a behavior change.** Run references to the old name (derived table, CTE, CTAS, view) on pre and fix, and pin them (CBRD-27668).

## Rule 6: the session leaves as it came

- `set trace off` directly after the last `show trace`. Else the next case prints this plan.
- `deallocate variable` for every `@name`: a session holds 20 at most (-1071).
- Every query that a `show trace` reads has `recompile` (cbrd_27509).

## Rule 7: CTP reads the file in its own way

- **Without an `.answer`, the case is skipped and the run still says PASSED.** Write a wrong placeholder answer first (verify.md §2).
- A line that ends in `;` ends a statement, also in a header: `Error:-493`, and the next statement disappears. "server-message on" in a header skips a statement.
- An alias equal to a column name fails with -494. `na` is a reserved word. `drop function if exists` does not exist: use `create or replace function`, then drop by name. Run the file one time in csql before the first CTP run (CBRD-28684, CBRD-27041).
- An engine function in a comment must exist: `tools/code-index/code-index ~/dev/cubrid-worktree/develop definition <name>`.
- CTP masks digits in plans, traces, the first `rewritten query` line and error messages, not in result rows. Names differ in letters (`ka`, `kb`). A count of workers, pages or readkeys needs a shell TC (CBRD-28345).
- `--@queryplan` prints only the main plan of a hierarchical query. The plan of the iterations is a probe in the PR body (CBRD-28032).
