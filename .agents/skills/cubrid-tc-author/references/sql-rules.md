# SQL testcase: the form of a case file

Work in the TC worktree of [pr-and-jira.md](pr-and-jira.md) §1. The sql rulebook is the source (SKILL.md step 1). This file has only our form on top of it. [sql-pitfalls.md](sql-pitfalls.md) has the seven rules about what a case proves. Model files: the three "Model TCs" of `sql/rules/test-perspectives.md`, with their "Differs" lines.

## Where we differ from the rulebook (user, 2026-11-03)

- **Builds**: pre, fix and dev on optdebug only.
- **`recompile`**: on every query that a `show trace` reads, and on no other. One line in the 설계 section of the PR says so.
- **Empty TC PR**: the bot closes it.
- **Identifiers**: no digits at all.

## Skeleton (copy, then fill)

```sql
/**
 *  This test case verifies CBRD-<N>: <what must hold, one sentence>.
 *
 *  <2-4 lines: what the engine did before, what the fix decides.>
 *
 *  <2-4 lines: how it is judged — the reference twin (NO_UNNEST / parallel(0) / no_parallel_scan /
 *  parameter off) whose result block must equal the tested block, and the trace token that proves
 *  the new path. Note that CTP masks digits so only tokens are asserted.>
 *
 *  Coverage:
 *    Case 1:  <repro>; result = <twin>
 *    Case 2:  ...
 */

drop table if exists t_outer, t_inner;

-- <one line per table: why this shape and size, and the margin over every threshold it must clear>
create table t_outer (a int primary key, k int);
insert into t_outer select rownum, mod(rownum, 6) from db_class a, db_class b, db_class c, db_class d limit 100000;
create table t_inner (k int primary key, v int);
insert into t_inner values (0, 10), (1, 20), (2, 30);
update statistics on t_outer, t_inner with fullscan;

set trace on;


evaluate 'Case 1: <what>; result = parallel(0)';
select /*+ recompile */ k, count(*) from t_outer o, t_inner i where i.k = o.k group by k order by k;
show trace;
select /*+ parallel(0) */ k, count(*) from t_outer o, t_inner i where i.k = o.k group by k order by k;


evaluate 'Case 2: ...';
...
show trace;
-- trace goes off before the last query that no show trace reads: its plan would stay in the
-- session and the next case's first show trace over a cached plan would print it
set trace off;
<last twin query>;

set system parameters '<param>=default';
drop table t_outer, t_inner;
```

## Header (the `/** */` block)

1. At most 30 lines: one sentence about what is verified, 2-4 lines before/after, 2-4 lines about how it is judged, then `Coverage:` with one `Case N:` line for each case. The engine narrative and the numbers of develop go into the PR body (user, 2026-09-30).
2. No line in the header or a comment ends with `;`. No `--` inside `/** */`. No `server-message`, `autocommit` or `holdcas` before `on`/`off` (Rule 7).
3. No workspace issue number, decision id, map name or developer name. Issue keys and engine PR numbers are permitted.
4. An engine function that a comment names must exist (Rule 7).
5. Write English, with two spaces after the star.

## Setup

6. One `drop table if exists a, b, c;` first. Then `create` and `insert` for each table, with a one-line `--` comment: why this shape, and the margin over each threshold (Rule 3). Then one `update statistics on <tables> with fullscan;` and one `set trace on;`.
7. Table and column names have **no digits** (`t_outer`, `col_a`). No alias equals a column name (Rule 7).

## Cases

8. Two blank lines, then `evaluate 'Case N: <what>; result = <twin>';` in ASCII, with single quotes and no quote inside, numbered from 1 without a gap.
9. A query that a `show trace` reads is one line with `/*+ recompile <hints> */`. No other query has `recompile`.
   - Exception: a case about plan invalidation or clone reuse runs the same text without `recompile`. The text exists only in this file, and its first run compiles over the tables of this file. Judge by the Trace Statistics tokens and say why in a `--` comment (CBRD-27299).
10. Each case is: tested query, `show trace;`, **twin**. The twin forces the old path: `NO_UNNEST` in the subquery, `parallel(0)`, `no_parallel_scan` on every query block, or the parameter off and back. Both result blocks are identical. A trace token alone passes a wrong value.
    - R5 has no twin: write the literal result, and say in the header that pre also passes.
11. Output **groups or rows with `order by`**, not one total. `count(*)` alone is permitted only for an all-or-nothing check.
12. Assert the new path by a **token** in the trace. When a token appears only if something happened at run time (`MEMOIZE` needs hits), make data that causes it.
13. **Every claim names its proof** (Rule 1): the answer line that shows that shape, or a probe that the PR body records.
14. An error case has the block `Error:-NNN` as its result. Run the twin too (Rule 2).
15. After a DML under test, select its target rows before any cleanup. The block equals the one after the twin DML (Rule 2).

## Cleanup (Rule 6)

16. `set trace off;` directly after the last `show trace`, with the leak comment.
17. `deallocate variable @a, @b;` for every `@name`. `set system parameters '<name>=default';` for every parameter. `deallocate prepare <name>;` for every `prepare`.
18. Drop each serial, view, procedure and trigger. End with one `drop table ...;` for every table.

## Checklist before you save

- `sed -n '1,/\*\//p' <file> | /usr/bin/grep -c ';[[:space:]]*$'` → `0`
- `/usr/bin/grep -c '^ \*.*--' <file>` → `0`
- `sed -n '1,/\*\//p' <file> | /usr/bin/grep -ciE '(server-message|autocommit|holdcas)[[:space:]]+(on|off)'` → `0`
- `/usr/bin/grep -o "evaluate 'Case [0-9]*" <file>` → consecutive numbers from 1
- `/usr/bin/grep -c 'set trace on' <file>` = `/usr/bin/grep -c 'set trace off' <file>`, and the last `set trace` is `off`
- `sed -n '/\/\*/,/\*\//p' <file> | /usr/bin/grep -c "['?]"` → `0`
- `/usr/bin/grep -n '^--[[:space:]]*@' <file> | /usr/bin/grep -vxE '[0-9]+:--@(queryplan|fullplan|joingraph)'` → nothing
- `/usr/bin/grep -n '^\$' <file> | /usr/bin/grep -vE '^[0-9]+:\$[A-Za-z_:]+, ?[^,]*(, ?\$[A-Za-z_:]+, ?[^,]*)*$'` → nothing (bind lines are `$<type>, $<value>` pairs)
- `/usr/bin/grep -nP "^evaluate '.*[^\x00-\x7F]" <file>` → nothing
- `file <file> <answer>` says neither `CRLF` nor `BOM`
- `grep -o '@[a-z_]*' <file> | sort -u`: every name is deallocated
- the last statement ends with `;` (`tail -c 200 <file>`)
- the header has at most 30 lines, and its `Coverage:` rows equal the `evaluate` count
- rules 7 to 18 hold for each query, and each `create table|view|serial` has a `drop … if exists` of that name before it
- no float is printed without rounding
- each decision on an estimate or a page count has its margin in the setup comment: an estimate ≥5x above or ≤1/5 of the threshold, a page count ≥3x
- `<rundir>/pitfalls.md` has a row for each of the seven rules for each file, every `clear` with evidence
