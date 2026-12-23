---
name: cubrid-tc-author
description: >-
  Author a CUBRID CTP testcase (sql, shell or shell_perf) for one CBRD issue or engine PR end to end — judge sql / shell / both / out of scope from the fix diff, write the case, prove it on the pre-fix, fix and latest-develop optdebug builds with containerized CTP, open the TC PR with a results table, assign one reviewer (only when the engine PR is already merged into develop), and leave the JIRA comment the outcome calls for. Also the yardstick for reviewing another author's TC PR (review mode: judge and pitfalls only, no reviewer, nothing pushed). Use when asked to "write a TC", "tc 만들어", "테스트케이스 작성", "add a testcase for CBRD-N / PR #N", to review a TC PR against these rules, or when a wayfinder ticket says to follow the TC authoring skill.
---

# cubrid-tc-author

Input: `CBRD-NNNNN` or an engine PR `#N` (CUBRID/cubrid); or another author's TC PR to review.
Output: one TC PR per issue with a three-build results table and a reviewer (merged engine PR only),
or a JIRA comment saying why there is no TC; in review mode, a review report and nothing else.
Everything runs without asking the user. Stop only at a **STOP** line below.

Every step ends with a `Done when` line. Do not start the next step before it holds.
All paths are literal; `<N>` is the CBRD number, `<PR>` the engine PR number.
Run directory for everything that is not the TC itself:
`/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tc-author/CBRD-<N>/` (create it; never /tmp).

Terms: **pre / fix / dev** = the three optdebug builds a case is proven on (the commit before the fix, the fix, latest develop); **bot branch** = `tc/pr-<N>`, created by app/cubrid-tc-sync-bot when engine PR N opens, in each testcases repo; **positive control** = the answer line or control probe that proves the server saw the shape the case claims (`key range:` count, `rewritten query`, `parallel workers`, …); **negative control** = a deliberately failing variant proving the case can fail; **three-point run** = the case directory on pre, fix and dev in parallel containers. The rules between steps and the TCs behind them are in `PITFALLS.md` (`(P<n>)` below); the sql form rules with their cases are `references/sql-pitfalls.md`.

## Step 0 — resolve the input and the mode

1. `CBRD-<N>` given: find the engine PR with
   `gh pr list -R CUBRID/cubrid --search "CBRD-<N> in:title" --state all --json number,state,mergedAt,mergeCommit,headRefOid,baseRefName`.
   `#<PR>` given: `gh pr view <PR> -R CUBRID/cubrid --json title,state,mergedAt,mergeCommit,headRefOid,baseRefName`;
   the CBRD key is the `[CBRD-N]` prefix of the title.
