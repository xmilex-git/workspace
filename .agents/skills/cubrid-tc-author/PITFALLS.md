# PITFALLS — cross-step rules and the TCs that produced them

The sql form rules and their past cases live in `references/sql-pitfalls.md` (seven rules, walked per
file in Step 3) and `references/shell-rules.md`; this file holds the rules that sit between steps
(judging, oracles, the bot branch, CI). Each `P<n>` is one rule. The **Rule** line is the exact
sentence SKILL.md carries at the step named in **Applies at**; keep the two byte-identical.
**Source** is where the lesson lived before it was folded in here (auto-memory slugs are deleted
once absorbed; kept for traceability only).

Adding a case: one `Case (YYYY-MM-DD):` line under the rule it confirms, in the session that hit it.
A new rule only when no rule fits — then add the sentence to SKILL.md in the same commit.

## Grounding (Step 1)

### P16 — a removed trace line is grepped in every TC tree
- Rule: When the fix removes or renames something a TC reads (a trace line or token, a plan line, a statistic, a parameter, a hint), every tree of both TC repos is grepped for it — sql and medium of cubrid-testcases, shell, shell_heavy and shell_perf of private-ex — and every hit is changed or removed on the bot branch with its verdict named, because required CI runs no shell_heavy or shell_perf case and a stale one fails first in QA's daily run.
- Applies at: Step 1 — ground
- Case (2026-12-07, CBRD-28345): private-ex #5313 updated 14 shell cases that grepped the removed `HASHJOIN (` / `PROBE (` / `SPLIT (` lines, but its grep stopped at `shell`; `shell_perf/_40_guava/cbrd_25717_split_scaling` read `SPLIT (time:` and `HASHJOIN (... parallel workers`, went NOK with all 4 verdicts empty in QA's shell_perf daily from 11.5.0.3235-9fddbdc, and QA removed it in private-ex #5535 (approved, review 6217936743).
- Case (2026-12-18, CBRD-29127): the fix moved fault injection 900001 from every representation reload to a representation cache miss; a grep of private-ex for the code found `shell/_06_issues/_26_2h/cbrd_29097`, whose cases 3 and 4 read the old representation before their hold, and the develop copy of that TC went NOK on the fix build ("held: no, it ended before the growth"); `355b3a762` on tc/pr-9349 restarts the server before each hold (OK on pre, fix and develop). A fault injection code whose trigger the fix moves is one of the things a TC reads.

## Judging (Step 2)

### P1 — re-execution defects live on the CS path
- Rule: A re-execution, prologue or cached-program defect is probed through `csql -C` (a CS client) and written as a CTP **shell** case, because a CTP sql case runs through JDBC and `csql -S` does not pack values, so both can pass on a server that returns the previous execution's value.
- Applies at: Step 2
- Case (2026-10-15, PR 7658): `prepare st from 'select (? + 1) * n …'` executed with 1, 10, 100 returned the previous value on the PR head in csql -C (3 runs) and in a CTP shell case, but correct values in csql -S and in the same SQL as a CTP sql case. The per-execution array was db_private_alloc'd and freed; when the next execution got the same block back the stale pointer read the right value. The CS-only diffs were in the compare files but not in the session summary, so the review nearly posted without its most serious finding.
- Source: memory:stale-read-defects-need-cs-csql-path

