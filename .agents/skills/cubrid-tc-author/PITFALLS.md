# PITFALLS — the cases behind the rules

`### P<n>` holds the cases that paid for the rule marked `(P<n>)`. The rule itself is only in `SKILL.md` or a file that `SKILL.md` names.

For a new case, add one `- Case (YYYY-MM-DD):` line under its rule. For a new rule, write the rule in `SKILL.md` and its entry here in the same commit. A `Case (reason)` line gives the why of a rule.

## Grounding (Step 1)

### P16 — a removed trace line is grepped in every TC tree
- Case (2026-12-07, CBRD-28345): private-ex #5313 updated 14 shell cases that grepped the removed `HASHJOIN (` / `PROBE (` / `SPLIT (` lines, but its grep stopped at `shell`; `shell_perf/_40_guava/cbrd_25717_split_scaling` read `SPLIT (time:` and `HASHJOIN (... parallel workers`, went NOK with all 4 verdicts empty in QA's shell_perf daily from 11.5.0.3235-9fddbdc, and QA removed it in private-ex #5535 (approved, review 6217936743).
- Case (2026-12-18, CBRD-29127): the fix moved fault injection 900001 from every representation reload to a representation cache miss; a grep of private-ex for the code found `shell/_06_issues/_26_2h/cbrd_29097`, whose cases 3 and 4 read the old representation before their hold, and the develop copy of that TC went NOK on the fix build ("held: no, it ended before the growth"); `355b3a762` on tc/pr-9349 restarts the server before each hold (OK on pre, fix and develop). A fault injection code whose trigger the fix moves is one of the things a TC reads.

## Judging (Step 2)

### P1 — re-execution defects live on the CS path
- Case (2026-10-15, PR 7658): `prepare st from 'select (? + 1) * n …'` executed with 1, 10, 100 returned the previous value on the PR head in csql -C (3 runs) and in a CTP shell case, but correct values in csql -S and in the same SQL as a CTP sql case. The per-execution array was db_private_alloc'd and freed; when the next execution got the same block back the stale pointer read the right value. The CS-only diffs were in the compare files but not in the session summary, so the review nearly posted without its most serious finding.
- Source: memory:stale-read-defects-need-cs-csql-path