2. Mode: `mergedAt` non-null → **merged mode**; `state == OPEN` → **open mode**. `--mode merged|open`
   in the arguments overrides. Several PRs for one key: take the merged one; if none is merged, the open one.
   No engine PR yet because the TC is written while the issue is being fixed (the fix lives on a local
   engine branch) → **open mode** too, with `pr` = pending until the engine PR is opened.
   **TCs made while fixing an issue ride the engine PR's bot branch** (user, 2026-10-11): every new or
   changed TC file — a new case, an existing case or answer the fix changes, another issue's TC that
   gains a case — goes into the `tc/pr-<PR>` branch the bot creates when the engine PR is opened, in
   the repo that holds the file (sql → cubrid-testcases, shell → cubrid-testcases-private-ex). Never a
   후속 TC PR from the fork for such an issue; the 후속 TC PR is only for an issue whose engine PR is
   already merged (merged mode).
   **A TC PR by another author given to review** → **review mode**: Steps 1–3 are the yardstick
   (ground the issue, judge the verdict and coverage, walk the TC rulebook and the pitfall rules against the PR's files);
   Step 4 only where the review needs runtime evidence. Steps 5–7 never run: no push, no PR, no
   reviewer, no JIRA comment — the output is the review report.
3. Write `mode`, `issue`, `pr`, `merge_commit` (merged mode) or `head_sha` + `base = origin/develop merge-base` (open mode;
   before the engine PR exists, `head_sha` is the local engine branch head) into `<rundir>/facts.md`.
   Every later step reads this file.

Done when `facts.md` holds mode, issue key, PR number, and the sha(s).

## Step 1 — ground (read everything, decide nothing yet)

Follow [references/judge.md](references/judge.md) §1. Produces `<rundir>/ground.md`: issue type,
QA fields, repro SQL, acceptance criteria, attachment list (each read or marked unread with reason),
the fix diff file list, and the spec changes the PR describes.

The QA team's TC rulebook is the source for every TC convention (placement, header, ORDER BY, cleanup, determinism, PR and commit form); read it by absolute path from the TC worktree, since this skill does not run in that clone: sql → `AGENTS.md`, `sql/AGENTS.md`, `sql/rules/test-perspectives.md`, `sql/rules/writing-rules.md` of cubrid-testcases (medium → the same files under `medium/`); shell → `AGENTS.md`, `shell/AGENTS.md`, `shell/rules/test-perspectives.md`, `shell/rules/writing-rules.md` of private-ex. `references/sql-rules.md`, `references/sql-pitfalls.md` and `references/shell-rules.md` hold only where we differ and the CUBRID-internal judging methods; anything else in them that disagrees with the rulebook is their defect: follow the rulebook and tell the user. Cite the rulebook section and its CUBRIDQA ticket. (P3)

When the fix removes or renames something a TC reads (a trace line or token, a plan line, a statistic, a parameter, a hint), every tree of both TC repos is grepped for it — sql and medium of cubrid-testcases, shell, shell_heavy and shell_perf of private-ex — and every hit is changed or removed on the bot branch with its verdict named, because required CI runs no shell_heavy or shell_perf case and a stale one fails first in QA's daily run. (P16)

A shell case repaired for a changed trace or output format is run to its last check on the new build before it is called repaired, because a case that calls `abort_test` at its first failure shows CI that one failure only; and a helper that takes the first `SCAN (table: ...)` line of a trace matches `SCAN (table: <t>), (heap time`, since under `;plan detail` the `expression programs:` block prints a bare `SCAN (table: <t>)` line before the statistics. (P26)

Done when `ground.md` has every section of the §1 template filled or explicitly "none".

## Step 2 — judge: sql / shell / both / out of scope

Follow [references/judge.md](references/judge.md) §2 (the decision table) and §3 (coverage list).
Every issue, small or large: run §4, the parallel Opus code reading through the Workflow tool,
before writing the coverage list (user, 2026-10-08 — a standing explicit request, which is the exception AGENTS.md allows to the lead-reads-source rule). The coverage list comes from the code, not only
from the issue's scenarios.

- A re-execution, prologue or cached-program defect is probed through `csql -C` (a CS client) and written as a CTP **shell** case, because a CTP sql case runs through JDBC and `csql -S` does not pack values, so both can pass on a server that returns the previous execution's value. (P1)
- A §4 reader row that names a suspected defect of the fix itself (wrong rows, an assert, an internal error) is run on the pre and fix builds before the coverage list is written; one that reproduces is an engine regression, fixed and gated on the engine branch first and then pinned by a case with its twin. (P8)
- When the fix commit is from 2026-06/07 and a check needs a parallel temp or list scan, probe the fix build first with a throwaway shell probe copied into the TC worktree (then removed) — a check that passes only on latest develop cannot separate pre from fix. (P2)
- A coverage row excluded because the pre build does not fail is measured on the pre optdebug build in 3 CTP runs with the issue's own shapes (the SQL of its comments too) and with the path shown reached (a trace token, a gdb count); a release-build probe, or data that never reaches the path (a long value the list compresses), is no exclusion reason. (P13)
- A leak the optdebug allocation tracker reports when a request ends is no sql verdict: its assert lands after the reply, the CAS reconnects and the `.result` still matches, and gha-ci fails a run on result lines only, not on cores; judge such a leak with `cubrid memmon` in a shell case (judge.md R2), and keep a serial check below the tracker's 32767 items so a debug pre server still reports it. (P15)

Done when `<rundir>/judge.md` states one verdict with its rule number, and a coverage list whose
every row has a case number or an exclusion reason. Verdict `out of scope` → go to Step 7 (JIRA comment).

## Step 3 — write the case(s)

- sql (and medium): the sql rulebook in the TC worktree (`sql/AGENTS.md` and the two `sql/rules/`
  files it links; medium adds `medium/AGENTS.md` and its two files), then
  [references/sql-rules.md](references/sql-rules.md) (our form on top of it) and
  [references/sql-pitfalls.md](references/sql-pitfalls.md) (seven rules, each with the past cases that
  made it — read before writing). shell and shell_perf: the shell rulebook in the TC worktree
  (`shell/AGENTS.md` and the two `shell/rules/` files it links), then
  [references/shell-rules.md](references/shell-rules.md) for where we differ and our judging methods;
  walk `writing-rules.md` and the shell-rules checklist against every `.sh` file before saving.
- Placement is decided by the **issue type** (judge.md §2 table), never by version.
- A two-session shell scenario is drafted from a probe on the pre build, not from the issue text: the repro's page geometry (`SHOW INDEX CAPACITY` leaf count) is measured on that build and checked by the case, and the `cubrid tranlist` text the case waits for is read from a live run (it shows about the first 30 characters of a statement, and for a stored function the nested statement in the letter case of the function body). (P9)
- A shell check that needs a page latch timeout to happen (a writer that must end with -836) runs only on a release build (`cubrid_rel | grep -q "release build"`) and writes its OK without running on any other build, because a debug server aborts at the timeout and gha-ci tests the optdebug build; it is judged by how long before the scan the writer ends, with a margin measured under a whole CTP shard's load, and the writer's message is matched as either `timed out waiting on WRITE on page` or `unilaterally aborted`, the text csql prints inside CTP. (P10)
- A check on a traced `fetch:` count compares it with `SHOW EXEC STATISTICS ALL` `data_page_fetches` of a second, trace-off execution of the same plan (`set @collect_exec_stats = 1`; within 0.8..1.25; one csql run cannot give both, because SHOW TRACE / SHOW EXEC STATISTICS restart the watch), and hash-join parallelism is read from the line after `PROBE (`, not from the `HASHJOIN (` line. (P4)
- A case that needs a parallel plan is a shell case with its own conf: the parallel heap scan threshold (256 pages) is more than a CTP sql fixture holds at the default conf, a `PARALLEL_ENABLE` function that calls the server cannot be created, and a function without it in the select list keeps the parallel scan (gather row by row, the function on the leader), so a sql case that "turns parallelism on" by a function proves nothing. (P19)
- A shell case makes an internal state or a timing with the engine's fault injection (`fault_injection_test`, or `fault_injection_ids` with a fault injection code) wherever that makes the same state (its codes are looked for in the functions called there too, not only in the function's own body), and uses gdb (`gdb --args`, `gdb -p`, gdb through vgdb, and pstack, gstack and gcore, which are gdb attach scripts) only for a state no fault injection code makes or for a thread ordering CBRD-28909's sync points do not give yet; under gdb it calls no function of the process (the image's gdb 8.2 fails inferior calls on the CI hosts) and ends NOK when gdb is missing or cannot run or attach (a `write_ok` there passes with no scenario run, as `cbrd_27194` lines 53-57 do). A fault injection case says in its description block what it checks on a release build, where the codes compile out, as `cbrd_28061` does, instead of reaching the point with gdb there. The case uses no strace or ltrace (not in the image) and only its own directory: each shard's entrypoint deletes every other case's `cases/` directory, so a path into another TC (`../../../<tc>/cases/`) passes locally and fails in CI. (P20)
- Before saving, walk the seven pitfall rules against every sql file and write `<rundir>/pitfalls.md`
  (one row per rule per file: `n/a`, `clear` with the answer token or probe as evidence, or `hit →
  case`); then run the checklist at the end of the rules file and fix every miss.

