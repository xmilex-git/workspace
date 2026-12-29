---
name: cubrid-tc-author
description: >-
  Author a CUBRID CTP testcase (sql, shell or shell_perf) for one CBRD issue or engine PR end to end — judge sql / shell / both / out of scope from the fix diff, write the case, prove it on the pre-fix, fix and latest-develop optdebug builds with containerized CTP, open the TC PR with a results table, assign one reviewer (only when the engine PR is already merged into develop), and leave the JIRA comment the outcome calls for. Also the yardstick for reviewing another author's TC PR (review mode: judge and pitfalls only, no reviewer, nothing pushed). Use when asked to "write a TC", "tc 만들어", "테스트케이스 작성", "add a testcase for CBRD-N / PR #N", to review a TC PR against these rules, or when a wayfinder ticket says to follow the TC authoring skill.
---

# cubrid-tc-author

**Input**: `CBRD-NNNNN`, an engine PR `#N` of CUBRID/cubrid, or a TC PR of another author.
**Output**: one TC PR for each issue with a results table and, for a merged engine PR, a reviewer. Or a JIRA comment that says why there is no TC. Review mode gives only a review report.

- Do all steps without a question to the user. Stop only at a line with **STOP**.
- Do not start a step before the `Done when` of the step before it holds.
- **Steps 0 to 3 run nothing** (`cubrid-engine-dev`, ADR 0111). A probe or a measurement that they ask for is an assumption: write it with its check into `<rundir>/assumptions.md`. Step 4 is the final check. It starts with these probes and corrects the case. Write no answer file before step 4.
- `<N>` is the CBRD number, `<PR>` the engine PR number.
- `<rundir>` is `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tc-author/CBRD-<N>/`. Everything that is not the TC goes there.
- `(P<n>)` points to the incident in `PITFALLS.md`.

## Terms

- **pre / fix / dev**: the three optdebug builds: the commit before the fix, the fix, the latest develop.
- **three-point run**: the case directory on pre, fix and dev, in parallel containers.
- **bot branch**: `tc/pr-<PR>`. The bot app/cubrid-tc-sync-bot creates it in each TC repo when the engine PR opens.
- **twin**: the same query on the old path (a hint or a parameter). Its result block must equal the tested block.
- **positive control**: the answer line or probe that proves that the server saw the claimed shape (`key range:` count, `rewritten query`, `parallel workers`).
- **negative control**: a changed copy that must fail. It proves that the case can fail.
- **rulebook**: the TC rules of QA, in the TC repos.

## Step 0: input and mode

1. Find the engine PR:
   - from a key: `gh pr list -R CUBRID/cubrid --search "CBRD-<N> in:title" --state all --json number,state,mergedAt,mergeCommit,headRefOid,baseRefName`. Of several PRs, take the merged one, else the open one.
   - from a PR: `gh pr view <PR> -R CUBRID/cubrid --json title,state,mergedAt,mergeCommit,headRefOid,baseRefName`. The key is the `[CBRD-N]` of the title.
2. Set the mode (`--mode merged|open` overrides it):
   - **merged**: `mergedAt` is set.
   - **open**: the PR is open, or there is no PR yet because the fix is on a local engine branch (`pr` = pending).
   - **review**: a TC PR of another author. Steps 1-3 are the yardstick for its files. Use step 4 only when the review needs runtime evidence. Never do steps 5-7: no push, no PR, no reviewer, no JIRA comment.
3. In open mode, every new or changed TC file goes into the bot branch `tc/pr-<PR>` of the repo that holds the file (user, 2026-10-11). That includes an existing case or answer that the fix changes. A 후속 TC PR from the fork is only for an engine PR that is already merged.
4. Write `mode`, `issue`, `pr`, and `merge_commit` (merged) or `head_sha` and `base` = merge-base with origin/develop (open) into `<rundir>/facts.md`.

Done when `facts.md` holds the mode, the key, the PR number and the shas.

## Step 1: ground

Follow [references/judge.md](references/judge.md) §1 and write `<rundir>/ground.md`. Decide nothing yet.

- **The rulebook is the source for every TC convention.** Read it from the TC worktree (P3):
  - sql: `AGENTS.md`, `sql/AGENTS.md`, `sql/rules/test-perspectives.md`, `sql/rules/writing-rules.md` of cubrid-testcases. medium: also the same files under `medium/`.
  - shell: `AGENTS.md`, `shell/AGENTS.md`, `shell/rules/test-perspectives.md`, `shell/rules/writing-rules.md` of private-ex.
  - Our references hold only where we differ and how to judge CUBRID internals. When another line of them disagrees with the rulebook, follow the rulebook and tell the user. Cite the section and its CUBRIDQA ticket.
