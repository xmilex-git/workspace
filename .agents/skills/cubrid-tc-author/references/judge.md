# Ground and judge

Read this file before step 1. `<rundir>` = `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tc-author/CBRD-<N>/`. CBRD keys in parentheses name the case in `PITFALLS.md`.

## §1 Ground: the facts in `<rundir>/ground.md`

Run every command and fill the template. Write `none` into an empty section.

```bash
R=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tc-author/CBRD-<N>; mkdir -p "$R"
# 1. issue (json — the markdown form of `search` goes through an old pandoc on this host and can print a blank body)
cubrid-jira jql 'key = CBRD-<N>' --fields summary,description,comment,attachment,issuetype,status,customfield_210565,fixVersions --output json > "$R/issue.json"
jq -r '.issues[0].fields | .issuetype.name, .status.name, (.customfield_210565.value // "no QA Scenario field")' "$R/issue.json"
jq -r '.issues[0].fields.description' "$R/issue.json" > "$R/issue-description.txt"
jq -r '.issues[0].fields.comment.comments[] | "## \(.author.displayName) \(.created)\n\(.body)\n"' "$R/issue.json" > "$R/issue-comments.txt"
# 2. attachments (5 MiB gate is built in; oversize ones come back "skipped" — record them as unread)
cubrid-jira attachment CBRD-<N> --out "$R/attachments" --output json > "$R/attachments.json"
# 3. engine PR
gh pr view <PR> -R CUBRID/cubrid --json title,body,state,mergedAt,mergeCommit,headRefOid,baseRefName,files > "$R/pr.json"
jq -r .body "$R/pr.json" > "$R/pr-body.md"
gh pr diff <PR> -R CUBRID/cubrid > "$R/pr.diff"
gh api repos/CUBRID/cubrid/pulls/<PR>/comments --paginate > "$R/pr-review-comments.json"
# 4. the fix on develop (merged mode) — `merge_commit` from facts.md
git -C ~/dev/cubrid-worktree/develop fetch -q origin develop
git -C ~/dev/cubrid-worktree/develop show --stat <merge_commit> > "$R/fix-stat.txt"
```

Read in this order: `issue-description.txt`, `issue-comments.txt`, each text file under `$R/attachments/` (also html), images with the Read tool, `pr-body.md`, `pr.diff`. List an attachment that you did not read with the reason (`skipped: 5 MiB gate`, `binary`). **Never guess the content of an attachment from its name.**

```markdown
# CBRD-<N> ground
- issue type: <Correct Error | Improve Function/Performance | Development Subject | Sub-task | ...>
- parent (Sub-task only): <key, type>
- QA Scenario: <value>   status: <value>
- engine PR: #<PR>, mode <merged|open>, fix sha <sha>, base <sha>
## Repro (verbatim SQL / steps from the issue; `none` if the issue has no repro)
## Expected after the fix (what the issue says must hold)
## Acceptance criteria / DoD (numbered, verbatim)
## Attachments
| file | read? | what it contains |
## Fix diff
| file | functions touched | what changed (one line each) |
## Spec changes stated by the PR (error codes, trace lines, parameters, hints, manual)
## Existing TCs for this area (grep below) — path and what they already pin
```

Search for existing coverage; the same repro can exist under another name:

```bash
git -C ~/dev/cubrid-tc-worktree/develop fetch -q origin develop
git -C ~/dev/cubrid-tc-worktree/develop grep -l -i -E '<table name|hint|function from the repro>' origin/develop -- sql medium | head
git -C ~/dev/cubrid-tc-ex-worktree/develop fetch -q origin develop
git -C ~/dev/cubrid-tc-ex-worktree/develop grep -l -i -E '<same>' origin/develop -- shell shell_heavy shell_perf | head
```

## §2 Verdict: one, by rule number

Read `pr.diff` function by function. For each changed function, answer: does it **produce, filter, compare or merge values that the user sees** (rows, aggregates, predicate results, index entries, error codes)? Or does it change only **time, I/O, memory, logging, scheduling**? Decide by the code, never by the issue type alone (CBRD-27181).

Apply the rules in the order R6, R4, R3, R2, R1/R5:

| # | Observation | Verdict |
|---|---|---|
| R1 | A visible value or error changes, or a non-numeric trace line appears or disappears. The new path shows a non-numeric token (`gather: buildvalue`, `MEMOIZE`, `semi join`, `method: hybrid`, `PARTITION`) or a plan shape. No restart, second session or server-side observation is necessary | **sql** |
| R2 | The check needs a conf parameter that `SET SYSTEM PARAMETERS` cannot change, a restart, two sessions, a utility, a count (CTP masks digits), or the pid, cores or error log of the server | **shell** |
| R3 | R1 holds for the result and R2 for a separate observation | **both** |
| R4 | Only time, I/O, memory or logging changes. No row, error or trace token differs | **shell_perf** when a hint or parameter runs the old path in the same run (shell-rules 25). Else **out of scope (performance only)** → comment "성능 TC 필요" |
| R5 | A value-producing function changed, but no hint or parameter runs the old path. First look for a dispatch guard: an input that sends the same query to the old path is a twin | **sql, correctness TC**: literal expected values. pre also passes, and the results table says so |
| R6 | No case fails on pre optdebug in 3 of 3 CTP runs with the mechanisms below | **no TC possible** → comment "TC 불가 사유" with the triggers that you tried |

- **R6 is about determinism** (user, 2026-10-08). A race that fires only sometimes gets no case (CBRD-27293). A debug assert that fires on each run is observable, because CI runs optdebug. A run is NOK when the runner fails it: a NOK line or a core.
- Before you select R6 for a race, look how existing shell TCs force similar timing, and try it:
  - parameters, restarts, concurrent sessions, bounded loops, `checkpoint_sleep_msecs`,
  - `fault_injection_test` (random aborts on btree and log paths), `fault_injection_ids` with a code (an error at a fixed point),
  - `kill -STOP` of a client such as cub_cas, never of a server thread,
  - gdb breakpoints, under the limits of P20 (`cbrd_28303`), when they hold the order on every run.
  - A thread order that none of these gives waits for the sync points of CBRD-28909, as R6 (user, 2026-12-21).
- A leak at a fixed allocation site is R2: use `enable_memory_monitoring=yes` and `cubrid memmon`. Add the `<file>.c:` lines of two idle snapshots after a warm-up (cbrd_25717_sector_memleak, cbrd_25854, cbrd_27217).

**Placement by issue type** (QA, CUBRIDQA-1486). A Sub-task takes the type of its parent.

| issue type | sql | shell (cubrid-testcases-private-ex) |
|---|---|---|
| Correct Error | `sql/_13_issues/_26_2h/cases/cbrd_<N>.sql` + `answers/cbrd_<N>.answer` (flat `cases/`, half-year in which the TC is written) | `shell/_06_issues/_26_2h/cbrd_<N>/cases/cbrd_<N>.sh` (same half-year rule) |
| every other type (Improve, Development Subject, Task, Sub-task of those) | `sql/_36_guava/cbrd_<N>/cases/cbrd_<N>.sql` + `answers/` | `shell/_40_guava/cbrd_<N>/cases/cbrd_<N>.sh`; several cases: `shell/_40_guava/cbrd_<N>/cbrd_<N>_<keyword>/cases/cbrd_<N>_<keyword>.sh` (the shapes private-ex develop uses) |

- Several files for one issue: `cbrd_<N>_<keyword>.sql` in the same `cases/`. For shell, one directory for each script, with the name of the script.
- medium: use `medium/` only when the scenario needs the inheritance, collection or vclass data of `mdb`. Then follow `medium/AGENTS.md` and its two rule files.

```markdown
# CBRD-<N> judge
- verdict: <sql|shell|both|out of scope|no TC possible>  rule: R<k>
- why (2-4 lines citing the function(s) in the diff)
- reference twin: <hint/parameter that runs the old path, or "none → literal expected values (R5)">
- trace token(s) that prove the new path: <token> / shell observation: <what is measured>
- placement: <path(s)>
## Coverage list (§3)
| # | item (from AC / PR / diff branch) | case | or exclusion reason |
```

## §3 Coverage list: each row has a case number or a reason

One row for each item, in this order:

1. the acceptance criteria and attached scenarios of the issue (`*_testcases.sql`, `test_*.sql`),
2. the behaviors in the body of the engine PR,
3. **each branch of the diff**: hint, parameter, type family (int, numeric, string, date), partitioned or not, parallel on or off, empty input, NULL, error path,
4. **the limits of each changed condition**, read from the code, with the line that it tests:
   - the input just below, at and just above it: a limit N gives N and N+1; a length check gives shorter, equal, longer,
   - a loop that can stop early: stop at the first, a middle and the last position,
   - a fallback or dispatch guard: both sides,
5. the repro itself, as the first case.

- **Accepted reasons**: "timing only (R4)", "needs debug assert", "covered by case 3", "unobservable from SQL: <why>", an assert of develop that kills CI, with its key.
- A row that shows only a duration never becomes a case, except in a shell_perf TC. Reason: "timing — flaky under CI load (shell-rules 23)".
- "The fix build asserts here" is **not** a reason: the row gets a develop-only file (verify.md §5).
- A file or function that the diff **adds** always has a case or a develop-only file (CBRD-26722).
- A model of the table: "첨부 21개 시나리오 → 케이스 매핑표" of cubrid-testcases#3527.

## §4 Parallel code reading: every issue, before §3

1. Split `pr.diff` into one patch for each changed source file: `git -C ~/dev/cubrid-worktree/develop diff <base>..<fix> -- <file>`, saved as `<rundir>/diff-<file basename>.patch`. With more than 8 files, make one for each `src/<dir>`. Leave out build files.
2. With the `Workflow` tool, start one `agent(prompt, { model: 'opus', effort: 'high', phase: 'Extract' })` for each patch, all in `parallel(...)`. A fix of one file gets one reader. The prompt:

```
You read one part of the engine diff for CBRD-<N> (engine PR #<PR>): the file <rundir>/diff-<dir>.patch.
Issue summary: <2 lines>. Expected behavior after the fix: <2 lines>.
List every place in this patch where a SQL statement could observe a different result, error code,
plan shape, or trace token than before the fix. For each: the function, the condition that reaches
it (hint, parameter, data shape, type, partition, parallel), one SQL statement that reaches it, and
how a test would see it (result value / error / trace token). Also list conditions that this patch
handles but a SQL statement cannot observe (say why). Output: a markdown table with columns
function | condition | SQL | observable as | note. Then list the boundaries of every condition in
the new or changed code (input just below, at and just above it; both sides of every fallback or
dispatch guard; early exit at the first, a middle and the last position) as rows of the same table.
First line of your output: RESULT: <row count>.
Thresholds under CTP sql (test_mode=yes): parallel heap scan 32 pages, parallel sort and hash join floor 2 pages; defaults outside CTP differ (e.g. parallel_scan_page_threshold 2048 before 7355bcec7). Draw page boundaries from these values, not from defaults.
A fix that caches page or record contents on a read path must be probed with statements that write rows they have not read yet (a stored function's DML in the select list, NEXT_VALUE while reading db_serial, INSERT ... SELECT into the same table): CBRD-27041's page copy changed their results.
A fix that opens a new parallel read path must be probed with SELECT ... FOR UPDATE: the rows it reads must stay locked against another session's UPDATE (CBRD-26722: the parallel index scan dropped the row locks while the heap path fell back to serial).
Read only; do not edit files. Use tools/code-index/code-index <workspace> body <function> for context.
```

3. Merge the tables yourself and decide what becomes a case. Write `R<n> | condition (file:line) | case | exclusion`. Remove double rows. Unobservable rows become reasons.
   - Unreachable by SQL: rescans of join inner sides and correlated subqueries in parallel. Those `scan_ptr` and `dptr_list` subtrees are forced serial (`process_xasl_node_recursive_force_cannot_parallel`) (CBRD-27217).
   - Not deterministic: an error that needs one specific row to be lost or doubled (unique violation, PK NULL, FK orphan), when the split of the build selects that row. Judge by counts instead (CBRD-26799).
   - A loop over key-range predicates runs in the order of ascending selectivity. Design its first, middle and last position from the default selectivities and confirm them with `;plan detail` (CBRD-27100).