Done when the file(s) exist in the TC worktree, `<rundir>/pitfalls.md` has its 7 rows per sql file
with no open `hit`, the checklist has no miss, and `git status` in that worktree shows only the new files.

- A sql case that shows the trace of an `EXECUTE` first runs a traced statement of its own and its `show trace`, because an execution of a prepared statement sets no query plan and prints the one that a former case, whose last traced query had no `show trace`, left in the session, so the answer depends on which case ran before it. (P25)
- Every optimizer hint a case writes is checked before the first run against the hint table of the engine base it runs on (`git -C <engine worktree> grep -n INIT_PT_HINT <base> -- src/parser/csql_grammar.y`), and after the run each traced query's `rewritten query` line shows it: the parser drops an unknown hint without a warning, and retired names live on in merged TCs and old PR text (`NO_PARALLEL_HEAP_SCAN`, renamed `NO_PARALLEL_SCAN` by CBRD-26722 on 2026-05-27, is still in cbrd_26711, cbrd_26722 and cbrd_28244). (P22)

## Step 4 — verify on three builds

Follow [references/verify.md](references/verify.md): obtain the pre-fix, fix and latest-develop
optdebug installs, generate the answer on the fix build, run the case directory on all three in
parallel containers, run the fix build 3 times for determinism, then (sql) once more as `sql_by_cci`
and once over the TC's parent directory, and read verdicts from the runner.
The lead runs the builds and CTP itself (verify.md); nothing there is delegated to a worker.
To prove a shell case records failures, build a negative control without a worktree — `read-tree` into a temporary `GIT_INDEX_FILE`, `hash-object -w` the changed file, `update-index --cacheinfo`, `write-tree`, `commit-tree` — force one check to fail (its expected value +1), never push the commit, run it with `TC_REF=<that sha>`, then `git worktree remove` the runner's tc-worktree for that sha; and count the `.result` lines against the number of `write_ok`/`write_nok` calls (one line per check). (P5)
A TC held on the fork (verify.md §6b) copies its judge and coverage list, its results table and its PR and JIRA drafts into the wayfinder ticket before the session ends, because a scratch run dir that waits idle can be pruned. (P12)