- **The fix removes or renames something that a TC reads** (trace line, plan line, statistic, parameter, hint): search every tree of both TC repos: sql, medium, shell, shell_heavy, shell_perf. Change or remove each hit on the bot branch and name its verdict. CI does not run shell_heavy and shell_perf. (P16)
- **A repaired shell case**: run it to its last check on the new build. A case that calls `abort_test` shows only its first failure. A helper that takes the first scan line of a trace must match `SCAN (table: <t>), (heap time`. (P26)

Done when each section of `ground.md` is filled or says "none".

## Step 2: judge

Follow [references/judge.md](references/judge.md) §2 (verdict), §4 (code reading), §3 (coverage list), in that order. Do §4 for every issue, small or large: it is a standing request of the user (2026-10-08) for subagents. The coverage list comes from the code, not only from the scenarios of the issue.

- Probe a defect of execution again, of the prologue or of a cached program with `csql -C`. Write it as a **shell** case. A sql case runs through JDBC and can pass on a wrong server. (P1)
- When a reader names a defect of the fix itself, run it on pre and fix before you write the coverage list. If it reproduces, correct and gate the engine branch first. Then pin it with a case and its twin. (P8)
- When the fix is from 2026-06 or 2026-07 and a check needs a parallel temp or list scan, probe the fix build first. A check that passes only on develop cannot separate pre from fix. (P2)
- To exclude a row because "pre does not fail", measure it: 3 CTP runs on pre optdebug with the SQL of the issue and its comments, and with proof that the path was reached. (P13)
- A leak that the optdebug tracker reports at the end of a request is no sql verdict. Judge it with `cubrid memmon` in a shell case. Keep a serial check below 32767 items of the tracker. (P15)

Done when `<rundir>/judge.md` has one verdict with its rule number, and each row of the coverage list has a case number or a reason. If the verdict is `out of scope` or `no TC possible`, go to step 7.

## Step 3: write the case

Read before you write: the rulebook, then for sql [references/sql-rules.md](references/sql-rules.md) (form) and [references/sql-pitfalls.md](references/sql-pitfalls.md) (seven rules), for shell and shell_perf [references/shell-rules.md](references/shell-rules.md). Make the worktree by [references/pr-and-jira.md](references/pr-and-jira.md) §1. The **issue type** decides the directory (judge.md §2), never the version.

**sql**

- Before the first run, check each hint against `git -C <engine worktree> grep -n INIT_PT_HINT <base> -- src/parser/csql_grammar.y`. After the run, the `rewritten query` line must show it. The parser drops an unknown hint without a warning (`NO_PARALLEL_HEAP_SCAN` is now `NO_PARALLEL_SCAN`). (P22)
- Before a traced `EXECUTE`, run a traced statement of your own with its `show trace`. If not, the `EXECUTE` prints the plan that a former case left. (P25)
- CTP runs the sql suite with `ha_mode=yes` and `max_plan_cache_entries=0`. A runner of your own must set both. With `ha_mode=yes`, an UPDATE of several rows gives -975 when a row takes a unique value that another row still has. Put such a statement into a shell case. (P27)

**shell**

- Write a two-session scenario from a probe on pre, not from the issue text. Measure the page geometry (`SHOW INDEX CAPACITY`) and let the case check it. Read the `cubrid tranlist` text from a live run: it shows about 30 characters. (P9)
- Run a check that needs a page latch timeout (-836) only on a release build (`cubrid_rel | grep -q "release build"`), and write its OK on other builds. Judge it by how long before the scan the writer ends, with a margin measured under a full shard. Accept `timed out waiting on WRITE on page` and `unilaterally aborted`. (P10)
- Compare a traced `fetch:` count with `data_page_fetches` of `SHOW EXEC STATISTICS ALL`, from a second run without trace (`set @collect_exec_stats = 1`), within 0.8..1.25. Read the parallelism of a hash join from the line after `PROBE (`. (P4)
- A case that needs a parallel plan at the default conf is a shell case with its own conf. (P19)
- Make an internal state with the fault injection of the engine (`fault_injection_test`, or `fault_injection_ids` with a code). (P20)
  - Look for the codes also in the functions that the path calls. Say in the description what the case checks on release, where the codes do not exist.
  - Use gdb (also vgdb, pstack, gstack, gcore) only for a state that no code makes. It is also permitted for a thread order that waits for CBRD-28909.
  - Under gdb, call no function of the process. When gdb is missing or cannot attach, the case ends NOK.
  - Use no strace or ltrace. Use no file of another case: CI deletes the other `cases/` directories.

**Before you save**, walk the seven rules of sql-pitfalls.md for each sql file, and write `<rundir>/pitfalls.md`: one row for each rule and file with `n/a`, `clear` and its evidence, or `hit → case`. Walk the shell rulebook and the shell checklist for each `.sh` file. Then run the checklist of the rules file.

Done when the files are in the TC worktree, no `hit` is open, the checklist has no miss, and `git status` shows only the new files.

## Step 4: verify on three builds

Follow [references/verify.md](references/verify.md):