### P2 — a parallel temp scan may be unreachable on the fix build
- Rule: When the fix commit is from 2026-06/07 and a check needs a parallel temp or list scan, probe the fix build first with a throwaway shell probe copied into the TC worktree (then removed) — a check that passes only on latest develop cannot separate pre from fix.
- Applies at: Step 2
- Case (2026-10-08, CBRD-26839, map #394 ticket #397): on the 85984d18d optdebug build (2026-06-08) none of 13 derived-table shapes (no_merge plain / WHERE / expression / GROUP BY / count / max / sum / ORDER BY … LIMIT) ran its list scan in parallel, even reading all 500,000 rows; the same queries print a parallel `temp` line on fbaee9282. The enabling commit was not bisected (CBRD-27292, 09-01, is a candidate). The TC dropped its temp checks.
- Source: memory:px-temp-scan-unreachable-on-june-builds

### P3 — QA's conventions are the yardstick
- Rule: The QA team's TC rulebook is the source for every TC convention (placement, header, ORDER BY, cleanup, determinism, PR and commit form); read it by absolute path from the TC worktree, since this skill does not run in that clone: sql → `AGENTS.md`, `sql/AGENTS.md`, `sql/rules/test-perspectives.md`, `sql/rules/writing-rules.md` of cubrid-testcases (medium → the same files under `medium/`); shell → `AGENTS.md`, `shell/AGENTS.md`, `shell/rules/test-perspectives.md`, `shell/rules/writing-rules.md` of private-ex. `references/sql-rules.md`, `references/sql-pitfalls.md` and `references/shell-rules.md` hold only where we differ and the CUBRID-internal judging methods; anything else in them that disagrees with the rulebook is their defect: follow the rulebook and tell the user. Cite the rulebook section and its CUBRIDQA ticket.
- Applies at: Step 1
- Case (2026-10-08, #411): the user: "이거 어딘가에 clone해놓고 편하게 봐. 자주 참조할거같으니." CTP's own docs are `~/cubrid-testtools/CTP/../doc/{sql_guide,shell_guide}.md`. A host without the clone: `git clone https://github.com/tw-kang/cubrid-agent ~/dev/cubrid-agent`.
- Case (2026-10-30, CUBRIDQA-1686): QA merged the shell rulebook into private-ex develop (PR 4585); it replaced `skills/in-progress/create-shell` as the shell yardstick, and the user decided where we differ (optdebug only, half-year by TC date, empty draft kept, `kill -INT` on a saved pid, shell_perf for R4).
- Case (2026-11-03, CUBRIDQA-1692): QA merged the sql and medium rulebook into cubrid-testcases develop (PR 3912) and fixed the shell half-year rule to the TC date (private-ex 4661) and the list/flow TC SQL placement (4681). It replaced cubrid-agent `skills/qa/*` as the sql yardstick; the user decided: our files keep only differences and internal methods, `recompile` only on queries a `show trace` reads, a `sql_by_cci` run on the fix build (supersedes 2026-10-08 "no CCI runs"), header cap 30 lines without a floor, the TC's parent directory run once on the fix build, medium only for mdb inheritance/collection/vclass, nothing raised with QA this time.
- Source: memory:cubrid-agent-clone-reference

### P13 — an exclusion is measured on optdebug with the issue's own shapes
- Rule: A coverage row excluded because the pre build does not fail is measured on the pre optdebug build in 3 CTP runs with the issue's own shapes (the SQL of its comments too) and with the path shown reached (a trace token, a gdb count); a release-build probe, or data that never reaches the path (a long value the list compresses), is no exclusion reason.
- Applies at: Step 2 — judge (coverage list)
- Case (2026-12-07, CBRD-28243, caught by the QA review in JIRA comment 4780455): TC #5391 excluded the issue comment's hash list scan shape as "0 of 10 on develop release" and the long-tuple shape as "develop release ended". On the optdebug pre build 50c23980c the comment's view self join and two variants of it over the TC's data crashed on the first run at the WRITE request in qfile_jump_scan_tuple_position, 3 of 3 CTP runs as a check; the long-tuple probe had used lpad values, which never made a continuation page (md5 chains do: 80800 qfile_assemble_overflow_tuple calls under gdb). The CTE form never takes the hash list scan (MEMOIZE NL or the hash join); the view read on both sides of a RIGHT JOIN with USE_NL and max_hash_list_scan_size=16K does (hash temp(f)). A follow-up TC PR added both checks.

### P15 — a request-end tracker assert is not a sql verdict
- Rule: A leak the optdebug allocation tracker reports when a request ends is no sql verdict: its assert lands after the reply, the CAS reconnects and the `.result` still matches, and gha-ci fails a run on result lines only, not on cores; judge such a leak with `cubrid memmon` in a shell case (judge.md R2), and keep a serial check below the tracker's 32767 items so a debug pre server still reports it.
- Applies at: Step 2 — judge
- Case (2026-12-07, CBRD-28634): sql probes of a serial batch hash build over 3000 rows of 400-byte VARCHAR cored the pre optdebug server (restrack_assert; the error log listed 3000 buffers, first_caller=object_primitive.c:14888), yet the pre and fix `.result` files were byte-identical and a session variable set before the query still read back at the end of the file: the server's abort handler first kills the local clients and writes the call stack, and the JDBC session reconnects meanwhile. gha-ci-suite.yml's Verdict step exits 1 only on failed results. The parallel build kept the buffers in the px workers' private heaps, which the tracker does not follow; memmon's heaplayers/lea_heap.c sum grew 55.9 to 109.3 MB over 10 executions on pre and 0 on the fix, so the TC became shell cbrd_28634 with the serial query kept at 3000 rows for its debug-build report check.

## Oracles (Step 3)

### P4 — trace numbers need a trace-off oracle
- Rule: A check on a traced `fetch:` count compares it with `SHOW EXEC STATISTICS ALL` `data_page_fetches` of a second, trace-off execution of the same plan (`set @collect_exec_stats = 1`; within 0.8..1.25; one csql run cannot give both, because SHOW TRACE / SHOW EXEC STATISTICS restart the watch), and hash-join parallelism is read from the line after `PROBE (`, not from the `HASHJOIN (` line.
- Applies at: Step 3
- Case (2026-10-11, workspace#428 trace-accuracy shell TC): shell-rules say never use fetch, but for a trace-accuracy defect fetch is the subject; these two oracles made it deterministic (fix 12/12 OK over 6 runs, pre 7 NOK every run on develop be683e04c optdebug, 200k-row t, thresholds 32). statdump `Num_data_page_fetches` also counts vacuum of the just-loaded tables, so it only serves against a big query. Deterministic pre-fix NOKs seen: parallel SCAN rows = readrows; NL parallel outer SCAN `readrows: 0, rows: 0`; SELECT fetch 1828 vs 71723; GROUPBY page < 4 × 150; hash aggregation readrows 10011 instead of 16000; partitioned parallel scan without `"parallel heap"` in JSON.
- Case (2026-12-05, CBRD-27041 shell cbrd_27041): a change that turned the outer heap scan's page fixes from one per record into one per page had been judged R5 plus a "성능 TC 필요" comment on 2026-10-08, before this rule; the trace fetch of the outer scan (pre 24708, fix 1416, develop 744 for 6000 rows on 213 pages) and data_page_fetches of a trace-off run separate the points deterministically, so the user made it R3 with a shell case bounded at 8x a fixed scan of the same table. A parallel scan on July-2026 builds prints `fetch: 0` on its SCAN line (worker fetches not merged), so parallel is judged by data_page_fetches only; a filter no row passes keeps the inner scan from adding fetches; and the 0.8..1.25 trace-vs-statistics band fails for counts under about 2000, because a statement adds about 330 fetches of its own (develop 744 vs 1072), so the same bound is applied to both numbers instead.
- Source: memory:trace-tc-oracles

### P5 — a shell TC's failure path is proven with a negative control
- Rule: To prove a shell case records failures, build a negative control without a worktree — `read-tree` into a temporary `GIT_INDEX_FILE`, `hash-object -w` the changed file, `update-index --cacheinfo`, `write-tree`, `commit-tree` — force one check to fail (its expected value +1), never push the commit, run it with `TC_REF=<that sha>`, then `git worktree remove` the runner's tc-worktree for that sha; and count the `.result` lines against the number of `write_ok`/`write_nok` calls (one line per check).
- Applies at: Step 4
- Case (2026-09-30, PR 8009's shell TC cbrd_27484.sh): a helper assigned `result_file="$2"` without `local`, so every later verdict went to that file and the case's `rm -f *.log` deleted them; the `.result` had 1 line for 7 checks while the xtrace in `out/result/shell/current_runtime_logs/test_local.log` showed all 7 `write_ok` calls. CTP reads only the `.result`, so the case reported `[OK]` whatever the later checks found.
- Source: memory:ctp-shell-result-file-global

### P22 — a hint name the engine no longer has was written, ignored, and merged
- Rule: Every optimizer hint a case writes is checked before the first run against the hint table of the engine base it runs on (`git -C <engine worktree> grep -n INIT_PT_HINT <base> -- src/parser/csql_grammar.y`), and after the run each traced query's `rewritten query` line shows it: the parser drops an unknown hint without a warning, and retired names live on in merged TCs and old PR text (`NO_PARALLEL_HEAP_SCAN`, renamed `NO_PARALLEL_SCAN` by CBRD-26722 on 2026-05-27, is still in cbrd_26711, cbrd_26722 and cbrd_28244).
- Applies at: Step 3 (writing), Step 4 (reading the answer)
- Case (2026-12-04 written, 2026-12-07 caught by reviewer soheejung-cs on cubrid-testcases#4780 and cubrid-testcases-private-ex#5512): cbrd_28345_review_fixes.sql used `NO_PARALLEL_HEAP_SCAN` for the serial twins of Cases 1-3; it merged with cubrid-testcases#4605 on 12-04 and nobody saw it, and the 12-07 follow-up copied it into Case 9 and into the new shell TC cbrd_28345_list_io. develop's grammar has only `INIT_PT_HINT("NO_PARALLEL_SCAN", ...)` (csql_grammar.y:24615; 54 hints in the table); CBRD-26722 (PR #7062) renamed the hint. The answer's `rewritten query` printed `ORDERED USE_HASH NO_PARALLEL_HASH_JOIN` without it, and the cases passed only because `NO_PARALLEL_HASH_JOIN` kept the driving scan serial too. The old name came from text, not from the engine: it is still in merged TCs (sql/_36_guava/cbrd_26711, cbrd_26722, shell/_40_guava/cbrd_28244, medium 6165d.sql) and in the PR corpus of cubrid-pr-create (5850.md, 6141.md, 6241.md), and no step compared a written hint with the grammar or looked for it in the rewritten query.
- Source: the user, to the orchestrator session ("이런 지적을 도대체 우린 왜 받는거야? ... 자기 개선시켜"); origin traced with `git log -S` on csql_grammar.y and GitHub code search

### P23 — shell-rules said csql stops at the first error in every mode
- Rule: In its default single-line mode csql runs each statement of a heredoc or an `-i` file on its own and goes on after a failed one (exit code 0); `-c` and `--no-single-line` stop at the first failed statement (exit code 1), and `-e` (`--error-continue`) makes `-c` go on after a failed execution but not after a syntax error, which runs none of a `-c` string. A loop whose statements must fail on every execution therefore runs a heredoc or `-i` file in the default mode, or `-c` with `-e`, and a check reads csql's errors from its stderr, where each starts a line with `ERROR: `.
- Applies at: Step 3 — write the case(s) (`references/shell-rules.md` rule 21)
- Case (2026-12-21, CUBRID/cubrid-testcases-private-ex#6011 / CBRD-27593 review, work session cbrd-27593): the review's negative-control copy (case 2 FOR UPDATE written `for updat`, CTP run shell-20261221T073955Z-48038 on develop a06e9f5af5 optdebug, CS mode) printed the `show trace`, `select sleep(10)` and `rollback` results of session 1's heredoc after the syntax error, while rule 21 said csql without `-e` exits at the first error. `csql_launcher.c` sets `single_line_execution = true` by default, and `csql.c` sends non-interactive input to one whole-stream `csql_execute_statements (FILE_INPUT …)` only when single-line execution is off. An SA probe on the same install (libcubrid `ce4843e7`), one syntax error and one duplicate-key insert per input: heredoc and `-i` ran the statements after both errors with exit code 0; `--no-single-line` (heredoc or `-i`) and `-c` stopped at the first failure with exit code 1, a syntax error running none of the statements; `-c -e` went on after the duplicate key but ran nothing after the syntax error; `-i -e` went on. Probe and output (two runs, same result): `.claude/review/PR-6011/evidence/csql-error-continue-probe.sh`, `.txt`.
- Source: review session judgment, fixed at the orchestrator's request (cubrid-orchestrate P47)

## The bot branch (Step 5)

### P6 — push to `tc/pr-<N>` only after the bot's chore commit
- Rule: Push to `tc/pr-<N>` only once its head is the bot's "chore: Initialize TC branch" commit (or the TC PR exists); fetch it with `+refs/heads/tc/pr-N:refs/remotes/origin/tc/pr-N`; closing the engine PR closes its TC PRs and deletes their branches, and reopening it brings both back with their TC commits (check the head against the last one pushed; cherry-pick only what is missing); when the bot's private-ex job times out (branch == develop, no chore commit), push the TC commits first and then `gh run rerun <run> -R CUBRID/cubrid --failed`.
- Applies at: Step 5
- Case (2026-10-07, #8120): the bot creates the branch by API and pushes its chore commit about a minute later with `--force-with-lease`; a TC commit pushed as soon as `git ls-remote` saw the branch made the bot's push fail ("stale info"), the private-ex job failed and no draft TC PR appeared. Recovery: `gh run rerun --failed` skips creation and creates the draft PR (#4334).
- Case (2026-10-12, #8138): closing the engine PR made "TC Branch Finalize" close both TC PRs and delete both branches; reopening recreated them from the current develop (#3699 → #3733, #4376 → #4402) without the TC commits.
- Case (2026-10-26, #8274): the private-ex job's `git clone` ran past the 10-min job limit ("TC Branch Sync Failed"); `gh run rerun --failed` then failed with "No commits between develop and tc/pr-<N>" until the TC commits were pushed first.
- Case (2026-12-14, CUBRIDQA-1742): the bot opens TC PRs ready, without `Draft:` in the title, so the rule names the TC PR, not the draft.
- Case (2026-12-22, private-ex#6037 review): since CUBRID/cubrid#8598 (12-09) a reopen restores the TC PR and its branch; private-ex#5613 came back with its 2 changed files when #9072 was reopened. The 10-12 case is the old behavior.
- Source: memory:tc-pr-branch-is-bot-created-upstream

### P14 — the PR body lists every file and every changed answer line
- Rule: A TC PR body names every file the PR adds or changes, and for every changed answer file its changed lines and the reason, as a per-file table generated from the PR's diff against its base; a commit that adds or changes a file after the body was written rewrites the body before the PR is marked ready, and a verdict a change drops or redefines is named with the engine feature it went with.
- Applies at: Step 5
- Case (2026-12-07, CBRD-28345, caught by the QA review in JIRA comment 4780453): after the body of cubrid-testcases#4605 was written, later review commits added cbrd_28345_review_fixes.sql (header without Coverage:) and more answers; at merge the body still said 3 case files and 77 + 4 answers grouped by category, while the squash diff held 4 case files, 78 .answer, 4 .answer_cci and 12 changed cbrd_27515 cases. private-ex#5313 grouped 20 existing shell TCs as one line and did not say that cbrd_26719 verdict 5 left with the SPLIT path, nor that cbrd_26311_degree, cbrd_27772, cbrd_26305 and cbrd_25717_parallel_degree changed what they judge. The follow-up appended dated per-file tables to both merged PRs (hunks of `git diff -U0 <squash parent> <merge>` mapped to the nearest case label) and opened #4780 / private-ex#5512 for the header and the missing checks.

## Readers and probes (Steps 2-3)


### P21 — the bot merges `tc/pr-<N>` as it stands, deletions included
- Rule: `tc/pr-<N>` is never deleted or renamed, and a TC change is dropped with a commit that reverts it on `tc/pr-<N>`: the bot squash-merges the TC PR onto TC develop after the engine PR as the branch stands, so a file deleted there is deleted on TC develop too, and a TC PR of ours is never merged, closed or set to draft by hand.
- Applies at: Step 5
- Case (2026-12-14, CUBRIDQA-1742, CUBRID/cubrid#9130): TC Pin squash-merges the TC PR right after the engine PR and deletes the branch; TC develop's ruleset refuses a person's merge of a `tc/pr-*` TC PR ("Do not merge by hand"), TC Pin reopens one a person closed, and Finalize deletes `tc/pr-<N>` when the engine PR is closed. QA: "TC 변경을 빼려면 revert commit push — tc/pr-N 에서 지운 파일은 TC develop 에서도 지워짐."
- Source: QA notice of 2026-12-14 and the orchestrator's spec for this revision
### P8 — a reader's suspected defect is run before it is listed
- Rule: A §4 reader row that names a suspected defect of the fix itself (wrong rows, an assert, an internal error) is run on the pre and fix builds before the coverage list is written; one that reproduces is an engine regression, fixed and gated on the engine branch first and then pinned by a case with its twin.
- Applies at: Step 2 — judge (§4 merge)
- Case (2026-11-27, CBRD-28426 / engine PR #8782): the optimizer reader marked five rows [RISK] from reading alone; three reproduced on the fix build (client abort in `pt_ordbynum_to_key_limit_multiple_ranges`, 3 of 5 rows under multi range optimization, client abort `where_pred == NULL` for an ON function term handed to a covering nested-loop inner). The whole sql suite had passed on that build, and an external review's same finding had been closed as "not reproduced" after 9 shapes that all took an index join. Fixed as b85b284047, pinned by sql Cases 5 and 6.

### P9 — a two-session scenario comes from a probe on the pre build
- Rule: A two-session shell scenario is drafted from a probe on the pre build, not from the issue text: the repro's page geometry (`SHOW INDEX CAPACITY` leaf count) is measured on that build and checked by the case, and the `cubrid tranlist` text the case waits for is read from a live run (it shows about the first 30 characters of a statement, and for a stored function the nested statement in the letter case of the function body).
- Applies at: Step 3 — write the case (shell)
- Case (2026-11-27, CBRD-28426): the issue's repro 5 (60 keys added to the left leaf) gave 3 leaves on develop 435b0b7, so the writer never needed the leaf the reader held and the pre build passed; the 300-key repro (2 leaves) failed on pre as intended. The first CTP run waited 60 s twice for `SLEEP (8)` while tranlist printed `select sleep (8)   from db_root`, and scenarios 3 and 4 were NOK on the fix build.
- Case (2026-11-27, CBRD-28426 round 3): the group by skip scenario was written from a probe query that ended in `order by o.a limit 3`, and the case dropped that tail: without a LIMIT the plan hashes the groups, the stored function runs after the scan, and the scenario passed on the pre build too (the fix runs gave NOK only through the plan check, `skip GROUP BY` missing). A probe of five variants showed the LIMIT is what selects the plan; the case kept `limit 10` and the plan line as a check. A query copied from a probe keeps every clause the probe had until a run shows which ones the plan depends on.

### P10 — a latch-timeout check runs on release builds only
- Rule: A shell check that needs a page latch timeout to happen (a writer that must end with -836) runs only on a release build (`cubrid_rel | grep -q "release build"`) and writes its OK without running on any other build, because a debug server aborts at the timeout and gha-ci tests the optdebug build; it is judged by how long before the scan the writer ends, with a margin measured under a whole CTP shard's load, and the writer's message is matched as either `timed out waiting on WRITE on page` or `unilaterally aborted`, the text csql prints inside CTP.
- Applies at: Step 3 — write the case (shell)
- Case (2026-12-01, CBRD-28426 shell `cbrd_28426` scenario 10, a split undone because the scan holds the next leaf): four runs to get it right. On optdebug the server aborted in `pgbuf_timed_sleep` at the INSERT's latch timeout and every later scenario was NOK; the server log held 2 lines of -836 where the pid check expected 1; under CTP load the INSERT ended with the 35 s scan (ahead 0 s) until the scan was lengthened to 70 s (`sleep (2)` per key, ahead 47 s); and the INSERT's message in CTP was "has been unilaterally aborted by the system", not the timeout text a hand run printed. Final: release 11/11, pre (develop release) NOK on scenario 10, optdebug 11/11 with scenario 10 written OK unrun, so CI does not exercise it.

## Holding a TC (Step 4)

### P12 — a held TC keeps its records in the ticket
- Rule: A TC held on the fork (verify.md §6b) copies its judge and coverage list, its results table and its PR and JIRA drafts into the wayfinder ticket before the session ends, because a scratch run dir that waits idle can be pruned.
- Applies at: Step 4 — verify
- Case (2026-12-05, CBRD-27041): the ticket held on 2026-10-08 pointed to `.git_ignored_dir/scratch/tc-author/CBRD-27041/` for handoff.md, judge.md (R1..R59), results.md, tc-pr-body.md and jira-comment.txt; the directory and the shared pre/post installs were gone when the ticket resumed, so the coverage exclusions of the October code reading were lost and both installs were rebuilt.

## CI (After the PR)

### P7 — a shell-only TC fix reruns, it does not rerun the suite
- Rule: When the engine commit is unchanged and only shell TC files changed, post `/run rerun <previous run id>` on the engine PR — it reruns just that run's cases on the latest TC branch content in minutes; a full `/run shell` (~2 h) only when the engine commit changed or a case outside the previous run needs coverage.
- Applies at: After the PR — reviews
- Case (2026-10-26, private-ex#4511 / CI-only PR #8272): a shapes-only fix was followed by a second full `/run shell`; the user: "다음부턴 shell 만 수정할경우 run rerun 으로 실행하면 그 건만 최신으로 수행되니 그렇게 해."
- Source: memory:ci-shell-fix-use-run-rerun

## JIRA (Step 7)

### P11 — a no-TC comment mentions the QA contact
- Rule: A JIRA comment that says an issue gets no TC (out of scope, no TC possible) opens with a mention of the QA contact 권호일 (`[~hikwon]`) and gives the reason, and it is posted also when that decision was made earlier and is recorded on another issue or PR.
- Applies at: Step 7 — JIRA comment
- Case (2026-12-04, CBRD-27738): the no-TC decision (a race that load decides) was already in a CBRD-27737 comment and in engine PR #8274, so no comment was planned for CBRD-27738; the user: "TC가 필요없을경우엔 JIRA에 댓글로 권호일 님을 멘션해서 필요없는 사유를 남겨야해". Posted on CBRD-27738 with the mention.

### P17 — a merged-mode TC PR got a team member picked by load
- Rule: Every PR of ours that leaves draft — the engine PR and each TC PR in either TC repo — gets `shparkcubrid` requested as a reviewer in the same step (`gh pr edit <n> -R CUBRID/<repo> --add-reviewer shparkcubrid`, checked in `gh pr view <n> -R CUBRID/<repo> --json reviewRequests`): he assigns the reviewers and leaves, or reviews it himself, so no other reviewer is picked at that step.
- Applies at: Step 6 — reviewer
- Case (2026-12-09): the user, to the orchestrator session: "그 pr을 draft->open으로 바꿀때, 앞으로 반드시 shparkcubrid 를 리뷰어로 지정하게끔 바꿔줘. 그럼 그 사람이 리뷰어를 지정하고 본인은 빠질거야. 아님 본인이 리뷰할수도있고. 이건 tc pr 전부 포함이야." Until then a green engine PR was made ready with no reviewer request (PR 9053 had only the author's pick beyondykk9), TC PRs were made ready at merge with none, and a merged-mode TC PR got one team member picked by participation and load.
- Source: the user, to the orchestrator session

### P18 — sql_by_cci cored ccqt on every local build
- Rule: `sql_by_cci` on a locally built install cores CTP's CCI client `ccqt` before its first case (`core.ccqt.1601`, `success=0 fail=0 total=0`), whatever the code, while the gha-ci archive build of develop passes the same case; so the CCI run of verify.md §4 uses an archive install (`builds/develop/<sha>/debug`) when one exists, and for a fix that exists only as a local build the CCI row of the results table is the engine PR's CI `sql_by_cci` run, named as such.
- Applies at: Step 4 — verify (verify.md §4, the CCI run)
- Case (2026-12-11, CBRD-27838, PR #9177): the CCI run of the new case cored ccqt before any case ran; a three-part bisect of the file cored in every part, a develop case (cbrd_25709) cored on the fix build and on a local develop build (caee1bdbc9), and passed on the develop archive build 48c8085da8. Both libcascci builds need the same libraries; the root cause was not traced.
- Source: CBRD-27838 work session

### P19 — a parallel plan needs a shell case with its own conf
- Rule: A case that needs a parallel plan is a shell case with its own conf: the parallel heap scan threshold (256 pages) is more than a CTP sql fixture holds at the default conf, a `PARALLEL_ENABLE` function that calls the server cannot be created, and a function without it in the select list keeps the parallel scan (gather row by row, the function on the leader), so a sql case that "turns parallelism on" by a function proves nothing.
- Applies at: Step 3 — write the case(s)
- Case (2026-12-07, CBRD-28684 probe on develop 7ccb5bc867 optdebug): a sql-only recipe at the default conf ran serially; a non-PARALLEL_ENABLE function in the select list still ran with a parallel scan whose `_db_serial` inner ran in the worker and the function on the leader.
- Source: memory:px-stored-function-and-parallel-threshold (term in GLOSSARY: 병렬 실행과 저장 함수)

### P20 — a shell case reaches engine state with fault injection, gdb only where none reaches, and keeps to its own directory
- Rule: A shell case makes an internal state or a timing with the engine's fault injection (`fault_injection_test`, or `fault_injection_ids` with a fault injection code) wherever that makes the same state (its codes are looked for in the functions called there too, not only in the function's own body), and uses gdb (`gdb --args`, `gdb -p`, gdb through vgdb, and pstack, gstack and gcore, which are gdb attach scripts) only for a state no fault injection code makes or for a thread ordering CBRD-28909's sync points do not give yet; under gdb it calls no function of the process (the image's gdb 8.2 fails inferior calls on the CI hosts) and ends NOK when gdb is missing or cannot run or attach (a `write_ok` there passes with no scenario run, as `cbrd_27194` lines 53-57 do). A fault injection case says in its description block what it checks on a release build, where the codes compile out, as `cbrd_28061` does, instead of reaching the point with gdb there. The case uses no strace or ltrace (not in the image) and only its own directory: each shard's entrypoint deletes every other case's `cases/` directory, so a path into another TC (`../../../<tc>/cases/`) passes locally and fails in CI.
- Applies at: Step 3 — write the case(s)
- Case (2026-12-09, CUBRIDQA-1505 census, comment 4780816): private-ex #5468 `cbrd_27626.sh:61` borrowed cbrd_27093's static strace through `../../../` (alone: NOK, no strace); gdb inferior calls failed in CI (gdb 8.2 XSTATE size against AMX hosts), `cbrd_27139` in 126 and `cbrd_27494` in 60 failed lists.
- Case (2026-12-15, private-ex #5842 review 6349835764, user; superseded 2026-12-21, below): QA's rulebook bans ptrace tools and the user confirmed the ban with fault injection as the only way to an internal state or a timing; gha-ci run 49492452648 still ran gdb (cbrd_27194) and strace `-p` (cbrd_27093) in the CI pod, so the ban rests on the image and the hosts, not on the pod refusing ptrace, and cbrd_27547 attaches gdb through vgdb (image package valgrind-gdb, CUBRIDQA-1674).
- Case (2026-12-17, private-ex #5842 r3 reply 4957521217 to ssihil 4957357878): the facts carry the ban only for strace/ltrace (not in the image), gdb inferior calls (CI hosts), a `write_ok` when gdb cannot run, and attaching (`gdb -p`, pstack) while VM daily's `ptrace_scope` is unknown (scope 1 limits PTRACE_ATTACH only, `gdb --args` still runs); gdb launching a program for breakpoints and memory writes rests on the fault-injection-only stance alone, and gdb reading a core file (`cbrd_27406`) attaches nothing. Of develop `88956dabe`'s 15 gdb TCs, 14 write NOK without gdb, and `cbrd_27494` (inferior calls removed, back since #5593) failed case 6 "gdb did not finish" in 8 of 648 gha-ci shell runs 12-10..12-17, cause not in the artifacts (no gdb log kept).
- Case (2026-12-21, private-ex #5842 r4 at `90bf468114`, user): QA's rulebook took ssihil's four gdb rules into :74. QA's results DB `qaresu` showed `cbrd_27494`, which attaches `gdb -p` to cub_master (a process gdb did not start) and aborts NOK when it cannot, OK in 30 of 30 VM daily shell and shell_debug runs on 17 machines from 12-03 to 12-19, and the four pstack TCs OK, so VM daily allows attach; fault injection has no code at `log_commit_local ()` (`cbrd_28303`) or in the window of #5870 cases 7-12. The user replaced the 12-15 total ban with the conditional gdb rule above. Our replies 4999103610 and 4999103862 ask the rulebook to keep the release-build sentence apart from gdb (`cbrd_28061`) and to treat pstack/gstack/gcore as `gdb -p`; this rule is re-synced with the rulebook's final :74 text when #5842 merges.
- Case (2026-12-22, private-ex #5842 merged 01:46Z; #5870 r3 review 6451936103): the rulebook's final `writing-rules.md:74` says fault injection "when it can make the same state", else a debugger that calls no function, and a TC of the first kind writes what it checks on release; this rule follows it. Our #5870 r1 said no code reaches cases 7-12, read from the window's own function; `log_rollback ()` stops at 200001 inside the `file_destroy ()` its undo calls (run on optdebug). gdb stayed right there, because 200001 does not show the thread's `wait_msecs_override` and a release build has no code.
- Source: memory:cubridqa1505-shell-debug-tools-state

### P24 — write the squash body of a bot TC PR
- Rule: When a bot TC PR has a change, the body of its squash commit is written between `<!-- squash-message -->` and `<!-- /squash-message -->` in the TC PR's body before the engine PR merges: the form there is taken out of its HTML comment, filled in, and its unused parts and placeholders deleted, since the bot ignores the whole text while a placeholder is left. Without it the bot joins every commit message of the branch, the TEMP exclusions and their reverts included, into TC develop's history.
- Applies at: Step 5
- Case (2026-12-22, private-ex#6037 review): the rulebook (`shell/AGENTS.md:40`) asks for this text and none of our skills did; #6021 has it filled in, #5988 merged with its joined commit messages.

### P25 — a traced EXECUTE prints the plan the case before it left
- Rule: A sql case that shows the trace of an `EXECUTE` first runs a traced statement of its own and its `show trace`, because an execution of a prepared statement sets no query plan and prints the one that a former case, whose last traced query had no `show trace`, left in the session, so the answer depends on which case ran before it.
- Applies at: Step 3 — write the case(s)
- Case (2026-12-23, cubrid-testcases#5306): `cbrd_29198_cte` Case 7 passed alone and failed after `cbrd_28837`, whose last traced SELECT has no `show trace`: the first `execute` printed that query's 14 plan lines. A `select count(*)` with its `show trace` before the `prepare` fixed it (CTP with cbrd_28837 in front: 3 of 3 OK).

### P26 — a repaired shell case is run to its last check
- Rule: A shell case repaired for a changed trace or output format is run to its last check on the new build before it is called repaired, because a case that calls `abort_test` at its first failure shows CI that one failure only; and a helper that takes the first `SCAN (table: ...)` line of a trace matches `SCAN (table: <t>), (heap time`, since under `;plan detail` the `expression programs:` block prints a bare `SCAN (table: <t>)` line before the statistics.
- Applies at: Step 1 — ground, and Step 4 — verify
- Case (2026-12-23, private-ex#6080, `cbrd_29127` after CUBRID/cubrid#8630): CI and the reviewers saw check 1 only (`(batch: no` is now `(batch skipped: `); with check 1 repaired, checks 3 and 4 failed with `readrows none`, because `readrows_of` read the plan block's SCAN line. Both repaired: 9 checks OK in 3 of 3 runs.