`sql_by_cci` on a locally built install cores CTP's CCI client `ccqt` before its first case (`core.ccqt.1601`, `success=0 fail=0 total=0`), whatever the code, while the gha-ci archive build of develop passes the same case; so the CCI run of verify.md §4 uses an archive install (`builds/develop/<sha>/debug`) when one exists, and for a fix that exists only as a local build the CCI row of the results table is the engine PR's CI `sql_by_cci` run, named as such. (P18)

Done when `<rundir>/results.md` holds the table (build, sha, OK/NOK per case, cores) and the
expectation column matches the rule in verify.md §5 for every row. A **latest-develop regression**
(verify.md §6) → Step 7 with the regression comment; the PR is not opened.

## Step 5 — commit, push, open the TC PR

Follow [references/pr-and-jira.md](references/pr-and-jira.md) §1–§3 (branch and push per mode,
title, body template, inline design comments).
Push to `tc/pr-<N>` only once its head is the bot's "chore: Initialize TC branch" commit (or the TC PR exists); fetch it with `+refs/heads/tc/pr-N:refs/remotes/origin/tc/pr-N`; closing the engine PR closes its TC PRs and deletes their branches, and reopening it brings both back with their TC commits (check the head against the last one pushed; cherry-pick only what is missing); when the bot's private-ex job times out (branch == develop, no chore commit), push the TC commits first and then `gh run rerun <run> -R CUBRID/cubrid --failed`. (P6)
A TC PR body names every file the PR adds or changes, and for every changed answer file its changed lines and the reason, as a per-file table generated from the PR's diff against its base; a commit that adds or changes a file after the body was written rewrites the body before the PR is marked ready, and a verdict a change drops or redefines is named with the engine feature it went with. (P14)
`tc/pr-<N>` is never deleted or renamed, and a TC change is dropped with a commit that reverts it on `tc/pr-<N>`: the bot squash-merges the TC PR onto TC develop after the engine PR as the branch stands, so a file deleted there is deleted on TC develop too, and a TC PR of ours is never merged, closed or set to draft by hand. (P21)
When a bot TC PR has a change, the body of its squash commit is written between `<!-- squash-message -->` and `<!-- /squash-message -->` in the TC PR's body before the engine PR merges: the form there is taken out of its HTML comment, filled in, and its unused parts and placeholders deleted, since the bot ignores the whole text while a placeholder is left. Without it the bot joins every commit message of the branch, the TEMP exclusions and their reverts included, into TC develop's history. (P24)

