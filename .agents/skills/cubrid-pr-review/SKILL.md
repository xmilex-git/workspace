---
name: cubrid-pr-review
description: "Review a CUBRID pull request together with its JIRA ticket and its two TC PRs, and write a code review report. Use this when the user shares a CUBRID GitHub PR link or asks to review CUBRID code changes."
argument-hint: "<pr-url>"
allowed-tools: Bash(gh *), Bash(git *), Bash(jq *), Bash(scripts/*), Bash(cubrid-jira *), Bash(curl *), Bash(tools/code-index/*), Bash(tools/tla/*), Bash(just tla-*), Read, Write, Edit, Glob, Grep, Skill, Workflow, mcp__plugin_oh-my-claudecode_t__lsp_diagnostics, mcp__plugin_oh-my-claudecode_t__lsp_diagnostics_directory, mcp__plugin_oh-my-claudecode_t__lsp_hover, mcp__plugin_oh-my-claudecode_t__lsp_document_symbols
---

# CUBRID PR Reviewer

Review one unit and write a short Korean report. The unit is:

- the engine PR (diff and description),
- its JIRA ticket (body, linked issues, attachments `design.md` / `test.md` / `test_result.md`),
- its two **TC PRs** (`tc/pr-<N>` in `CUBRID/cubrid-testcases` and `CUBRID/cubrid-testcases-private-ex`).

The report gives four verdicts: findings, JIRA -> engine PR approval, TC approval, and TLA+ verification. Look for wrong results, memory errors and concurrency errors first.

A pasted CUBRID PR link starts this skill, also with no other words. With no URL, ask the user for one.

`(P<n>)` names the case in `PITFALLS.md` that paid for a rule. For a new lesson, write the rule here and the case there, in one commit.

## Terms

- **TC PR**: the testcase PR that a bot opens for engine PR N, on branch `tc/pr-N` cut from the testcases develop. `cubrid-testcases` holds public sql/medium, `cubrid-testcases-private-ex` holds shell. A branch can exist with no PR, or with an empty draft.
- **merge-base**: the develop commit that the PR branch forked from. The PR's CI tests the head as it is against `tc/pr-N`, not a merge with develop.
- **build type**: `optdebug` (asserts on, the "debug" slot of gha-ci) or `release` (asserts compiled out). An A/B compares one build type only.
- **fail-before / pass-after**: the same case is NOK on the merge-base build and OK on the head build, each on a fresh server.
- **skew**: the engine base and the `tc/pr-N` tip come from different develop commits. It fails cases that the PR does not touch.
- **flake**: a case that also fails on unrelated PRs or develop runs. It gets `/run rerun <run id>`, not a finding.
- **review event**: Approve / Comment / Request changes, one for each PR.
- **pre-existing**: a defect that develop shows on the equivalent plan. It is out of scope unless the PR adds a new way into it.

## Output Format

Write two files in `.claude/review/PR-<NUMBER>/` of the repo root:

- `PR-<NUMBER>-report.md`: the analysis. It is **local-only**. Never post it to GitHub.
- `PR-<NUMBER>-comments.md`: the post-ready comments, written after the self-grill (Step 6). Only this file is posted.

### Language and Characters

- Write `##` and `###` headers in English, except the Korean headers in `report-template.md`. Write body text and table cells in Korean.
- Keep code, function names and file paths as they are.
- Use ASCII only for symbols: `->`, `<-`, `[x]`, `[ ]`, `*`, `-`. Do not use emoji, arrows, check marks, stars or other special symbols.

### Length Budget

- **80 lines** at most from the title through `## Findings`; 200 lines for a large multi-module PR. The whole report stays under 200 lines.
- When the report is over 80 lines, drop weak findings, shorten code excerpts and join adjacent items. Go over 96 lines only with 5 or more Blocking findings.

### Template and Summary

`report-template.md` holds the section skeleton. `example-report.md` shows a finished report of about 40 lines; copy its shape, not its text.

- Every report has the `> **TL;DR**` blockquote and `## Summary`, also for a comment or typo PR. A reader must learn in 20 seconds whether the PR can ship.
- Put one label in parentheses after `**TL;DR**`: `Blocking`, `Non-blocking` or `작성자 확인 필요`. Then give the main point in 1-3 plain Korean sentences.
- Give each Summary bullet one line. Do not repeat a sentence of the TL;DR or of Findings.

### Findings Rules

- When there is no finding, write one line: `없음`. Do not write filler.
- Write one sentence for each finding: `파일:라인 + 한 문장 설명 + 근거 코드/진단`. Quote 1-5 lines of code.
- Give each finding evidence: a code snippet (file:line) or an LSP/clangd diagnostic. Do not write "might be wrong".
- Step 4 lists what to drop.

### Approval Criteria

Each verdict gets its own table.

**JIRA -> Engine PR.** The PR meets its ticket when all three hold:

1. The JIRA Expected Result holds under the JIRA repro conditions. Cite the evidence: the PR's verification table, `test_result.md`, CI, or a run of Step 3c.
2. Every change in `design.md` is implemented, or the PR states why it departs.
3. Every open item (`미정`) in `design.md` is resolved, or the PR states why it stays open.

Write one row for each Expected Result, design change and open item: `| 항목 | PR 상태 | 판정 |`. 판정 is `충족`, `부분` (name the finding) or `미충족`. Name every linked issue that describes the same defect, and say whether this PR resolves it. Without a JIRA ticket, omit the section.

**TC.** The scenarios are the rows of the PR's verification table plus the scenarios in JIRA `test.md`. A scenario passes when JIRA `test.md` or a TC PR (body or changed file) contains it. Write one row for each: `| 시나리오 | 근거 | 판정 |`. Then read the changed files of each TC PR and check that:

- every changed case has a matching answer,
- header comments contain no `;` (CTP splits statements on it),
- the pass/fail claims of the PR body match the evidence.

A TC PR with no change needs no review when every scenario passes elsewhere.

### Plain Language (report)

The reader is the PR author, short of time and possibly a new hire. A junior C/C++ engineer must be able to act after one read.

- Write one idea in each sentence, in short declarative Korean. Put further detail in the code excerpt.
- Give the defect, then the cause, then the consequence that the user sees. Example: "에러 경로에서 `pgbuf_unfix` 누락 -> 페이지 핀이 영구히 잠긴 채 남아 다른 트랜잭션이 해당 페이지를 잡을 수 없음". Split it by `debug 빌드 / release 빌드` when the builds differ.
- Follow the PR #8096 tone (`cubrid-pr-create/tone_guide.md`, "사람처럼 읽히는 이유"):
  - The subject is the thing that acts (스레드, vacuum, 호출자).
  - The verb shows the action (쥐다, 놓다, 잠들다, 건너뛰다; not 수행·처리·보장).
  - Every number carries its default, unit, build or row count.
- Use a hedge only where the fact is probabilistic. Do not write filler ("~인 것 같습니다", "혹시", "전반적으로", "본 리뷰에서는"), evaluative words (효과적으로, 안정적으로, 핵심) or label prefixes (문제:, 원인:).
- When a finding depends on a few lines of code, paste those lines (1-5).
- Keep code identifiers in English inside backticks.
- At the first use of a CUBRID-internal term, add a gloss of one clause: "`pgbuf_unfix` (페이지 버퍼 핀 해제)", "`SERVER_MODE` (서버 프로세스 빌드 모드)". Examples are `OOS`, `pgbuf_*`, `recdes`, `OR_VAR_*`, "6곳 룰", build modes and latch protocols. Do not gloss `malloc`, `mutex` or `assert`.

`voice-guide.md` governs the voice of the comments; this section governs the report. Do not mix them.

## Execution Steps

**Runs come last** (`cubrid-engine-dev`, ADR 0111). Do Steps 1 to 5, the self-grill and the comments of Step 6 by reading and thought experiments. Build, run and check nothing in them; evidence that exists (CI, attachments) is permitted. Write each thing that a run must show into the report section `전제와 확인 방법`. Immediately before the post, do the runs of Step 2b, 3c and 3d in one final check. Correct the report, the verdicts and the comments by their results, delete that section, and post.

### Step 1: Setup

```bash
scripts/check-prereqs.sh "$PR_URL"
```

The script prints JSON with `owner`, `repo`, `number`, `head_sha`, `base_ref`, `title`, `body`, `author`, `state`, `draft`. When it exits non-zero, show its message and stop. When the PR is not open or is a draft, warn the user once and ask whether to continue.

### Step 2: Gather Context (parallel)

Put downloads and scratch files under `.git_ignored_dir/scratch/pr<NUMBER>/`.

1. **PR diff:** `gh pr diff <NUMBER> -R <OWNER>/<REPO>`. When it is empty or fails, show the error and stop.
2. **Existing comments.** Always use `--paginate`; without it, comments after page 1 are lost (P35):
   ```bash
   gh api --paginate "repos/<OWNER>/<REPO>/pulls/<NUMBER>/comments" --jq '.[] | {id, user: .user.login, path, line: .original_line, in_reply_to_id, body}'
   gh api --paginate "repos/<OWNER>/<REPO>/issues/<NUMBER>/comments" --jq '.[] | {id, user: .user.login, body}'
   ```
3. **JIRA** (when the title contains `CBRD-XXXXX`): invoke `/jira CBRD-XXXXX` for the body and links. Get the attachments with `cubrid-jira attachment CBRD-XXXXX --out .git_ignored_dir/scratch/pr<NUMBER>/jira-CBRD-XXXXX`. Do the same for each linked issue that can describe the same defect.
4. **TC PRs**, for each of the two TC repos:
   ```bash
   gh pr list -R <TC_REPO> --head tc/pr-<NUMBER> --state all --json number,title,state,isDraft,headRefOid,url
   gh pr view <TC_PR> -R <TC_REPO> --json body,files,commits,comments,reviews
   gh pr diff <TC_PR> -R <TC_REPO>
   ```
   With no PR, compare the branch: `gh api repos/<TC_REPO>/compare/develop...tc/pr-<NUMBER> --jq '{ahead_by, files: [.files[].filename]}'`. The "TC Merge Gate" bot comment on the engine PR also gives the state of each branch.
5. **CI evidence:** `gh pr checks <NUMBER> -R <OWNER>/<REPO>`. `runtime.md` tells where the per-case results are.
6. **Review knowledge:** read `reference.md`, `voice-guide.md`, and each CLAUDE.md / AGENTS.md in the directories above the changed files. When `reference.md` is missing, warn once and use only the categories of Step 3. When `voice-guide.md` is missing, use the Plain Language style for the comments and say so once.
7. **Develop drift.** Run `git log --oneline <merge-base>..origin/develop -- <changed dirs>` early in every review. When a commit there touches the same subsystem, also run the PR's TC dirs on the latest develop CI tarball. Do not comment on a NOK that comes from a TC branch older than the engine's develop base. When the drift touches a function that the PR calls, build the head merged into develop: a merge without a text conflict can fail to compile, and the CI of the PR does not see it. (P1, P77)
8. **TC-only PR.** Review it on local containerized CTP: `just ctp` against a develop CI tarball, optdebug and release as needed. Do not open a draft engine PR for CI and do not trigger gha-ci. Fetch the TC PR head again right before posting. (P2)

### Step 2b: Problem Verdict (문제 판정)

Before you read the diff, decide whether the JIRA issue describes a real problem. Use only the ticket and a develop build, so that the PR's framing does not lead you. Do this for every engine PR with a ticket, your own PR included. A PR that changes only TCs takes the verdict of its engine PR.

1. Run the ticket's repro on a develop build (the merge-base or the latest develop CI tarball). Reuse evidence that already shows it (CI, `test_result.md`, attachments).
2. Give one verdict:
   - **실제 문제**
   - **스펙상 문제 아님**: the ticket expects what the SQL standard or the CUBRID manual does not promise.
   - **현장에서 안 쓰는 형태**: it reproduces, but no real workload takes that path.
   - **재현 안 됨**
   - **스펙 밖이지만 다른 엔진은 함**
3. Before you give 스펙상 문제 아님 or 현장에서 안 쓰는 형태, run the expected behavior on PostgreSQL and Oracle Free (containers of this host). When one of them behaves as the ticket expects, the verdict is 스펙 밖이지만 다른 엔진은 함. Observed behavior can be cited anywhere; engine internals never.
4. Write the verdict, the repro run and the other engines' results in `## 문제 판정`.

What the verdict does to the review (P58):

| Verdict | The PR costs develop something | The PR costs develop nothing |
|---|---|---|
| 실제 문제 | judge the cost by P59 and P29 | - |
| 스펙상 문제 아님, 재현 안 됨 | **Blocking**: ask to drop the change | Non-blocking question |
| 현장에서 안 쓰는 형태 | Non-blocking question | Non-blocking question |
| 스펙 밖이지만 다른 엔진은 함 | your call: must CUBRID move there? (P60) | Non-blocking question |

- A cost is a slower shape, a statement that is now refused, an optimization that is turned off, or a changed error.
- The Blocking finding cites the SQL standard, the CUBRID manual, another engine's observed behavior, or the run.
- Settled: the row order of a result with no ORDER BY (GROUP BY output, parallel scan output) is not a problem.
- When no rule here settles a verdict or a develop-diff row, decide it yourself. Weigh what serves CUBRID and the developers who use and maintain the code. State the decision with its evidence in the report, and write it into this skill at once (rule here, case in `PITFALLS.md`). A later correction by the user replaces that rule. (P60)

### Step 3: Review

Read the **full functions** around each diff hunk and trace the call chains that matter. Look them up with `tools/code-index/code-index <worktree> body|callers|references <name>` on an engine worktree at `head_sha`. Each hit shows its libraries `{server,sa,cs}` and `#if` conditions. Read one suspicious function carefully instead of ten safe ones. Read broadly, report narrowly.

Check these categories (sub-checklists are in `reference.md`):

- **Logic**: wrong branch, missing error path, uninitialized read.
- **Memory**: allocator and free-and-init conventions, leaks on error paths.
- **Concurrency**: unprotected shared state, lock and latch order on all paths.
- **Architecture against JIRA**: the ticket's goal, build-mode guards (`SERVER_MODE`/`SA_MODE`/`CS_MODE`), updated callers.
- **develop 대비 달라지는 것**: list what the PR makes different from develop, in the table `| 형태 | develop | head | 문제 해결에 필요한가 |`. Include newly refused statements, execution turned serial, optimizations turned off, changed error codes, and neighbouring features that its callers reach. Run each row on both builds where you can. A row that the problem does not need is a finding. (P59)
- **Claims against code**: check every coverage claim of the PR description ("all paths", "every decision", "no effect on X"). A false claim is a finding.
- **Overflow and unchecked input**: only when the diff touches the SQL parser, broker protocol or CCI client interface.

While you read, fill the Approval Criteria tables. When `compile_commands.json` is available, run `lsp_diagnostics` on the changed files; skip it silently when LSP is not available. When a finding breaks a rule of `reference.md`, name the rule and give the file:line; do not repeat the rule body.

**Scope**
- Do not list a gap that the author names as out of scope, or a gap in another TC that nobody asked about. It gets no "후속 후보" or "사용자 판단" line and no question. (P56)
- Judge a log, page or file format change within one build only. Mixed versions (develop-written log on the head, older binary on a newer volume) are not a finding, a TLA+ claim or a comment. Do not propose a compatibility-level bump. (P55)

**Asserts, claims and shared state**
- For every new assert, name its call sites and the state at each. When the code cannot show the invariant, ask the author to drop the assert or narrow it to the branch where it holds. (P3)
- Say what develop does only after a run on a develop build. Use a discriminating row: its value matches only when the claimed mechanism is true. Answer a root-cause question with the code-level cause, the fix and the gate in one pass. (P9)
- A PR can set a flag on a shared mutable PT_NODE (such as an access spec), or remove an UNSET or defensive guard. Then check every secondary consumer of that node: CONNECT BY iterations, UPDATE/DELETE, re-planning. Compare EXPLAIN with SHOW TRACE for each. (P33)
- A PR can let only the holder that made a shared registration release it. Then look for an API branch that returns the resource without a registration (an "in use by others" return). If its caller keeps a holder that releases, that holder removes the registration of the PR's holder. The later release then touches a freed resource. (P48)
- A new field in the `regu_variable` / arith / `pred_expr` / domain stream must answer disk compatibility. The catalog stores the filter-index `pred_stream` and function-index `expr_stream` with the same `stx_*` codec. Only the XASL header and access-spec layouts are memory-only. (P6)
- A "should never happen" boundary must not reuse `ER_QPROC_INVALID_XASLNODE`: the client drops the xasl_id and recompiles silently. (P6)
- A PR can correct how a stored index key is read, and name the old indexes that need a REBUILD. Then make those indexes with a develop release
  build, open them with the head, and run `checkdb`, DML and REBUILD. Include the group that "needs no REBUILD", with keys above 255 bytes and
  many rows for each key: such a key has no offset table, so its length comes from the domains. (P85)

**Optimizer estimates**
- A PR can make an estimate helper return "unknown" for more inputs. Then follow each caller up to the place that uses the value, also in the
  cost functions. "Unknown" is safe for one caller and a wrong number for another. Run one query for each caller on both builds: compare the
  plan, its cost, the real count and the time. Measure on two table sizes, because the new plan can be slower on one and faster on the other. (P80)
- A PR can make an estimate reach 0. Then read how each caller tests it: `<= 0` often means "unknown", so a certain answer turns into no answer.
  Probe a share of 1 (the other side has the same or a larger NDV), a key with many NULLs, and two terms on one node. (P81)
- A decision can compare two estimates, and only one has a floor of 1 row. Then probe a join estimated at 1 row with a reducing join after it.
  Before you propose the missing floor, run it on the PR's own testcase: the other direction can depend on the gap. (P82)

**Parallel query (PX)**
- When a PR turns parallel execution off or narrows it to fix a wrong result, check two things before the verdict (P57):
  1. Does the engine already record the property that the PR infers (`QFILE_LIST_ID.sort_list`, a flag of the producer)? Then the gate must read the record.
  2. What does the gate cost? Measure wall time with and without it on the shapes that lose parallelism, beside the alternative that keeps it (an order-preserving gather).
- A thread inside a system operation, its own or one entered through PL re-entry, runs its query serially. This is settled. A worker-spawning path that skips the gate is a finding. A serial fallback caused only by another thread's system operation is the CBRD-27938 defect. (P4)
- The leader adopts a worker's error only after it waited for every worker, in its own thread (px_scan pattern: the worker moves the message into a holder, the leader swaps it in later). A swap from a worker into a running leader is a finding. (P5)
- A PR can route a new shape onto a result that the leader made once (a CTE, a shared view, an uncorrelated list). Then compare with develop on a parallel scan (`parallel workers: N>1`) whose predicate subquery a worker runs again. A `px_scan` worker runs a fresh XASL clone and gets only what `pre_execution_info` hands over; any other leader result reads as empty. (P31)
- A PR can change what an execution does after it gives up a shortcut (statistics, an index bound). Then run the fallback on a table that a parallel scan reads: workers add their part to a value that the leader already took. Compare the wrong runs with the runs that gave up on both builds, not with all runs. (P71)
- A PR can change which thread clears a block, or when (a flag, a new branch of the clear). Then end the statement while a job of that block
  still runs, on develop and on the head: an error in a sibling subquery that runs inline after `add_job ()`, and a cancel (SIGINT to csql).
  `exit_on_error` does not wait for the jobs of a `px_executor`; only `run_jobs ()` does. Count deaths by the pid of the server, because
  the master starts it again. (P76)
- A PR can add a wait or a stop to an error path. Then compare the error text that the client gets, on develop and on the head, not only the
  life of the server. Leave a job in the queue when the error comes: a thread that takes it can set `ER_INTERRUPTED` over the first error. (P77)
- A change that relies on a lock of the plan (a cache entry, a borrowed object, "the class is locked"): run each statement kind through JDBC
  with autocommit, one PreparedStatement, two times or more. Include a subquery in ON DUPLICATE KEY UPDATE and in the INSERT of a MERGE,
  and an object path (`SELECT h.r.x`): their classes are not in the lock list of the plan. Run the head without the guard too, to list
  the statements that need it. csql PREPARE/EXECUTE compiles again and takes the lock, so it hides the case. (P72)
- A PR can add a client step that walks the XASL tree after `parser_generate_xasl ()`. Then run it on a CTE with an always-false WHERE, whose
  `non_recursive_part` is NULL. Run it in both callers: with the plan cache, and without it (`do_select_internal ()`: a SELECT with
  `last_insert_id()` or `row_count()`, or `max_plan_cache_entries=-1`). The cached path ends such a query before the step. (P79)
- A change can keep an object under a lock while the statement calls a PL function (a cache entry, a borrowed expression). The function can
  abort the transaction: the server refuses its update (`read_only=yes`, an HA standby), and the locks go in the middle of the statement. (P73)
  - Run a nested loop that calls the function for each row, and hold the object over the call.
  - Run three functions: one that fails, one that catches the error, and one that catches it and then reads the same table again.
  - In the third, let another session change the table before that read. The lock is there again, so a check of the lock alone passes.
    `CUBRID_READ_ONLY=no csql --sysadm --write-on-standby` runs the DDL on a `read_only=yes` server.
  - In the TLA+ model, the lock is a variable that this abort clears, never a constant.

### Step 3b: Sanity Check (mandatory)

Scan the full diff yourself for these categories only. CI and `codestyle.sh` do not catch them. Use the "Comment & Convention Hygiene" section of `reference.md`.

1. **Stale file:line reference** in a new comment. Text: "`<file>:<line>` — 주석에 파일명+라인번호 참조 금지. 심볼 이름으로 교체 필요."
2. **Incomprehensible comment**: it makes sense only at write time ("added for the refactor"), or only with another file open.
3. **License header** missing in a new `.c`/`.h`/`.cpp`/`.hpp` file. This one is **Blocking (must fix)**; all others are **Non-blocking (should consider)**.
4. **Commented-out code**: `#if 0` or a large dead `/* ... */` block.
5. **`#include` order**: `config.h`, then system headers, then CUBRID headers.
6. **Magic number** other than 0, 1, -1, NULL.
7. **Prototype order** (P8):
   - The static prototype block of a `.c` file lists functions in definition order, grouped by topic with blank lines.
   - A new struct or typedef in a header goes into the header's structure section, never between prototypes.
   - Search the whole PR for the same pattern, so that one comment fixes every instance.

Put each hit (file:line + one sentence) into Findings. With no hit, write nothing.

### Step 3c: Runtime Verification

You can build CUBRID and run TCs without asking: the PR head, its merge-base, CI tarballs, the TC PRs' cases, a linked ticket's repro, and the CTP dirs that the PR claims to fix. Every CTP run is `just ctp` in containers.

**Read `runtime.md` before the first run.** It holds the recipes, artifact paths and cleanup (§1-4), and the rules for these cases:
- §3b: every repro of your own.
- §5: the PR adds or changes a TC, or the review is TC-only.
- §6: you propose a fix.
- §7: the PR is about performance, sort or merge, an encoding, or read-ahead.

Reuse evidence first. Then run only what it lacks:
- fail-before on the merge-base and pass-after on the head, each on a fresh server,
- a linked ticket's repro,
- a scenario that the PR claims and CI does not cover.

**Another author's CI is not a review item.** Use a finished gha-ci run as evidence. Do not wait for or watch a running or queued one. Post the review on what you read and ran, and name no CI result as a ground of the verdict. (P40)

**Severity and review event are yours to decide.** Do not ask the user. (P41)
- Blocking (Request changes), when one of these holds:
  - A reproducible case shows a wrong result, a crash or data loss.
  - It measurably breaks a goal or acceptance criterion that the PR or its issue states.
  - P58 or P29 makes it Blocking.
- Non-blocking: everything else, such as a behavior change with a spec-level reason, a documented limit or a suggestion.
- You also narrow a TLA+ claim whose counterexample changes no result. Record its source as "review session judgment (P41)", never as a user decision. When the counterexample contradicts a code comment, post that as a Non-blocking inline.

**What counts as evidence**
- Judge query output by robust aggregates (`COUNT`, `SUM(CAST … AS NUMERIC(38,0))`, `MIN`, `MAX`) plus the rows that a top-level SELECT returns to the client. Never use an md5 of raw output. (P13)
- When a comparison decides a verdict, print the number of differing lines for each file (`diff a b | grep -c '^[<>]'`) or the full diff. Truncate only after you confirm that the rest is the same class of difference. (P10)
- A parallel path ran only when `;trace on` shows `parallel workers: N>1`; `;plan detail` does not show it. To force serial, set both `parallelism=1` and `max_parallel_workers=1`. (P14)
- A base-against-head run counts only when SHOW TRACE, a counter or perf shows that the PR's target path ran. The path must also match the EXPLAIN plan. Zero differing rows after a silent fallback prove nothing (`runtime.md` §3a). (P32)
- Judge a nondeterministic failure, and its fix, by N repetitions of the same method, FAIL and PASS alike. A theoretical race is a finding only after it is shown reachable. (P15)
- Run live verification on a CS-mode optdebug server. Release compiles out asserts and `er_log_debug`, and SA `csql -S` proves nothing about leaks. (P16)
- Prove a code path with a `perf record -p <pid>` symbol band, a counter or an A/B output, not with gdb. Never attach gdb to a live `cub_server`. (P16)
- Avoid the storage and CLI traps of `runtime.md` §3b: LZ4 and prefix compression, SHOW TRACE in SA mode, `USING INDEX` position, server-only parameters, auto-commit, high slot IDs. (P34)
- A review can depend on a fact about the VM daily machines: a kernel setting such as `kernel.yama.ptrace_scope`, a permission, a tool. Read that fact off QA's daily results (P69):
  - Find a TC that ends NOK when the fact does not hold. Count its verdicts per machine in QA's results DB `qaresu` (`shell_main` category `shell` and `shell_debug`, `shell_items.env_node` and `test_result`).
  - Filter `shell_items` by `main_id` from `shell_main`. A scan on `case_file` or `end_time` alone runs past 120 s.

**CI and TC runs**
- Before you call a gha-ci NOK the PR's, search `failed.list` of recent runs on other PRs, and read the case's trace in its shard's `ctp_log.tgz` (P17):
  - It also fails on unrelated PRs: a flake or a develop defect (`/run rerun <run id>`).
  - It fails 2 of 2 on one head: a signal.
  - A local `just ctp shell` timeout (720 s) does not prove that CI (1200 s) fails the case.
- When the engine head has commits after its last gha-ci run, build that head locally in optdebug. Run the TC PR's changed dirs on it (`just ctp sql <dirs>` with `PR=<N>`). (P30)
- Read the `sql_by_cci` list too (`sql_by_cci/collect/failed.list`). A case that prints a DOUBLE or FLOAT value is OK in `test_sql` and NOK in `test_sql_by_cci` until the TC PR adds its `.answer_cci`. Ask for that file. (P37)
- Write a `just ctp shell` DIR relative to `shell/` (`_06_issues/_26_2h/cbrd_28503`). Run a review-only shell case from an adhoc tree (`<scratch>/tc-adhoc/shell/_99_review_adhoc/<id>/cases/<id>.sh`, `--testcases-as-is`) with `EXCLUDE=''`. (P38)
- For a TC PR on release/11.4 or older, or a develop commit older than `dab6cf7c38` (2026-07-15), there is no optdebug preset. Use a local release build of that commit through `just ctp`, or a plan probe when only the plan is judged. Say in the report that asserts were not exercised. (P26)

Done when every Expected Result row and every TC scenario row has evidence. The Runtime Verification section names the build sha, build type and testcase ref of each source.

### Step 3d: TLA+ Verification (concurrency-touching PRs)

Do this step only when the diff changes state that threads, processes or transactions share, or the order of their steps on it. (P39) That covers:

- latches, locks, mutexes, atomics, shared caches, cross-thread state machines,
- MVCC, vacuum, the page buffer, WAL, recovery and crash paths,
- parallel workers and what they share with the leader.

Every other engine PR skips this step. Its TLA+ section reads `해당 없음` with the diff fact that places it outside.

Invoke the `cubrid-tla` skill before you write the report. The model lives in `.claude/review/PR-<NUMBER>/tla/<slug>/` and comes from the PR head code, not from the PR description.

- **Claims** come from the JIRA body and attachments, from every linked issue on the same behavior, and from every coverage claim of the PR description. Add the change's own correctness: no leak, no lost error, latch and lock order, no deadlock.
- **Mutants**: for a fix, the merge-base behavior is a mutant that must show the JIRA defect. For a feature, each guard, ordering and check that the PR adds gets a mutant.
- **Gate**: the step is done when `tools/tla/tla-check <dir>` prints `RESULT: OK`, not when the model is written. That run includes the mutants, the witnesses, the trace cfgs and the Apalache inductive check (TLC's where Apalache cannot type IndInv). Run a TLAPS proof only when the user explicitly asked for one (`cubrid-tla` P45, P46, P48). Before that run, the section says 미완. (P27)
- **Trace validation is mandatory**: an instrumented build of the PR head records runs that the model accepts, and a corrupted run that it refuses (`cubrid-tla` P50). (P28)
- **Findings**:
  - A head counterexample whose every step maps to the code is Blocking after a runtime run reproduces it. Until then it is a Question with the mapped trace.
  - A mutant that no property rejects is a Question ("이 조건이 없으면 어떤 경우가 깨지나요?"), unless the model lacks a claim that explains it. Then add the claim.
  - A JIRA claim that the head violates is `미충족` in the JIRA table.
- While the verification is 실패 or 미완, the TL;DR label is `Blocking` or `작성자 확인 필요`, and the engine PR's event is never Approve.

Done when `## TLA+ Verification` holds the skill's report block: spec directory, result of every claim, mutants, bounds, trace validation, and the final `RESULT:` line.

### Step 4: Filter

Drop a finding that is:

- **pre-existing**, or on an unmodified line,
- **already raised** in a PR comment,
- **caught by CI** (formatting, astyle, cppcheck) or a style matter that no CLAUDE.md requires. Keep every Step 3b hit.
- **outside the PR's stated scope**.

Then apply these rules:

- On a PR that undoes what an earlier change broke, compare each finding with develop's answer on the equivalent plan. The same answer on develop is "pre-existing, out of scope". Exceptions: the PR adds a new way into the defect, or the requested fix is not real without it. Then it is fixed in the PR at the root. (P12)
- It is **Blocking** when a PR turns off a develop optimization to give a value that develop never had. Examples are the statistics or index aggregate, the count-only scan, the parallel scan and the page batch. Measure develop against the head on that shape: release build, wall time, and `perf stat -e instructions:u` only for a serial shape. Ask to keep develop's path and leave the value to its own issue. Only the exclusion that undoes the regression stays. (P29)
- A correct fix can make a shape slower that works on develop. Try a smaller fix without that cost (`runtime.md` §6). If it passes the repros,
  the event is Comment, not Approve: post the numbers of develop, the head and the proposal, its diff, the mode it ran in, and what you did
  not check. Approve when the author takes it or gives a reason. (P83)
- Before you call a changed row order a defect, cite what the SQL standard, vendor docs and the CUBRID manual guarantee. For CONNECT BY that is parent before children only. When the guaranteed part holds, only ask that the JIRA spec record the order change and that the TC answers follow. (P11)
- CUBRID builds no Windows target from guava (11.5). A Windows limit is a finding only for a backport to a pre-11.5 branch; check the target branch first. (P7)

### Step 5: Write the Report

1. Write the TL;DR and Summary first, then the body.
2. Group the findings as Blocking / Non-blocking / Questions. Omit an empty group. With no finding at all, write `없음` and omit the three groups.
3. Fill the other sections from Step 2b, Approval Criteria, Step 3 (P59), Step 3d and Step 3c.
4. Before you save, check that the `##` headings are in the exact order of `report-template.md` (P36):
   - `## Summary`, `## Findings`, `## 문제 판정`, `## JIRA -> Engine PR`, `## develop 대비 달라지는 것`, `## TC PRs`, `## TLA+ Verification`, `## Runtime Verification`, `## Existing Comments`.
   - Omit `## 문제 판정` and `## JIRA -> Engine PR` only when there is no ticket or the PR changes only TCs. Omit `## Existing Comments` only when none is unresolved.
5. Save. Then print the file path, the TL;DR label and sentences, and the problem, JIRA and TC verdicts. Print the TLA+ verdict with its `RESULT:` line, or `해당 없음` with its diff fact.

## Mandatory: Self-Grill the Review

Grill every report yourself before you render comments. Use the `domain-modeling` discipline (Skill tool) for terms. Run the `grilling` interview with the user only when the user's message asks for it. Ask the user only a decision that is theirs as owner.

Settle in numbered rounds, each decision with the SQL or code that it depends on:

- each finding: keep, drop, severity, wording,
- the JIRA, TC and TLA+ verdicts, after the findings that they depend on,
- each claim of the TLA+ model and each fairness or environment assumption. Never drop or weaken a claim to get a pass; P41 allows the one narrowing.
- the review event of each PR, and what gets posted.

Look up every fact; one that needs a run goes into `전제와 확인 방법`. When a round settles a term, write it to `GLOSSARY.md` at once.

Check in every round:

- Each finding has file:line evidence and no hedge. Each blocking finding gives defect -> cause -> impact.
- Nothing pre-existing, caught by CI or out of scope is left.
- The TL;DR label matches the findings, and every table row has evidence.
- The TLA+ section names its directory, bounds and final `RESULT:` line, or reads `해당 없음` with its diff fact. Every claim has a mutant that it kills, and every counterexample is classified.
- The length, character and Plain Language rules hold.

Done when no decision is open. Then revise the report in place and fill the `**리뷰 결정:**` header line.

## Step 6: Render and Post Comments

Convert the findings into comments per `voice-guide.md`, in `PR-<NUMBER>-comments.md`, with one section for each PR that gets a review. Put the review event above the section as metadata, never inside a body. Print the file path.

- **Blocking / Question**: one comment each. Give the `file:line`, then 1-3 lines with a human ending: a real bug is assertive (`~해야 하는 것으로 보입니다`), a doubt is a question (`~지 않나요?`), a proposal is a suggestion (`~는 어떨까요?`). Cite an existing function, macro or pattern. Add short SQL or a ` ```suggestion ` block when it helps.
- State flatly what you read in the code or ran on a build. Hedge only what you could not verify. A comment over two lines gives the normal behavior, then the deviation, then what the user sees.
- **Non-blocking**: `NIT:` is the only label, and only for a trivial item (blank line, typo, naming nit). A finding with substance, such as a coverage gap or a false description claim, has no label and uses the suggestion voice. (P18)
- **Existing unresolved comments**: do not post a near-duplicate. Note that the answer goes on the existing thread.
- **Top-level comment** (optional): one short plain paragraph, then the groups `확인 부탁드립니다` and `추가로 논의가 필요해 보이는 항목`. Put requests about the JIRA ticket here. This skill never writes to JIRA.
- On another team's PR, do not post about missing `design.md` / `test.md`, a missing regression TC or absent CI. Record them in the local report only. (P19)
- In a measurement table, give the exact SQL expression of every row. A row that differs from the header's form gets its own expression. (P42)
- Write a PR or issue of another repository as `<owner>/<repo>#<n>` (`CUBRID/cubrid-testcases-private-ex#5891`), never as a bare `#<n>`. GitHub links a bare number to the repository of the post. (P61)
- When a reviewer proposes a different architecture as a follow-up, state the principle that the PR protects and say that the structure is open under it. Close with "이슈로 올려 <reviewer>님께 assign, 검토 부탁". Do not promise to implement it; the user decides whether to file it. (P20)
- When the user says that a posted comment looks cut off, first ask which client they read it on (GitHub's Android app clips paragraphs with inline code). Report "stored in full" as its own fact. Write phone-read text as plain paragraphs without inline code or bold. (P21)
- When findings go to a local peer session instead of GitHub, first read the peer's worktree read-only (git -C <peer> log, status -s, diff) and the paginated PR comments. Leave out what is already fixed, in flight or reported. (P35)

Before you save, run the self-checklist of `voice-guide.md` Section 7. No body is over 6 lines.

**Who may post.** An orchestrated work session posts what it settled, with no `확인 요청`, and reports the review ids (P41). Every other session posts only after the user explicitly confirms.

**Posting:**

1. Right before you post, fetch every PR's head again (P25):
   - Moved engine head: compare with `git range-diff`. Post an identical patch at the new head with `commit_id` updated.
   - Head moved by a develop merge: also compare the effective diff (old merge-base..old head against new merge-base..new head), because `git range-diff` leaves out merge commits and their conflict resolution.
   - Moved TC head: read it again, drop a finding that it fixed, and decide the event again. An Approve needs a run of the new answer.
2. Post one review for each PR, with `commit_id` at that PR's head SHA. Each inline `line` must be inside a diff hunk (`side: "RIGHT"` for added lines). Write the payload under `.git_ignored_dir/scratch/pr<NUMBER>/`:

```bash
gh api -X POST repos/<OWNER>/<REPO>/pulls/<N>/reviews --input <payload.json>
# payload: {"commit_id": "<head sha>", "event": "APPROVE|COMMENT|REQUEST_CHANGES", "body": "<top-level>",
#           "comments": [{"path": "<file>", "line": <n>, "side": "RIGHT", "body": "<comment>"}]}
```

**After the post, clean up** (P75):

- Keep only `PR-<NUMBER>-report*.md` and `PR-<NUMBER>-comments*.md`. The report holds each number, sha and command that the verdict needs.
- Delete by literal path what this review made: the TLA+ model and its output, `evidence*`, scripts, `.git_ignored_dir/scratch/pr<NUMBER>/`, worktrees, installs, downloads.
- Do not commit a model or evidence of a review. A later review makes them again. Name no path of them in a comment.
- Do not delete a model that the review only used, for example one of the user's own issues in `docs/tla/`.

## Replying on your own PR

Use this when a reviewer comments on the user's PR, or the user pastes a review.

- Do not turn a review straight into fixes. Before any edit, check every finding statically at the reviewed SHA. Check it at runtime in the final check, before the push and the reply. Report its verdict, the measurement, the intent behind the code (which decision, which ticket) and what was missed then. (P23)
- What to change is your decision; report it with the evidence. Post the replies yourself, one review for each PR (Step 6).
- Put a suggested assert in its own commit and gate it by optdebug CTP. When it fires, remove it and quote the SQL case in the reply. Do not add an assert to develop-origin behavior that the PR only moved (reply "develop 에서도 나는 동작, 별도 이슈"). Every accepted change keeps develop's error code and message. (P24)
- Write replies in the voice of `voice-guide.md` §1b, results with build and row counts (`debug 빌드: … / release 빌드: …`), ending on a fact or a question. When the user finds an explanation hard to follow, go one decision at a time with the actual SQL. (P22)
- Post each reply with `scripts/pr-reply.sh <owner/repo> <N> <comment id> <body file>`. It tags the reviewer of the thread. Do not call the replies API yourself. When replies are already posted without the tag, do not edit them (an edited mention notifies nobody). Post one PR comment that tags each reviewer who has not reviewed since, with the head and the number of answered threads. (P68)