### P2 — a parallel temp scan may be unreachable on the fix build
- Case (reason): A check that passes only on the latest develop cannot separate pre from fix.
- Case (2026-10-08, CBRD-26839, map #394 ticket #397): on the 85984d18d optdebug build (2026-06-08) none of 13 derived-table shapes (no_merge plain / WHERE / expression / GROUP BY / count / max / sum / ORDER BY … LIMIT) ran its list scan in parallel, even reading all 500,000 rows; the same queries print a parallel `temp` line on fbaee9282. The enabling commit was not bisected (CBRD-27292, 09-01, is a candidate). The TC dropped its temp checks.
- Source: memory:px-temp-scan-unreachable-on-june-builds

### P3 — QA's conventions are the yardstick
- Case (2026-10-08, #411): the user: "이거 어딘가에 clone해놓고 편하게 봐. 자주 참조할거같으니." CTP's own docs are `~/cubrid-testtools/CTP/../doc/{sql_guide,shell_guide}.md`. A host without the clone: `git clone https://github.com/tw-kang/cubrid-agent ~/dev/cubrid-agent`.
- Case (2026-10-30, CUBRIDQA-1686): QA merged the shell rulebook into private-ex develop (PR 4585); it replaced `skills/in-progress/create-shell` as the shell yardstick, and the user decided where we differ (optdebug only, half-year by TC date, empty draft kept, `kill -INT` on a saved pid, shell_perf for R4).
- Case (2026-11-03, CUBRIDQA-1692): QA merged the sql and medium rulebook into cubrid-testcases develop (PR 3912) and fixed the shell half-year rule to the TC date (private-ex 4661) and the list/flow TC SQL placement (4681). It replaced cubrid-agent `skills/qa/*` as the sql yardstick; the user decided: our files keep only differences and internal methods, `recompile` only on queries a `show trace` reads, a `sql_by_cci` run on the fix build (supersedes 2026-10-08 "no CCI runs"), header cap 30 lines without a floor, the TC's parent directory run once on the fix build, medium only for mdb inheritance/collection/vclass, nothing raised with QA this time.
- Source: memory:cubrid-agent-clone-reference

### P13 — an exclusion is measured on optdebug with the issue's own shapes
- Case (2026-12-07, CBRD-28243, caught by the QA review in JIRA comment 4780455): TC #5391 excluded the issue comment's hash list scan shape as "0 of 10 on develop release" and the long-tuple shape as "develop release ended". On the optdebug pre build 50c23980c the comment's view self join and two variants of it over the TC's data crashed on the first run at the WRITE request in qfile_jump_scan_tuple_position, 3 of 3 CTP runs as a check; the long-tuple probe had used lpad values, which never made a continuation page (md5 chains do: 80800 qfile_assemble_overflow_tuple calls under gdb). The CTE form never takes the hash list scan (MEMOIZE NL or the hash join); the view read on both sides of a RIGHT JOIN with USE_NL and max_hash_list_scan_size=16K does (hash temp(f)). A follow-up TC PR added both checks.

### P15 — a request-end tracker assert is not a sql verdict
- Case (reason): The assert of the tracker comes after the reply, the CAS reconnects and the `.result` still matches; gha-ci fails a run on result lines only, not on cores.
- Case (2026-12-07, CBRD-28634): sql probes of a serial batch hash build over 3000 rows of 400-byte VARCHAR cored the pre optdebug server (restrack_assert; the error log listed 3000 buffers, first_caller=object_primitive.c:14888), yet the pre and fix `.result` files were byte-identical and a session variable set before the query still read back at the end of the file: the server's abort handler first kills the local clients and writes the call stack, and the JDBC session reconnects meanwhile. gha-ci-suite.yml's Verdict step exits 1 only on failed results. The parallel build kept the buffers in the px workers' private heaps, which the tracker does not follow; memmon's heaplayers/lea_heap.c sum grew 55.9 to 109.3 MB over 10 executions on pre and 0 on the fix, so the TC became shell cbrd_28634 with the serial query kept at 3000 rows for its debug-build report check.

## Oracles (Step 3)

### P4 — trace numbers need a trace-off oracle
- Case (reason): One csql run cannot give both counts, because SHOW TRACE and SHOW EXEC STATISTICS restart the watch.
- Case (2026-10-11, workspace#428 trace-accuracy shell TC): shell-rules say never use fetch, but for a trace-accuracy defect fetch is the subject; these two oracles made it deterministic (fix 12/12 OK over 6 runs, pre 7 NOK every run on develop be683e04c optdebug, 200k-row t, thresholds 32). statdump `Num_data_page_fetches` also counts vacuum of the just-loaded tables, so it only serves against a big query. Deterministic pre-fix NOKs seen: parallel SCAN rows = readrows; NL parallel outer SCAN `readrows: 0, rows: 0`; SELECT fetch 1828 vs 71723; GROUPBY page < 4 × 150; hash aggregation readrows 10011 instead of 16000; partitioned parallel scan without `"parallel heap"` in JSON.
- Case (2026-12-05, CBRD-27041 shell cbrd_27041): a change that turned the outer heap scan's page fixes from one per record into one per page had been judged R5 plus a "성능 TC 필요" comment on 2026-10-08, before this rule; the trace fetch of the outer scan (pre 24708, fix 1416, develop 744 for 6000 rows on 213 pages) and data_page_fetches of a trace-off run separate the points deterministically, so the user made it R3 with a shell case bounded at 8x a fixed scan of the same table. A parallel scan on July-2026 builds prints `fetch: 0` on its SCAN line (worker fetches not merged), so parallel is judged by data_page_fetches only; a filter no row passes keeps the inner scan from adding fetches; and the 0.8..1.25 trace-vs-statistics band fails for counts under about 2000, because a statement adds about 330 fetches of its own (develop 744 vs 1072), so the same bound is applied to both numbers instead.
- Source: memory:trace-tc-oracles

### P5 — a shell TC's failure path is proven with a negative control
- Case (2026-09-30, PR 8009's shell TC cbrd_27484.sh): a helper assigned `result_file="$2"` without `local`, so every later verdict went to that file and the case's `rm -f *.log` deleted them; the `.result` had 1 line for 7 checks while the xtrace in `out/result/shell/current_runtime_logs/test_local.log` showed all 7 `write_ok` calls. CTP reads only the `.result`, so the case reported `[OK]` whatever the later checks found.
- Source: memory:ctp-shell-result-file-global

### P22 — a hint name the engine no longer has was written, ignored, and merged
- Case (reason): `NO_PARALLEL_HEAP_SCAN` was renamed by CBRD-26722 on 2026-05-27 and is still in cbrd_26711, cbrd_26722 and cbrd_28244.
- Case (2026-12-04 written, 2026-12-07 caught by reviewer soheejung-cs on cubrid-testcases#4780 and cubrid-testcases-private-ex#5512): cbrd_28345_review_fixes.sql used `NO_PARALLEL_HEAP_SCAN` for the serial twins of Cases 1-3; it merged with cubrid-testcases#4605 on 12-04 and nobody saw it, and the 12-07 follow-up copied it into Case 9 and into the new shell TC cbrd_28345_list_io. develop's grammar has only `INIT_PT_HINT("NO_PARALLEL_SCAN", ...)` (csql_grammar.y:24615; 54 hints in the table); CBRD-26722 (PR #7062) renamed the hint. The answer's `rewritten query` printed `ORDERED USE_HASH NO_PARALLEL_HASH_JOIN` without it, and the cases passed only because `NO_PARALLEL_HASH_JOIN` kept the driving scan serial too. The old name came from text, not from the engine: it is still in merged TCs (sql/_36_guava/cbrd_26711, cbrd_26722, shell/_40_guava/cbrd_28244, medium 6165d.sql) and in the PR corpus of cubrid-pr-create (5850.md, 6141.md, 6241.md), and no step compared a written hint with the grammar or looked for it in the rewritten query.
- Source: the user, to the orchestrator session ("이런 지적을 도대체 우린 왜 받는거야? ... 자기 개선시켜"); origin traced with `git log -S` on csql_grammar.y and GitHub code search

### P23 — shell-rules said csql stops at the first error in every mode
- Case (2026-12-21, CUBRID/cubrid-testcases-private-ex#6011 / CBRD-27593 review, work session cbrd-27593): the review's negative-control copy (case 2 FOR UPDATE written `for updat`, CTP run shell-20261221T073955Z-48038 on develop a06e9f5af5 optdebug, CS mode) printed the `show trace`, `select sleep(10)` and `rollback` results of session 1's heredoc after the syntax error, while rule 21 said csql without `-e` exits at the first error. `csql_launcher.c` sets `single_line_execution = true` by default, and `csql.c` sends non-interactive input to one whole-stream `csql_execute_statements (FILE_INPUT …)` only when single-line execution is off. An SA probe on the same install (libcubrid `ce4843e7`), one syntax error and one duplicate-key insert per input: heredoc and `-i` ran the statements after both errors with exit code 0; `--no-single-line` (heredoc or `-i`) and `-c` stopped at the first failure with exit code 1, a syntax error running none of the statements; `-c -e` went on after the duplicate key but ran nothing after the syntax error; `-i -e` went on. Probe and output (two runs, same result): `.claude/review/PR-6011/evidence/csql-error-continue-probe.sh`, `.txt`.
- Source: review session judgment, fixed at the orchestrator's request (cubrid-orchestrate P47)

## The bot branch (Step 5)

### P6 — push to `tc/pr-<N>` only after the bot's chore commit
- Case (2026-10-07, #8120): the bot creates the branch by API and pushes its chore commit about a minute later with `--force-with-lease`; a TC commit pushed as soon as `git ls-remote` saw the branch made the bot's push fail ("stale info"), the private-ex job failed and no draft TC PR appeared. Recovery: `gh run rerun --failed` skips creation and creates the draft PR (#4334).
- Case (2026-10-12, #8138): closing the engine PR made "TC Branch Finalize" close both TC PRs and delete both branches; reopening recreated them from the current develop (#3699 → #3733, #4376 → #4402) without the TC commits.
- Case (2026-10-26, #8274): the private-ex job's `git clone` ran past the 10-min job limit ("TC Branch Sync Failed"); `gh run rerun --failed` then failed with "No commits between develop and tc/pr-<N>" until the TC commits were pushed first.
- Case (2026-12-14, CUBRIDQA-1742): the bot opens TC PRs ready, without `Draft:` in the title, so the rule names the TC PR, not the draft.
- Case (2026-12-22, private-ex#6037 review): since CUBRID/cubrid#8598 (12-09) a reopen restores the TC PR and its branch; private-ex#5613 came back with its 2 changed files when #9072 was reopened. The 10-12 case is the old behavior.
- Source: memory:tc-pr-branch-is-bot-created-upstream

### P14 — the PR body lists every file and every changed answer line
- Case (2026-12-07, CBRD-28345, caught by the QA review in JIRA comment 4780453): after the body of cubrid-testcases#4605 was written, later review commits added cbrd_28345_review_fixes.sql (header without Coverage:) and more answers; at merge the body still said 3 case files and 77 + 4 answers grouped by category, while the squash diff held 4 case files, 78 .answer, 4 .answer_cci and 12 changed cbrd_27515 cases. private-ex#5313 grouped 20 existing shell TCs as one line and did not say that cbrd_26719 verdict 5 left with the SPLIT path, nor that cbrd_26311_degree, cbrd_27772, cbrd_26305 and cbrd_25717_parallel_degree changed what they judge. The follow-up appended dated per-file tables to both merged PRs (hunks of `git diff -U0 <squash parent> <merge>` mapped to the nearest case label) and opened #4780 / private-ex#5512 for the header and the missing checks.

## Readers and probes (Steps 2-3)

### P21 — the bot merges `tc/pr-<N>` as it stands, deletions included
- Case (2026-12-14, CUBRIDQA-1742, CUBRID/cubrid#9130): TC Pin squash-merges the TC PR right after the engine PR and deletes the branch; TC develop's ruleset refuses a person's merge of a `tc/pr-*` TC PR ("Do not merge by hand"), TC Pin reopens one a person closed, and Finalize deletes `tc/pr-<N>` when the engine PR is closed. QA: "TC 변경을 빼려면 revert commit push — tc/pr-N 에서 지운 파일은 TC develop 에서도 지워짐."
- Source: QA notice of 2026-12-14 and the orchestrator's spec for this revision
### P8 — a reader's suspected defect is run before it is listed
- Case (2026-11-27, CBRD-28426 / engine PR #8782): the optimizer reader marked five rows [RISK] from reading alone; three reproduced on the fix build (client abort in `pt_ordbynum_to_key_limit_multiple_ranges`, 3 of 5 rows under multi range optimization, client abort `where_pred == NULL` for an ON function term handed to a covering nested-loop inner). The whole sql suite had passed on that build, and an external review's same finding had been closed as "not reproduced" after 9 shapes that all took an index join. Fixed as b85b284047, pinned by sql Cases 5 and 6.

### P9 — a two-session scenario comes from a probe on the pre build
- Case (2026-11-27, CBRD-28426): the issue's repro 5 (60 keys added to the left leaf) gave 3 leaves on develop 435b0b7, so the writer never needed the leaf the reader held and the pre build passed; the 300-key repro (2 leaves) failed on pre as intended. The first CTP run waited 60 s twice for `SLEEP (8)` while tranlist printed `select sleep (8)   from db_root`, and scenarios 3 and 4 were NOK on the fix build.
- Case (2026-11-27, CBRD-28426 round 3): the group by skip scenario was written from a probe query that ended in `order by o.a limit 3`, and the case dropped that tail: without a LIMIT the plan hashes the groups, the stored function runs after the scan, and the scenario passed on the pre build too (the fix runs gave NOK only through the plan check, `skip GROUP BY` missing). A probe of five variants showed the LIMIT is what selects the plan; the case kept `limit 10` and the plan line as a check. A query copied from a probe keeps every clause the probe had until a run shows which ones the plan depends on.

### P10 — a latch-timeout check runs on release builds only
- Case (reason): A debug server aborts at the latch timeout, and gha-ci tests the optdebug build.
- Case (2026-12-01, CBRD-28426 shell `cbrd_28426` scenario 10, a split undone because the scan holds the next leaf): four runs to get it right. On optdebug the server aborted in `pgbuf_timed_sleep` at the INSERT's latch timeout and every later scenario was NOK; the server log held 2 lines of -836 where the pid check expected 1; under CTP load the INSERT ended with the 35 s scan (ahead 0 s) until the scan was lengthened to 70 s (`sleep (2)` per key, ahead 47 s); and the INSERT's message in CTP was "has been unilaterally aborted by the system", not the timeout text a hand run printed. Final: release 11/11, pre (develop release) NOK on scenario 10, optdebug 11/11 with scenario 10 written OK unrun, so CI does not exercise it.

## Holding a TC (Step 4)

### P12 — a held TC keeps its records in the ticket
- Case (2026-12-05, CBRD-27041): the ticket held on 2026-10-08 pointed to `.git_ignored_dir/scratch/tc-author/CBRD-27041/` for handoff.md, judge.md (R1..R59), results.md, tc-pr-body.md and jira-comment.txt; the directory and the shared pre/post installs were gone when the ticket resumed, so the coverage exclusions of the October code reading were lost and both installs were rebuilt.

## CI (After the PR)

### P7 — a shell-only TC fix reruns, it does not rerun the suite
- Case (2026-10-26, private-ex#4511 / CI-only PR #8272): a shapes-only fix was followed by a second full `/run shell`; the user: "다음부턴 shell 만 수정할경우 run rerun 으로 실행하면 그 건만 최신으로 수행되니 그렇게 해."
- Source: memory:ci-shell-fix-use-run-rerun

## JIRA (Step 7)

### P11 — a no-TC comment mentions the QA contact
- Case (2026-12-04, CBRD-27738): the no-TC decision (a race that load decides) was already in a CBRD-27737 comment and in engine PR #8274, so no comment was planned for CBRD-27738; the user: "TC가 필요없을경우엔 JIRA에 댓글로 권호일 님을 멘션해서 필요없는 사유를 남겨야해". Posted on CBRD-27738 with the mention.

### P17 — a merged-mode TC PR got a team member picked by load
- Case (2026-12-09): the user, to the orchestrator session: "그 pr을 draft->open으로 바꿀때, 앞으로 반드시 shparkcubrid 를 리뷰어로 지정하게끔 바꿔줘. 그럼 그 사람이 리뷰어를 지정하고 본인은 빠질거야. 아님 본인이 리뷰할수도있고. 이건 tc pr 전부 포함이야." Until then a green engine PR was made ready with no reviewer request (PR 9053 had only the author's pick beyondykk9), TC PRs were made ready at merge with none, and a merged-mode TC PR got one team member picked by participation and load.
- Source: the user, to the orchestrator session

### P18 — sql_by_cci cored ccqt on every local build
- Case (2026-12-11, CBRD-27838, PR #9177): the CCI run of the new case cored ccqt before any case ran; a three-part bisect of the file cored in every part, a develop case (cbrd_25709) cored on the fix build and on a local develop build (caee1bdbc9), and passed on the develop archive build 48c8085da8. Both libcascci builds need the same libraries; the root cause was not traced.
- Source: CBRD-27838 work session

### P19 — a parallel plan needs a shell case with its own conf
- Case (reason): The threshold of a parallel heap scan (256 pages) is more than a CTP sql fixture holds at the default conf. A `PARALLEL_ENABLE` function that calls the server cannot be created, and a function without it in the select list keeps the scan parallel (row-by-row gather, the function on the leader).
- Case (2026-12-07, CBRD-28684 probe on develop 7ccb5bc867 optdebug): a sql-only recipe at the default conf ran serially; a non-PARALLEL_ENABLE function in the select list still ran with a parallel scan whose `_db_serial` inner ran in the worker and the function on the leader.
- Source: memory:px-stored-function-and-parallel-threshold (term in GLOSSARY: 병렬 실행과 저장 함수)

### P20 — a shell case reaches engine state with fault injection, gdb only where none reaches, and keeps to its own directory
- Case (reason): The image's gdb 8.2 fails inferior calls on the CI hosts. Each shard's entrypoint deletes every other case's `cases/` directory, so a path into another TC passes here and fails in CI. `cbrd_28061` shows the text for a release build; `cbrd_27194` lines 53-57 write OK with no scenario run.
- Case (2026-12-09, CUBRIDQA-1505 census, comment 4780816): private-ex #5468 `cbrd_27626.sh:61` borrowed cbrd_27093's static strace through `../../../` (alone: NOK, no strace); gdb inferior calls failed in CI (gdb 8.2 XSTATE size against AMX hosts), `cbrd_27139` in 126 and `cbrd_27494` in 60 failed lists.
- Case (2026-12-15, private-ex #5842 review 6349835764, user; superseded 2026-12-21, below): QA's rulebook bans ptrace tools and the user confirmed the ban with fault injection as the only way to an internal state or a timing; gha-ci run 49492452648 still ran gdb (cbrd_27194) and strace `-p` (cbrd_27093) in the CI pod, so the ban rests on the image and the hosts, not on the pod refusing ptrace, and cbrd_27547 attaches gdb through vgdb (image package valgrind-gdb, CUBRIDQA-1674).
- Case (2026-12-17, private-ex #5842 r3 reply 4957521217 to ssihil 4957357878): the facts carry the ban only for strace/ltrace (not in the image), gdb inferior calls (CI hosts), a `write_ok` when gdb cannot run, and attaching (`gdb -p`, pstack) while VM daily's `ptrace_scope` is unknown (scope 1 limits PTRACE_ATTACH only, `gdb --args` still runs); gdb launching a program for breakpoints and memory writes rests on the fault-injection-only stance alone, and gdb reading a core file (`cbrd_27406`) attaches nothing. Of develop `88956dabe`'s 15 gdb TCs, 14 write NOK without gdb, and `cbrd_27494` (inferior calls removed, back since #5593) failed case 6 "gdb did not finish" in 8 of 648 gha-ci shell runs 12-10..12-17, cause not in the artifacts (no gdb log kept).
- Case (2026-12-21, private-ex #5842 r4 at `90bf468114`, user): QA's rulebook took ssihil's four gdb rules into :74. QA's results DB `qaresu` showed `cbrd_27494`, which attaches `gdb -p` to cub_master (a process gdb did not start) and aborts NOK when it cannot, OK in 30 of 30 VM daily shell and shell_debug runs on 17 machines from 12-03 to 12-19, and the four pstack TCs OK, so VM daily allows attach; fault injection has no code at `log_commit_local ()` (`cbrd_28303`) or in the window of #5870 cases 7-12. The user replaced the 12-15 total ban with the conditional gdb rule above. Our replies 4999103610 and 4999103862 ask the rulebook to keep the release-build sentence apart from gdb (`cbrd_28061`) and to treat pstack/gstack/gcore as `gdb -p`; this rule is re-synced with the rulebook's final :74 text when #5842 merges.
- Case (2026-12-22, private-ex #5842 merged 01:46Z; #5870 r3 review 6451936103): the rulebook's final `writing-rules.md:74` says fault injection "when it can make the same state", else a debugger that calls no function, and a TC of the first kind writes what it checks on release; this rule follows it. Our #5870 r1 said no code reaches cases 7-12, read from the window's own function; `log_rollback ()` stops at 200001 inside the `file_destroy ()` its undo calls (run on optdebug). gdb stayed right there, because 200001 does not show the thread's `wait_msecs_override` and a release build has no code.
- Source: memory:cubridqa1505-shell-debug-tools-state

### P24 — write the squash body of a bot TC PR
- Case (reason): Without the text, the bot joins every commit message of the branch, the TEMP exclusions and their reverts included, into the history of TC develop.
- Case (2026-12-22, private-ex#6037 review): the rulebook (`shell/AGENTS.md:40`) asks for this text and none of our skills did; #6021 has it filled in, #5988 merged with its joined commit messages.

### P25 — a traced EXECUTE prints the plan the case before it left
- Case (reason): An execution of a prepared statement sets no query plan.
- Case (2026-12-23, cubrid-testcases#5306): `cbrd_29198_cte` Case 7 passed alone and failed after `cbrd_28837`, whose last traced SELECT has no `show trace`: the first `execute` printed that query's 14 plan lines. A `select count(*)` with its `show trace` before the `prepare` fixed it (CTP with cbrd_28837 in front: 3 of 3 OK).

### P26 — a repaired shell case is run to its last check
- Case (reason): Under `;plan detail`, the `expression programs:` block prints a bare `SCAN (table: <t>)` line before the statistics.
- Case (2026-12-23, private-ex#6080, `cbrd_29127` after CUBRID/cubrid#8630): CI and the reviewers saw check 1 only (`(batch: no` is now `(batch skipped: `); with check 1 repaired, checks 3 and 4 failed with `readrows none`, because `readrows_of` read the plan block's SCAN line. Both repaired: 9 checks OK in 3 of 3 runs.

### P27 — the stand-in runner had no ha_mode, CTP has it

- Case (2026-12-28, PR 9541, cubrid-testcases#5453): Case 12 of `cbrd_29394.sql` had two unique violations and one valid shift of unique values. The answer came from a JDBC runner on a server with `ha_mode` off. CI run 52265741419 gave -975 (`ER_REPL_MULTI_UPDATE_UNIQUE_VIOLATION`, `btree.c`) for -670 two times, and the valid shift failed. Develop gives the same errors with that setting. The case now fails its UPDATEs with a trigger, and passes in CTP with `ha_mode` on and off (`CONF=` with `ha_mode=off`).

## SQL rules: the cases

The rules are in `references/sql-pitfalls.md`. In these lines, "post" is the fix build.

### sql Rule 1: The server runs the shape the case claims (positive control)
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

### sql Rule 2: The data must change the output when the path is wrong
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

### sql Rule 3: Stay far from every threshold, estimate and placement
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

### sql Rule 4: The three points give the same answer, or the file says which point cannot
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

### sql Rule 5: Coverage comes from the code, and new code always has a case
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

### sql Rule 6: The session leaves as it came
- 2026-10-06: trace left on in `cbrd_24876` made `cbrd_27485` print a foreign plan.
- 2026-09-26: 7 leaked session variables pushed a later case over the 20-variable limit (-1071).
- cbrd_27509 (2026-09-30): a traced query without `recompile` printed a plan left by an earlier case.

### sql Rule 7: CTP reads the file its own way
- `--@queryplan` prints the main plan of a hierarchical query only: the "Plan for single table
  hierarchical iterations" that `csql` `;plan detail` shows is not in the CTP output (CBRD-28032,
  2026-11-25: a CONNECT BY case added to pin the iteration plan printed the START WITH scan alone and
  was dropped; such a plan is a probe in the PR body).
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

## Shell rules: the cases

The rules are in `references/shell-rules.md`.

### shell builds (where we differ from the rulebook)
- A reviewer who asks for release
  on a count or ratio TC gets one develop release row (the gha archive's `release/` beside `debug/`):
  CBRD-27041 (2026-12-05, private-ex #5486) — optdebug counts each page fix 4 times (744 trace fetch
  for 185 pages, release 186), so absolute counts differ by build type while ratios do not.
  A race TC whose pre NOK rests partly on a debug assert gets release pre and fix rows on request, and
  the check-removed copies run on release pre too, so the body says which checks separate on release:
  CBRD-28243 (2026-12-07, soheejung-cs on private-ex #5510) — release pre passed check 4 (the hash list
  scan jump asserts only on optdebug) and went NOK by the hangs of checks 2 and 5; release fix OK 3/3.

### shell facts (how CTP runs the script)
- 2026-09-30: a helper that assigned `result_file` redirected every later verdict into a log the case then deleted — 7 checks, 1 line, reported OK.
- 2026-09-23: a result line written in two commands got a `+ echo` trace line between them (`19200+ echo`).

### shell rule 4
- CBRD-28243 (2026-12-07, caught by soheejung-cs on private-ex #5510): the serial block set
  `max_hash_list_scan_size=16K` for check 4's query and ran check 5's query after it, so the serial and
  parallel runs of check 5 had different settings → check 5's serial query moved above the `set`.

### shell rule 5
- CBRD-27041 (2026-12-05, caught by soheejung-cs on private-ex #5486): wrote a join whose outer filter
  `a.grp = 0` matched no row, so the inner scan never ran → pre NOK, fix OK, dev OK at ratio 1.0, but on
  develop the filter went to the page batch (`batch pages: 185 (row path: 0)`), which fixes its pages
  itself and never reaches the page copy; both proof builds predated the batch (#8196) → the filter moved
  to the inner table (`where o.k = 0`), check 1 asserts no `batch pages` on the outer scan line, the
  checks subtract the inner scan's traced fetch (the fix point has no MEMOIZE, so t_one ran once per
  outer row), and develop with `copy_to_local_cache` forced off went NOK on the new checks while the old
  case stayed OK.

### shell rule 6
- CBRD-27299 (2026-12-07, caught by the review of private-ex #5538): func_stats (private-ex #4362,
  2026-10-13) counted `f_jp(b) > 65000` as 536 rows (it keeps b = 65000 too: 537) and measured 537
  calls for 536 rows on a build that still had the CBRD-27510 leader re-evaluation (removed by
  CBRD-27624 the next day), so Cases 2 and 5 judged "at least" the oracle; develop d4aef363ca gives
  536/536 and 66073/66073 = rows exactly, and the range passed the re-evaluation's 537 → count the rows
  with `count(*)` in the same run, and a count off the data's oracle is a defect to name, not a range.

### shell rule 8
- CBRD-27215 (2026-10-15, caught by the first CTP run): wrote `write_ok "(? + 1) * n on every
  execution"` → the `*` expanded into the case directory listing in every `.result` line → words only.

### shell rule 9
- cbrd_26123 (2026-10-07): an unescaped `0.00` matched pid 40000.

### shell rule 10
- CBRD-27604 (2026-10-14): the user dropped the statdump-during-a-statement checks (three ~1-minute statements took the case from 18 s to 2-3.5 min) and put the behavior in the JIRA spec instead.
- `cubrid` (and CTP's wrapper) only wait for their cub_admin child, so a signal to their pid never reaches it, while `timeout` passes it to its whole process group.

### shell rule 12
- CBRD-27645 (TC review, 2026-10-16): a bare `grep "${dbname}"` also matched a database whose name starts with `${dbname}` (db27645 and the companion case's db27645iv); the snapshot held two pids, and when the other case stopped its server the check reported a restart that never happened.
- CBRD-27604 (user, 2026-10-12): where a CI machine drops its cores is unknown, and a directory named `core` matched by `-name "core"` without `-type f` counts itself. cbrd_27599 carried that form and was fixed on tc/pr-8137; the merged cbrd_27484 keeps it, a fix PR for a merged TC was closed by the user. The find is the set that CTP's `do_check_more_errors` (shell/init_path/shell_utils.sh) searches.
- CBRD-26965 (2026-12-04, caught by the fix x3 run): the case kept its core lists in `cores_before.log` /
  `cores_now.log` in the case directory → `-name "core*"` matched them, check 3 counted one new core on
  fix and dev, and CTP itself reported "found core file" → no file the case writes starts with `core`
  (`found_before.log`).
- CBRD-28243 (2026-12-07, caught by the QA review in JIRA comment 4780455): the crash check counted new
  cores and left them → the closing `cubrid deletedb` would report the same crash again → the check takes
  the new names with `comm -13` over the sorted finds before and after, and removes them after its verdict.

### shell rule 15
- CBRD-28243 (2026-12-07, caught by soheejung-cs on private-ex #5510): check 5 judged the long tuples
  the parallel workers assemble by `sum(length(c2.big))` → it adds
  `sum((select count(*) from dl_long d where d.id = c2.i and d.big = c2.big))`, 400 on every build.

### shell rule 17
- CBRD-27299: an aggregate argument is evaluated once more on both paths (domain resolution: 537 calls for 536 rows), and a declared select-list function under a mergeable-list gather reports one more call in parallel than serially.

### shell rule 19
- cbrd_29477 (2026-12-28, caught by the run on pre): the value was `REPEAT('x', 2000)`, so the input of the sort was 13 MB and not
  192 MB, and pre and fix gave the same lines → 63 different MD5 texts in one value; read `page:` in the trace before a size counts.
- cbrd_27772 (CBRD-28345, 2026-12-01, caught by the CTP run): failed at 640 temp pages on a fresh probe DB and ran to the end in CTP, where an UPDATE + ROLLBACK earlier in the case had grown the heap, the hash build took 64 partitions instead of 16, and every spilled partition fit the 4-page memory buffer of its temp file (no temp page at all) → the join got two key columns, and the probe-side failure became an outer join (no runtime filter), so each partition passes the buffer at 16 and at 64 partitions.

### shell rule 20
- CBRD-27604 (2026-10-14, caught by Codex on private-ex #4399): check 5 read only the statdump delta
  around 4 untraced scans → a csql timeout without an ERROR line would have passed → the 4 scans must
  print 200000.
- CBRD-28243 (2026-12-07, caught by the QA review in JIRA comment 4780455): check 1 repeated the run, oracle
  and worker steps of `check_parallel_query` inline → the helper takes the expected values and an optional
  trace token, and check 1 calls it too.
- CBRD-28243 (2026-12-07, caught by soheejung-cs on private-ex #5510): checks 2 and 5 judged the rows and
  the outer scan's workers only → a later plan that turned the self join into a hash join, which reads its
  input with the READ latch also before the fix, would still pass → `check_parallel_query` requires 0
  `hash_probe` lines, and a `USE_HASH` copy of check 2 goes NOK on the fix build.
- CBRD-28345 (2026-12-07, caught by soheejung-cs on private-ex #5512): checks 2 and 3 judged
  `data_page_dirties` 0 and `query_lscans` 0 only, which a plan with no hash join gives too → the same
  session sets trace on and prints `show trace` after `show exec statistics all` (SHOW TRACE restarts the
  statistics), and the checks require 1 and 2 `HASH BUILD #N (..., method: memory)` lines (fix 1/2 with
  dirties still 0, pre 0).

### shell rule 23
- cbrd_27604 (user, 2026-10-12) dropped "trace time ≤ wall × 1.1 + 100 ms and ≥ (wall − 300 ms) / 2, wall from the same session's SYS_DATETIME difference so csql start-up is excluded", written to catch CBRD-26512's 3–4x over-report. CI machines swing between idle and heavily loaded, so such a bound is flaky however wide it looks.

### shell rule 26
- CBRD-28243 (2026-12-07, caught by shparkcubrid on private-ex #5391, left unapplied at the merge, then by
  the QA review): the serial-run check wrote `write_nok serial.log` → `cat serial.log`, then the counts
  in the message.
- CBRD-28243 (2026-12-07, caught by soheejung-cs on private-ex #5510): the load check aborted with
  "dataset not loaded" → `cat load.log`, and the message carries the oracle line count of each table.
  

## Judge, verify and PR: the cases

The rules are in `references/judge.md`, `references/verify.md` and `references/pr-and-jira.md`.

- CUBRIDQA-1488: a TC was written from the name of an attachment that nobody had opened.
- CUBRIDQA-1486: QA sent two PRs back because the directory followed the version, not the issue type.
- CBRD-27181 (user, 2026-10-08): the LIKE fast path is an "improvement", but its function compares strings: R5, not R4. Its TC followed the attached test plan and missed the limits of its own code (depth 256/257, memchr candidate retry, escape forms). Since then §4 reads every diff ("작든 크든 그걸로 해야되는데").
- CBRD-27293: pre was NOK in 2 of 3 CTP runs (backup checkpoint flush wait against the shutdown wakeup). The user: "확정적으로 재현하는 tc가 아니라면 굳이 추가해야하나". It was judged while ptrace tools were banned (2026-12-15); the ban was replaced on 2026-12-21.
- 2026-09-19/20: release builds hid asserts and gave four wrong diagnoses.
- CBRD-27327 (2026-10-08): the flat `_26_2h` directory held a case of a later fix, which cored the pre build and poisoned this case.
- CBRD-26930 (2026-10-08): the optdebug build files of dab6cf7c3 applied cleanly on trees of 2026-06-25.
- CBRD-27299: after an abort on pre, the subquery file summed `t_mid` of the hash-join file.
- CBRD-27041 (user, 2026-10-08): a page-copy scan reads old values of rows that its own statement changed later on the same page. The answer of the user is the default of verify.md §6b.
- CBRD-26722 (2026-10-09): SELECT ... FOR UPDATE under a parallel index scan took no row locks. The PR opened without that shape; the user filed CBRD-27593 with a Regress link.
- CBRD-26799: a CHAR-padded design ran serial on develop, and CTP still said OK.
- CBRD-27184: a core stopped the shard and lost every probe shape after it.
- CBRD-27177: the permission prompt refused an `rm -rf` that was built from a variable.
- PR 8120 (2026-10-07): a push before the bot's chore commit rejected the bot's push, and no TC PR was made.
- cubrid-testcases#3590 (2026-09-28): the GitHub Android app cut paragraphs with inline code.
- cubrid-testcases#3690 (user, 2026-10-11): titled paragraphs full of working words read as machine prose and were written again.
- cubrid-testcases#3686: a 504 from the review POST had still created the review.