Done when the PR URL is in `<rundir>/results.md` and the inline review is posted.

## Step 6 — request shparkcubrid as reviewer when the TC PR is out of draft

Every PR of ours that leaves draft — the engine PR and each TC PR in either TC repo — gets `shparkcubrid` requested as a reviewer in the same step (`gh pr edit <n> -R CUBRID/<repo> --add-reviewer shparkcubrid`, checked in `gh pr view <n> -R CUBRID/<repo> --json reviewRequests`): he assigns the reviewers and leaves, or reviews it himself, so no other reviewer is picked at that step. (P17)

`mode: merged` (the engine PR is already in develop, the TC PR is opened ready) → request `shparkcubrid` as
above and write `reviewer: shparkcubrid` in `<rundir>/reviewer.md`. Open mode (the TC rides the engine PR's
bot branch; the bot opens its TC PR as a draft and merges it after the engine PR, and `ci-test-result-handle` marks it ready
and requests `shparkcubrid` on it in the step that takes the engine PR out of draft) and review mode get no request here: write "no reviewer: <open mode|review mode>" in `<rundir>/reviewer.md`.

Done when `reviewer.md` holds the skip line (open or review mode), or `gh pr view <tc-pr> --json
reviewRequests` lists `shparkcubrid` (merged mode). The QA logins CODEOWNERS requests at
PR creation (e.g. kwonhoil, ssihil) stay; never remove them.

## Step 7 — JIRA comment (only three kinds)

Follow [references/pr-and-jira.md](references/pr-and-jira.md) §5. Post only for: out of scope
(performance-only), no TC possible, latest-develop regression. A normal PR gets no JIRA comment.
A JIRA comment that says an issue gets no TC (out of scope, no TC possible) opens with a mention of the QA contact 권호일 (`[~hikwon]`) and gives the reason, and it is posted also when that decision was made earlier and is recorded on another issue or PR. (P11)

Done when the comment URL is recorded, or `results.md` says "JIRA comment: none (normal PR)".

## After the PR — reviews

Greptile or Codex comments on an opened TC PR: [references/pr-and-jira.md](references/pr-and-jira.md) §6
(check the reviewed commit and existing replies first; a real gap goes through Steps 3-4 again).
A human reviewer's find goes the same way.
(`/run rerun <id>` reruns only the cases that failed in run `<id>`, on the same engine head and the latest TC branch.) When the engine commit is unchanged and only shell TC files changed, post `/run rerun <previous run id>` on the engine PR — it reruns just that run's cases on the latest TC branch content in minutes; a full `/run shell` (~2 h) only when the engine commit changed or a case outside the previous run needs coverage. (P7) Every miss a review or a three-point run exposes adds
one past-case line under its rule in `references/sql-pitfalls.md` (or shell-rules.md), in the
tooling repo, in the same work that fixes the TC: `CBRD-N (date, caught by ...): wrote → ran or
missed → fix`. A find that fits no rule gets a new rule, never a loose fact. A shell lesson that is
not CUBRID-internal (a CTP or bash trap any shell TC can hit) is also proposed to QA: draft a
CUBRIDQA-1505 comment with the rule and one piece of evidence (review comment, CI run), show it to
the user in Korean, and post only after the user agrees.

## Final report (same turn as the last step)

Print: verdict + rule, TC path(s), the three-build table, PR URL, reviewer, JIRA comment URL or
"none", and anything left undone with the reason. Delete extracted archive installs under
`~/optdebug/CUBRID-cbrd<N>-*` only after the table is written.