1. Get the pre, fix and dev installs. Generate the answer on fix.
2. Do a three-point run, then fix 3 times.
3. For sql, run fix again as `sql_by_cci` and one time over the parent directory.

- To prove that a shell case records failures, make a negative control without a worktree. (P5)
  1. `read-tree` into a temporary `GIT_INDEX_FILE`, `hash-object -w` of the changed file, `update-index --cacheinfo`, `write-tree`, `commit-tree`. Force one check to fail (expected value +1). Never push the commit.
  2. Run it with `TC_REF=<that sha>`. Then `git worktree remove` the tc-worktree of that sha.
  3. The number of `.result` lines equals the number of `write_ok` and `write_nok` calls.
- `sql_by_cci` on a local build cores `ccqt` before its first case. Use an archive install. For a fix that exists only as a local build, the CCI row is the `sql_by_cci` run of the engine PR's CI; say so. (P18)
- When a TC waits on the fork (verify.md §6b), copy its judgment, coverage list, results table and drafts into the ticket before the session ends. A timer can delete the scratch directory. (P12)

Done when `<rundir>/results.md` has the table (build, sha, OK/NOK, cores) and each row matches verify.md §5. For a regression of the latest develop (verify.md §6), go to step 7 and do not open the PR.

## Step 5: commit, push, TC PR

Follow [references/pr-and-jira.md](references/pr-and-jira.md) §1-§3.

- Push to `tc/pr-<PR>` only when its head is the bot's "chore: Initialize TC branch" commit, or when the TC PR exists. Fetch it with `+refs/heads/tc/pr-N:refs/remotes/origin/tc/pr-N`. (P6)
  - When the private-ex job of the bot timed out (no chore commit), push first, then `gh run rerun <run> -R CUBRID/cubrid --failed`.
  - A closed engine PR closes its TC PRs and deletes their branches. A reopened one brings them back: compare the head with your last push and cherry-pick only what is missing.
- The body names each file that the PR adds or changes. For each changed answer, give the lines and the reason, in a table made from the diff. When a later commit changes a file, write the body again. When a change drops or redefines a verdict, name the engine feature. (P14)
- Never delete or rename `tc/pr-<PR>`. Drop a change with a revert commit. Never merge, close or draft a TC PR by hand: the bot squash-merges the branch as it is. (P21)
- Before the engine PR merges, fill the body of the squash commit between `<!-- squash-message -->` and `<!-- /squash-message -->` in the TC PR. Take the form out of its HTML comment and delete each unused part and placeholder: with one placeholder left, the bot ignores the text. (P24)

Done when the PR URL is in `<rundir>/results.md` and the inline review is posted.

## Step 6: reviewer

- **Merged mode**: request `shparkcubrid` with `gh pr edit <n> -R CUBRID/<repo> --add-reviewer shparkcubrid`. Check it with `gh pr view <n> -R CUBRID/<repo> --json reviewRequests`. No other reviewer is selected here. The same request belongs to every PR of ours that leaves draft. (P17)
- **Open mode**: no request. `ci-test-result-handle` makes the TC PR ready and requests `shparkcubrid`.
- **Review mode**: no request.
- Never remove the QA logins that CODEOWNERS requests (for example kwonhoil, ssihil).

Done when `<rundir>/reviewer.md` holds `reviewer: shparkcubrid`, or "no reviewer: <open mode|review mode>".

## Step 7: JIRA comment

Follow [references/pr-and-jira.md](references/pr-and-jira.md) §5. Post only for: out of scope (performance only), no TC possible, a regression of the latest develop. A normal PR gets no comment.

A comment that says "no TC" starts with a mention of the QA contact 권호일 (`[~hikwon]`) and gives the reason. Post it also when the decision was made earlier on another issue or PR. (P11)

Done when the comment URL is recorded, or `results.md` says "JIRA comment: none (normal PR)".

## After the PR: reviews

- Answer Greptile and Codex by [references/pr-and-jira.md](references/pr-and-jira.md) §6. A real gap goes through steps 3 and 4 again. Do the same with the find of a person.
- When only shell TC files changed and the engine commit did not, post `/run rerun <previous run id>` on the engine PR. It runs the failed cases of that run on the latest TC branch. Use a full `/run shell` only for a changed engine commit or a case outside that run. (P7)
- **Each miss that a review or a three-point run exposes** becomes a line in `PITFALLS.md` under its sql or shell rule, in the same work: `CBRD-N (date, caught by ...): wrote → ran or missed → fix`. If no rule fits, add a rule to sql-pitfalls.md or shell-rules.md too.
- When a shell lesson can hit any shell TC, also draft a CUBRIDQA-1505 comment with the rule and one piece of evidence. Show it to the user in Korean and post it only after the user agrees.

## Final report

Print these: the verdict and its rule, the TC paths, the three-build table, the PR URL, the reviewer, the JIRA comment URL or "none". Say what is not done, with the reason. Then delete the installs `~/optdebug/CUBRID-cbrd<N>-*`.
