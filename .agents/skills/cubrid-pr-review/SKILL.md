---
name: cubrid-pr-review
description: "Review a CUBRID pull request together with its JIRA ticket and its two TC PRs, and write a code review report. Use this when the user shares a CUBRID GitHub PR link or asks to review CUBRID code changes."
argument-hint: "<pr-url>"
allowed-tools: Bash(gh *), Bash(git *), Bash(jq *), Bash(scripts/*), Bash(cubrid-jira *), Bash(curl *), Bash(tools/code-index/*), Bash(tools/tla/*), Bash(just tla-*), Read, Write, Edit, Glob, Grep, Skill, Workflow, mcp__plugin_oh-my-claudecode_t__lsp_diagnostics, mcp__plugin_oh-my-claudecode_t__lsp_diagnostics_directory, mcp__plugin_oh-my-claudecode_t__lsp_hover, mcp__plugin_oh-my-claudecode_t__lsp_document_symbols
---

# CUBRID PR Reviewer

Review a CUBRID engine pull request as one unit with what it answers to, and produce a concise Korean review report. The unit is:

- the engine PR (the diff and its description),
- its JIRA ticket (the body, the attachments `design.md` / `test.md` / `test_result.md`, and linked issues),
- its two **TC PRs**: the bot-created `tc/pr-<N>` branches in `CUBRID/cubrid-testcases` and `CUBRID/cubrid-testcases-private-ex`.

The report gives four verdicts: findings on the engine PR, the JIRA -> engine PR approval, the TC approval, and the TLA+ verification of a change that touches concurrency (`해당 없음` otherwise). CUBRID is a multi-threaded, open-source RDBMS with a large C/C++ codebase, so reviews focus on correctness, memory safety, and concurrency.

## Terms

- **TC PR**: the testcase PR a bot opens for an engine PR N, on branch `tc/pr-N` cut from the testcases repo's current develop; one in `cubrid-testcases` (public sql/medium) and one in `cubrid-testcases-private-ex` (shell). A branch may exist with no PR, or as an empty draft.
- **merge-base**: the develop commit the PR branch forked from; the PR's own CI tests the head as-is against `tc/pr-N`, never a merge with develop.
- **build type**: `optdebug` (asserts on; gha-ci's "debug" slot) or `release` (asserts compiled out). An A/B compares one build type only.
- **fail-before / pass-after**: the same case run on the merge-base build (expected NOK) and on the head build (expected OK), each on a fresh server.
- **skew**: an engine base and a `tc/pr-N` tip paired with different develop commits; it fails cases unrelated to the PR.
- **flake**: a case that fails on unrelated PRs or develop dispatches; it gets `/run rerun <run id>`, not a finding.
- **review event**: the GitHub review type posted per PR — Approve / Comment / Request changes.
- **pre-existing**: a defect develop already shows on the equivalent plan; out of scope unless the PR adds a new way into it.

The lessons behind every `(P<n>)` below are in `PITFALLS.md`; a new lesson goes there as a case under its rule, or as a new rule added to both files in one commit.

## When to Use

- User shares a CUBRID GitHub PR URL (e.g., `https://github.com/CUBRID/cubrid/pull/6950`)
- User says "review this PR", "PR 리뷰", "코드 리뷰 부탁", "리뷰해줘"
- User requests LSP/clangd analysis of PR changes
- Even if the user just pastes a CUBRID PR link without explicit instructions, this skill applies.

## Arguments

- `/cubrid-pr-review <pr-url>` — Review the given PR
- `/cubrid-pr-review` — Ask the user for a PR URL

## Output Format

Write the report to `.claude/review/PR-<NUMBER>/PR-<NUMBER>-report.md` in the repo root (or current directory). The report is **local-only** — never post it to GitHub. A second artifact, `PR-<NUMBER>-comments.md`, holds the post-ready review comments rendered in CUBRID human-reviewer voice (see `voice-guide.md` and Step 6), one section per PR that gets a review (the engine PR and each TC PR). It is generated after the grill and is the only thing meant to be pasted into a GitHub review, and only after explicit user confirmation.

### Language Rules

- **Section headers (`##`)**: English
- **Subsection headers (`###`)**: English (Note: `cubrid-jira-issue-write` uses Korean `###`; for review reports we keep `###` English to match the Findings category names like `Blocking (must fix)`.)
- **Body text**: Korean
- **Tables**: Korean content, English column headers OK
- **Code snippets, function names, file paths**: keep as-is

### Character Restrictions

- **NO emoji** (no checkmarks, crosses, rockets, warnings, etc.) (These examples appear here only as illustrations of what NOT to put in the report.)
- **NO non-BMP Unicode** or special symbols (no Unicode arrows, check/cross marks, stars, bullets like `●`/`■`)
- Use ASCII alternatives: `->` / `<-` instead of arrows, `[x]`/`[ ]` for checkboxes, `*`/`-` for bullets
- **Reason**: matches house style across `cubrid-pr-create` and `cubrid-jira-issue-write`, and avoids encoding issues if the report is later pasted into a ticket comment.

### Length Budget

- **Hard cap: 80 lines** from the title through `## Findings` for typical PRs, **200 lines** for large multi-module PRs. The JIRA -> Engine PR, TC PRs, TLA+ Verification and Runtime Verification sections add their tables on top; the whole report stays under 200 lines.
- If the report would exceed 80 lines, first try to compress: drop low-signal findings, shorten code excerpts to the smallest illustrative span, collapse adjacent items. Going over 96 lines is permitted only when the PR has 5+ Blocking findings.

### Report Template

The section skeleton is `report-template.md` (title block, TL;DR, Summary, Findings, JIRA -> Engine PR, TC PRs, TLA+ Verification, Runtime Verification, Existing Comments). Rules for filling it follow.

### Top-of-Report Summary Rules

The `> **TL;DR**` blockquote and `## Summary` block are **required** for every report. They exist so a reader can decide in 20 seconds whether the PR is shippable.

- **TL;DR carries the verdict.** TL;DR 라벨은 `**TL;DR**` 뒤 괄호 안에 `Blocking` / `Non-blocking` / `작성자 확인 필요` 중 하나로 적고, 그 뒤 1-3 문장 평문 한국어로 핵심 이슈를 요약한다. 같은 결론을 Summary에 다시 쓰지 않는다.
- **Summary bullets**: 각 항목 한 줄. 자세한 내용은 `## Findings`에서 풀어 쓴다.
- 사소한 PR(주석/typo)에서도 TL;DR 한 줄은 항상 포함한다.

### Findings Rules

This is the single source of truth for how findings are written. The template above just refers here.

- **Signal over volume.** 발견 사항이 없으면 본문을 `없음` 한 줄로 끝낸다. 채우기용 항목을 만들지 않는다. 30줄짜리 보고서가 300줄짜리 보고서보다 낫다. TL;DR과 Summary는 본문의 **요약**이지 본문 자체가 아니다 — 같은 문장을 그대로 복붙하지 않는다.
- **One sentence per finding** is the default — `파일:라인 + 한 문장 설명 + 근거 코드/진단`. 코드 인용은 1-5줄로 충분하다.
- **Every finding needs evidence**: 코드 스니펫(파일:라인)이나 LSP/clangd 진단. "might be wrong" 같은 모호한 지적은 금지.
- **Only flag issues introduced by this PR.** 이미 존재하던 문제, 이미 다른 코멘트에서 지적된 항목, 수정되지 않은 라인은 제외한다.
- **Skip what CI catches.** 포맷팅, astyle, cppcheck 경고 등 CI가 잡는 항목은 보고하지 않는다.

### Approval Criteria

Single source of truth for the two verdicts besides the findings. Each gets its own table in the report.

**JIRA -> Engine PR.** The PR meets its ticket when all three hold:

1. The JIRA Expected Result holds under the JIRA repro conditions. Cite the evidence: the PR's verification table, `test_result.md`, CI, or a run from Step 3c.
2. Every change `design.md` lists is implemented, or the PR states why it departs.
3. Every open item (`미정`) in `design.md` is resolved, or the PR states why it stays open.

Write one row per Expected Result, design change and open item: `| 항목 | PR 상태 | 판정 |`, where 판정 is `충족`, `부분` (name the finding) or `미충족`. Name every linked issue that describes the same defect, and say whether this PR resolves it. Without a JIRA ticket, omit the section.

**TC.** The scenario list is the rows of the engine PR's verification table plus the scenarios in JIRA `test.md`. A scenario passes when it appears in JIRA `test.md` or is mentioned by either TC PR (in its body or in a changed file). Write one row per scenario: `| 시나리오 | 근거 | 판정 |`.

Then read each TC PR's changed files:
- every changed case has a matching answer,
- header comments carry no `;` (CTP splits statements on it),
- the PR body's pass/fail claims match the evidence.

A TC PR with no change (an empty draft, or a branch the bot left without a PR) needs no review of its own once every scenario passes elsewhere.

### Plain Language

The report is read by the PR author under time pressure — and the author may be a recent hire who hasn't memorized every acronym in the module. Write so a junior engineer who can read C/C++ but hasn't lived in this file can act on the report in one pass.

- **One idea per sentence.** Short, declarative Korean. If a finding needs three sentences, the second and third belong as evidence (code excerpt) — not as more prose.
- **Lead with the defect, then the cause, then the consequence.** "에러 경로에서 `pgbuf_unfix` 누락 -> 페이지 핀이 영구히 잠긴 채 남아 다른 트랜잭션이 해당 페이지를 잡을 수 없음" beats "전반적으로 살펴보니 ... 가능성이 있어 보입니다." The consequence clause is what tells the author *why* this is blocking, not just *what* is wrong.
- **No hedging or filler.** Drop "~인 것 같습니다", "혹시", "전반적으로", "본 리뷰에서는". State the fact: "에러 경로에서 `pgbuf_unfix` 누락."
- **Words and logic follow the PR #8096 tone** (`cubrid-pr-create/tone_guide.md`, "사람처럼 읽히는 이유"): the subject of a sentence is the thing that acts (스레드, vacuum, 호출자), the verb shows what it does (쥐다, 놓다, 잠들다, 건너뛰다; not 수행·처리·보장), a hedge appears only where the fact is probabilistic, every number carries its default, unit, build or row count, and no evaluative word (효과적으로, 안정적으로, 핵심, 전반적으로) or label prefix (문제:, 원인:) appears. The consequence is what the user sees, split by `debug 빌드 / release 빌드` when it differs.
- **Keep code identifiers as-is.** Function names, file paths, macros stay in their original English form inside backticks. Don't translate them.
- **Show, don't summarize.** When a finding hinges on a few lines of code, paste those lines (1-5 lines) instead of describing them.
- **Gloss CUBRID-internal terms on first use.** On the first mention of an internal-only concept in the report (`OOS`, `pgbuf_*`, `recdes`, `OR_VAR_*`, "6곳 룰", build-mode names like `SERVER_MODE`/`SA_MODE`, latch protocols), add a one-clause aside in parentheses: "`pgbuf_unfix` (페이지 버퍼 핀 해제)", "6곳 룰 (새 에러 코드는 `error_code.h`, `error_code.c` 등 6개 파일을 모두 갱신해야 함)", "`SERVER_MODE` (서버 프로세스 빌드 모드)". After the first gloss, use the term raw. Universal C/DB vocabulary (`malloc`, `mutex`, `assert`) does not need glossing. If `reference.md` already has the long-form explanation, gloss in one clause and link by name.

### Voice: report vs. post-ready comments

Two artifacts, two voices — do not mix them:

- **`PR-<NUMBER>-report.md`** (analysis, local-only): the terse, declarative **Plain Language** style above — defect -> cause -> consequence, no hedging. For the reviewer/maintainer to assess shippability.
- **`PR-<NUMBER>-comments.md`** (post-ready, Step 6): the CUBRID human-reviewer voice defined in **`voice-guide.md`** — question / assertion / suggestion endings (`~지 않나요?`, `~는 어떨까요?`), `NIT:` for trivial items only (P18), identifiers kept English, no AI tells / emoji / English verdict labels. A hedge is allowed here only where the report could not verify the fact (voice-guide 1 and 1b): what the reviewer read in the code or ran on a build is stated flatly, a doubt becomes a question, a proposal becomes a suggestion. Comments longer than two lines open with the normal behavior at that spot, then the deviation, then what the user sees.

`voice-guide.md` is the single source of truth for comment voice. When the two conflict, Plain Language governs the report and `voice-guide.md` governs the comments.

## Execution Steps

### Step 1: Setup

Parse the PR URL with the helper script and capture metadata in one shot:

```bash
scripts/check-prereqs.sh "$PR_URL"
```

The script prints JSON with `owner`, `repo`, `number`, `head_sha`, `base_ref`, `title`, `body`, `author`, `state`, `draft`. If it exits non-zero, surface the message and stop. If the PR is not open, or is marked draft, warn the user once and ask whether to proceed before continuing.

### Step 2: Gather Context (parallel)

Run these in parallel. Downloads and scratch files go under `.git_ignored_dir/scratch/pr<NUMBER>/` of the tooling repo, never `/tmp`.

1. **PR diff:** `gh pr diff <NUMBER> -R <OWNER>/<REPO>`. If `gh pr diff` returns empty or fails, surface the error and stop — there is nothing to review.
2. **Existing PR comments** (always `--paginate`, see P35):
   ```bash
   gh api --paginate "repos/<OWNER>/<REPO>/pulls/<NUMBER>/comments" --jq '.[] | {id, user: .user.login, path, line: .original_line, in_reply_to_id, body}'
   gh api --paginate "repos/<OWNER>/<REPO>/issues/<NUMBER>/comments" --jq '.[] | {id, user: .user.login, body}'
   ```
3. **JIRA** (if the PR title contains `CBRD-XXXXX`): invoke `/jira CBRD-XXXXX` for the ticket body and its links. Download its attachments (`design.md`, `test.md`, `test_result.md`, repro scripts) with `cubrid-jira attachment CBRD-XXXXX --out .git_ignored_dir/scratch/pr<NUMBER>/jira-CBRD-XXXXX`. Do the same for each linked issue that may describe the same defect.
4. **TC PRs**: for each of `CUBRID/cubrid-testcases` and `CUBRID/cubrid-testcases-private-ex`:
   ```bash
   gh pr list -R <TC_REPO> --head tc/pr-<NUMBER> --state all --json number,title,state,isDraft,headRefOid,url
   gh pr view <TC_PR> -R <TC_REPO> --json body,files,commits,comments,reviews
   gh pr diff <TC_PR> -R <TC_REPO>
   ```
   With no PR, compare the branch: `gh api repos/<TC_REPO>/compare/develop...tc/pr-<NUMBER> --jq '{ahead_by, files: [.files[].filename]}'`. The engine PR's "TC Merge Gate" bot comment also states each TC branch's state.
5. **CI evidence**: `gh pr checks <NUMBER> -R <OWNER>/<REPO>`. Per-case results live on the gha-ci artifact server (`runtime.md`).
6. **Read `reference.md`** (sibling file in this skill's directory) for CUBRID-specific review knowledge: error-code six-place rule, memory/error-handling conventions, lock/page-buffer/WAL/MVCC protocols, build-mode guards, key data structures, false-positive guidance. If `reference.md` is missing on this checkout, warn the user once and proceed using only the review categories listed in Step 3 below — do not invent CUBRID-specific rules.
7. **Read any CLAUDE.md / AGENTS.md** in directories containing changed files. Use Glob to walk ancestor directories of each changed file looking for these context files.
8. **Read `voice-guide.md`** (sibling file) for the CUBRID human-reviewer tone applied when rendering post-ready comments in Step 6. If `voice-guide.md` is missing, render comments in the report's Plain Language style instead and note the fallback once.
9. **Develop drift.** Early in every review, run `git log --oneline <merge-base>..origin/develop -- <changed dirs>`; when a commit there touches the same subsystem, run the PR's TC dirs on the latest develop CI tarball as well, and a NOK caused by a TC branch older than the engine's develop base gets no comment. (P1)
10. **TC-only PR.** A TC-only PR is reviewed on local containerized CTP (`just ctp` against a develop CI tarball, optdebug and release as needed) without opening a draft CI-only engine PR or triggering gha-ci; re-fetch the TC PR head right before posting. (P2)

### Step 2b: Problem Verdict (문제 판정)

Before reading the diff, decide whether the JIRA issue describes a real problem, from the ticket and a develop build only, so the PR's framing does not anchor the call. This runs on every engine PR with a JIRA ticket, my own PR's self-review included; a PR that changes only TCs takes its engine PR's verdict.

1. Run the ticket's repro on a develop build (the PR's merge-base or the latest develop CI tarball), reusing evidence that already shows it (CI, `test_result.md`, the ticket's attachments).
2. Give one verdict (GLOSSARY "문제 판정"): **실제 문제**, **스펙상 문제 아님** (it expects what the SQL standard or the CUBRID manual does not promise), **현장에서 안 쓰는 형태** (reproduces, but no real workload takes that path), **재현 안 됨**, or **스펙 밖이지만 다른 엔진은 함**.
3. Before calling it 스펙상 문제 아님 or 현장에서 안 쓰는 형태, run the expected behavior on PostgreSQL and Oracle Free (this host's containers); when either behaves as the ticket expects, the verdict is 스펙 밖이지만 다른 엔진은 함 — CUBRID may move to that behavior, so the session decides whether the PR's direction is right for CUBRID and its developers and states that call with its reason. Observed behavior of either engine may be cited anywhere; their internals never.
4. Write the verdict, the repro run and the other engines' results in the report's `## 문제 판정`.

Settled so far: the row order of a result with no ORDER BY (a GROUP BY output, a parallel scan's output) is not a problem (P58 case).

Rules:
- A PR whose problem verdict (Step 2b) is not 실제 문제 and that costs develop something (a slower shape, a statement it now refuses, an optimization it turns off, a changed error) gets a Blocking finding asking to drop that change when the verdict is 스펙상 문제 아님 or 재현 안 됨, citing the SQL standard, the CUBRID manual, another engine's observed behavior or the run; 현장에서 안 쓰는 형태 is a Non-blocking question, 스펙 밖이지만 다른 엔진은 함 is the session's call on whether CUBRID should move there (P60), and a change that costs develop nothing is a Non-blocking question whatever the verdict. (P58)
- A problem verdict or a develop-diff row the rules here do not settle — a 스펙상 문제 아님, 현장에서 안 쓰는 형태 or 스펙 밖이지만 다른 엔진은 함 no rule here covers, or a doubt that it is 실제 문제 — is decided by the reviewing session itself, weighing what serves CUBRID and the developers who use and maintain the code, and stated with its evidence in the report; the decision is written into this skill at once (the rule in SKILL.md, the case in PITFALLS.md), and a later correction by the user replaces that rule. (P60)

### Step 3: Review

Read the **full functions** surrounding each diff hunk, not just the hunk. Trace call chains where it matters. Look them up with `tools/code-index/code-index <worktree> body|callers|references <name>` on an engine worktree checked out at `head_sha`; every hit carries its `{server,sa,cs}` libraries and `#if` conditions, which answer the build-mode guard question below. Aim for **signal**: prefer reading one suspicious function carefully over skimming ten safe ones. Investigate broadly, report narrowly — deep reading is for filtering findings, not justifying long reports.

Focus on these high-signal categories for CUBRID. One sentence each — the detailed sub-checklists live in `reference.md`:

- **Logic & correctness**: did the change introduce a wrong branch, a missing error path, or an uninitialized read?
- **Memory safety**: are CUBRID's allocator/free-and-init conventions followed and are all error paths leak-free?
- **Concurrency & thread safety**: is shared state protected, and is lock/latch ordering preserved across all paths?
- **Architecture vs JIRA intent**: does the implementation match the ticket's stated goal, and are build-mode guards (`SERVER_MODE`/`SA_MODE`/`CS_MODE`) and updated callers correct?
- **develop 대비 달라지는 것**: Every review lists what the PR makes behave differently from develop — statements it newly refuses, execution it turns serial, optimizations it turns off, error codes it changes, neighbouring features its callers reach — in the report's `| 형태 | develop | head | 문제 해결에 필요한가 |` table, each row run on both builds where it can be; a row the problem does not need is a finding (P29, P33 and P57 are cases of this rule). (P59)
- **Claims vs code**: every claim the PR description makes about coverage ("all paths", "every decision", "no effect on X") is checked against the code, and a false one becomes a finding.

If the diff touches the SQL parser, broker protocol, or CCI client interface, also check buffer/integer overflow and unchecked input. Skip generic security checklists otherwise.

Rules that past reviews paid for:
- A PR that turns parallel execution off (or narrows it) to fix a correctness bug gets two checks before its verdict: whether the engine already records the property the PR infers (a list's own `QFILE_LIST_ID.sort_list` for its row order, a flag the producer sets) so the gate can read the record instead of re-deriving it from the XASL tree, and what the gate costs — wall time with and without it on the shapes that lose parallelism (perf servers, or this host by the measuring rule), beside the cheaper alternative that keeps the parallelism (an order-preserving gather instead of a serial scan). A review that names neither is incomplete. (P57)
- A gap the author names in their own PR as outside its scope, or one in another TC that nobody asked us about, is not a follow-up of the review: it goes in no report line as "후속 후보" or "사용자 판단" and into no question; the review covers what the PR asks to be judged. (P56)
- For every new assert in the diff, name its call sites and the state at each; an invariant that cannot be shown from the code is a finding asking the author to drop it or narrow it to the branch where it holds. (P3)
- In PX reviews, a thread inside a system operation — its own, or one it entered through PL re-entry — runs its query serially, and this is settled; another thread's short system operation (a sibling's temp file) no longer makes a decision serial since PR 8424 (CBRD-27938). A worker-spawning path that skips the gate is a finding; a serial fallback caused only by another thread's system operation is the CBRD-27938 defect, not a principle. (P4)
- In worker→leader error propagation, the leader adopts a worker's error only after its wait for every worker, in its own thread (the px_scan pattern: the worker moves its message into a holder; the leader swaps it into its thread-local error context afterwards) — a swap from the worker into a running leader is a finding. (P5)
- A PR that routes a new shape onto a result the leader made once (a CTE, a shared view, an uncorrelated list) is checked on a parallel scan whose predicate subquery a worker runs again: a `px_scan` worker runs a fresh XASL clone and gets from the leader only what `pre_execution_info` hands over (precomputed scalars, the joined scans' lists, the CTE lists since PR 8440), so a result it does not hand over reads as empty in the worker; run the shape with `parallel workers: N>1` on that scan against develop. (P31)
- A field added to the `regu_variable` / arith / `pred_expr` / domain stream must answer disk compatibility (filter-index `pred_stream` and function-index `expr_stream` are stored in the catalog with the same `stx_*` codec; only the XASL header and access-spec layouts are memory-only), and a "should never happen" boundary must not reuse `ER_QPROC_INVALID_XASLNODE`, which makes the client drop the xasl_id and silently recompile. (P6)
- A log, page or file format change is judged only within one build: a develop-written log recovered by the head, a head-written log read by develop, or an older binary on a newer volume is not a finding, a TLA+ claim or a review comment, and no compatibility-level bump is proposed — CUBRID upgrades in lockstep, and an unreleased format has no reader to protect. (P55)
- When a PR sets a flag on a shared mutable PT_NODE (such as an access spec) or removes an UNSET/defensive guard in a follow-up commit, check every secondary consumer that reuses that node (CONNECT BY iterations, UPDATE/DELETE, re-planning) and verify both EXPLAIN and SHOW TRACE against it (see reference.md). (P33)
- A PR that gives the release of a shared registration to one holder only when that holder's own acquire put the registration there is checked for every API branch that hands the resource back without registering while its caller still keeps a holder that releases (an "in use by others" return of an update or insert path): that holder releases the registration the PR's holder made, and the PR's later release touches a resource another transaction may have freed meanwhile. (P48)
- A statement about what develop does is made only after running it on a develop build with a discriminating row (a value that matches only if the claimed mechanism is true), and a root-cause ask is answered with the code-level cause, the fix and the gate in one pass. (P9)

Fill the Approval Criteria tables while reading. The JIRA rows come from `design.md` and `test.md` read against the diff; the TC rows come from `test.md` and the TC PRs.

**LSP analysis (optional).** If `compile_commands.json` is available, run `lsp_diagnostics` on changed files for clangd warnings on changed lines. Definitions and callers come from code-index (above), including every caller of a function whose signature changed. Skip silently if LSP is unavailable.

If `reference.md` is present and flags a rule (e.g., new error code -> 6 places), don't restate the rule body — link to it by name and point to the file:line that needs updating.

### Step 3b: Sanity Check (mandatory)

After the main review pass, run a focused sanity scan over the diff yourself. Source reading stays with the lead, so the scan is not delegated. It is mandatory and cannot be skipped — it catches convention violations that `codestyle.sh` and CI do not enforce. Inputs: the full PR diff, the `reference.md` "Comment & Convention Hygiene" section, and any `CLAUDE.md` from directories of changed files.

The scan checks **only** these categories (logic/concurrency/memory belong to the main review):

1. **Stale file:line references in comments** — any new comment that pairs a filename with a line number. Flag with: "`<file>:<line>` — 주석에 파일명+라인번호 참조 금지. 심볼 이름으로 교체 필요."
2. **Incomprehensible comments** — comments that only make sense at write-time ("added for the refactor", "fixes last week's bug") or require opening another file to understand.
3. **License header on new files** — every new `.c`/`.h`/`.cpp`/`.hpp` file must have the standard license header.
4. **Commented-out code blocks** — `#if 0` or large `/* ... */` dead code blocks in new code.
5. **`#include` order violations** — `config.h` must come first, then system, then CUBRID headers.
6. **Magic numbers** — bare numeric literals (other than 0, 1, -1, NULL) without a named constant.
7. **Prototype order** — In a CUBRID `.c` file the static prototype block lists functions in definition order, grouped by topic with blank lines — a relocated declaration goes where its definition falls, and the whole PR is grepped for the same pattern so one comment fixes every instance; a new struct or typedef in a header goes into the header's structure section with the others, never between the function prototypes. (P8)

Merge its hits (file:line + one sentence) into the main report's Findings section under the appropriate severity:
- Stale file:line refs and incomprehensible comments -> **Non-blocking (should consider)**
- Missing license header -> **Blocking (must fix)**
- Commented-out code, include order, magic numbers, prototype order -> **Non-blocking (should consider)**

With no hits, no sanity items appear in the report.

### Step 3c: Runtime Verification (permitted)

Building CUBRID and running TCs for the review is permitted without asking. That covers the PR head, its develop merge-base, CI build tarballs, the TC PRs' cases, a linked ticket's repro as a review-only case, and the CTP dirs the PR claims to fix. Posting to GitHub or JIRA still needs the user's confirmation.

The severity of a finding and the review event are decided by the reviewing session, never asked of the user: Blocking (Request changes) when a reproducible case shows a wrong result, a crash or data loss, or measurably breaks a goal or acceptance criterion the PR or its issue states itself, or costs develop something for a problem verdict P58 makes Blocking; everything else — a behaviour change with a spec-level reason, a documented limit, a suggestion — is Non-blocking, and the grill carries only questions the facts cannot settle. The scope of a TLA+ claim whose counterexample changes no result is the same kind of call: the reviewing session narrows it, records its source as "review session judgment (P41)", never as a user decision, and posts a code comment the counterexample contradicts as a Non-blocking inline. Posting the review the session settled is the same call in an orchestrated work session: the session posts it at the re-fetched heads (P25) without a `확인 요청` and reports the review ids. (P41)

Whether another author's PR passes its CI is not a review item: a finished gha-ci run is evidence to reuse, a running or queued one is never waited for or watched, and the review is posted on what the reviewer read and ran, with no CI result named as a ground of the verdict. (P40)

Reuse evidence before producing it: CI statuses and the gha-ci artifact server answer most "does it pass" questions. Run only what that evidence lacks, typically:
- fail-before on the merge-base and pass-after on the head, each on a fresh server,
- a linked ticket's repro,
- a scenario the PR claims but CI does not cover.

The lead runs the builds, smoke and CTP itself, and every CTP run goes through `just ctp` containers. Recipes, artifact-server paths and cleanup are in `runtime.md`.

How a run becomes evidence:
- A TC PR based on release/11.4 or an older line, and a develop commit older than `dab6cf7c38` (2026-07-15, CBRD-27049) such as an old fix's pre-fix parent, has no optdebug preset (`CMakePresets.json` holds release, debug, coverage and profile only), so its runtime evidence is a local release build of that commit (run through `just ctp`, or a plan probe when only the plan is judged), and the report says asserts were not exercised. (P26)
- A pass/fail verdict on query output comes from robust aggregates (`COUNT`, `SUM(CAST … AS NUMERIC(38,0))`, `MIN`, `MAX`) plus the actual rows a top-level SELECT returns to the client, never from an md5 of raw output. (P13)
- A parallel path counts as exercised only when `;trace on` shows `parallel workers: N>1` (`;plan detail` does not show it); forcing serial needs both `parallelism=1` and `max_parallel_workers=1`. (P14)
- A BASE-vs-HEAD differential run counts as evidence only when SHOW TRACE (or counters/perf per P16) confirms the PR's target execution path actually fired and matches the EXPLAIN scan plan; 0-diff rows under a silent fallback or a plan/execution mismatch (such as EXPLAIN showing key-order iscan while SHOW TRACE runs bitmap heap lookup) prove nothing (see runtime.md §3a). (P32)
- Shape runtime repros around CUBRID's storage and CLI traps (runtime.md §3b): use distinct MD5(...) payloads instead of REPEAT to defeat LZ4/B-tree prefix compression, run SET TRACE ON + SHOW TRACE via csql -i <file> against a CS server (multi-statement csql -c and SA csql -S return NULL), put USING INDEX after GROUP BY, set non-dynamic server parameters in an install copy's cubrid.conf, use csql --no-auto-commit for REPEATABLE READ MVCC tests, and use DONT_REUSE_OID + insert/delete cycles when high slot IDs (>= 640) are needed. (P34)
- A nondeterministic failure is judged by N repetitions (the FAIL and the PASS alike), and a fix is shown fail-before-fix and pass-after by the same method; a theoretical race is a finding only once it is shown reachable. (P15)
- Live verification runs on a CS-mode optdebug server (release compiles asserts and `er_log_debug` out; the resource tracker's leak checks are per-request in CS mode only, so an SA `csql -S` pass proves nothing about leaks), and gdb is never verification evidence — code-path proof is a `perf record -p <pid>` symbol band, a counter or an A/B output, and attaching gdb to a live `cub_server` is banned. (P16)
- When a comparison decides a verdict, print the number of differing lines per file (`diff a b | grep -c '^[<>]'`) or the full diff, and truncate only after the remainder is confirmed to be the same class of difference. (P10)
- Before calling a gha-ci NOK the PR's, scan `failed.list` of the recent runs on other PRs and read the case's trace in its shard's `ctp_log.tgz`; a case failing on unrelated PRs is a flake or a develop defect (`/run rerun <run id>`), a 2-of-2 on one head is a signal, and a local `just ctp shell` timeout (720 s) is no proof that CI (1200 s) fails the case. (P17)
- When the engine head has commits past its last gha-ci run, the TC PR's changed dirs run on a local optdebug build of that head (`just ctp sql <dirs>` with `PR=<N>`): a later commit that changes plan shapes leaves existing answers stale, and neither the author's last CI nor an approving TC review shows it. (P30)
- A TC PR's verdict reads the `sql_by_cci` list of the gha-ci run too (`sql_by_cci/collect/failed.list`), not only `sql`: a case that prints a DOUBLE or FLOAT value is OK in `test_sql` and NOK in `test_sql_by_cci`, where the CCI driver prints other digits, until the TC PR adds its `.answer_cci`, and the finding asks for that file. (P37)
- A `just ctp shell` DIR is written relative to `shell/` (`_06_issues/_26_2h/cbrd_28503`, never `shell/_06_issues/...`, which ctp-run refuses as not in the scenario), and a review-only shell case runs from an adhoc tree (`<scratch>/tc-adhoc/shell/_99_review_adhoc/<id>/cases/<id>.sh`, `--testcases-as-is`) with `EXCLUDE=''`, because that tree has no `shell/config` exclusion list. (P38)
- Calls are counted with `valgrind --tool=callgrind --toggle-collect=<function>` (or `--dump-instr=no` and `callgrind_annotate --inclusive=yes`, the call count read from the `calls=` lines) on the release SA run, with a counter compiled into a scratch build of the sha, or with uprobes on the release binary (`perf probe -x` with demangled names, a global bpftrace probe started before the workload and stopped with SIGINT). The workload carries its CUBRID environment on its own command line, and a split by caller (in-buffer sort vs merge) comes from callgrind's caller lines. (P43)
- A goal stated as a whole-query delta (the sort query minus the same query without `ORDER BY`) is split by phase before any part of it becomes a fix request: `perf record -e instructions:u -c 10000000 --call-graph dwarf,32768` on the release SA run, each sample classed by the functions on its stack (release inlines static phase functions such as `sort_inphase_sort` and `sort_exphase_merge` into `sort_listfile`, so a phase is told by what it calls: `sort_run_sort` below it is the in-buffer sort, a comparator outside it the merge), and the part outside the code the PR touches gets its own number in the comment, named by what it is and measured against a base query that keeps everything but that work (a derived table kept by `/*+ NO_MERGE */`, its two scans checked with `;plan detail`, because a `LIMIT`-only derived table is merged and its LIMIT becomes an `inst_num()` term), so the request names only what the PR's code can change. (P44)
- A fix direction a review proposes with an expected effect is first run on the real values, by a script over the table's data that reproduces the code's procedure and matches the current code's measured count, and the comment quotes the simulated numbers with that basis, never a prediction; a proposed skip condition also runs on the shape the PR's own goal names with the condition's action inside the load (a periodic reclaim that resets its baseline while the load still holds the memory it frees afterwards). (P45)
- An isolation TC PR has no `just ctp` runner (ctltool runs only inside host CTP), so its evidence is a two-session csql run of each case's statements on the CI tarballs of the engine commit and its parent, timing how long the other client's DML waits; the failing list QA reports is not the set of affected cases, because QA reruns a failed isolation case up to 4 times (`testcase_retry_num=4`) and ctltool writes client outputs in completion order, so a case whose DML now ends together with the sleeping SELECT passes by race; find those by the same timing over every same-shape case of the suite. (P46)
- A counter delta a comment quotes (`cubrid plandump` Fix/Unfix, perfmon statistics) is recorded with every counter that feeds the same total (Lookups, Hits, Inserts beside Fix and Unfix) and quoted on runs where only the path the PR changes differs, because a run that inserts or misses adds another path's offset (`xcache_insert ()` starts a new entry at fix count 1 without counting a fix), which reads as an imbalance develop also has. (P47)
- A writer that picks one of two encodings by a cheap count (differing words, nonzero bytes) is checked per record against the stored length of both encodings, logged by an instrumented build, on rows where one encoding leaves sparse differences and the other dense ones (numeric columns against strings, each misaligned by the header growth): a log-size A/B over string-only rows ranks both counts the same way as LZ4 and shows nothing. (P49)
- A writer decision whose early returns skip its check (a probe, a count) is run on one shape per early return, read off the code's conditions, besides the shapes the earlier rounds found: a fix that closes those shapes leaves another guard's skip untested, and the earlier shapes' sizes show nothing. (P51)
- A correctness fix an increment adds to a shared decision path for one consumer (a key comparison that gives a duplicate-dropping merge an exact code) is measured on the queries that do not need it, against a build that confines the fix to its consumer, because its cost lands on every query through that path while its reason holds for one. (P52)
- Before a review of a PR that rewrites a sort or merge path is posted, the head's optdebug build runs the existing sql directories whose cases drive that path through parallel worker runs under CTP's `test_mode` (`just ctp sql` on those directories, such as `_36_guava/cbrd_27802`), because the review's own probes do not reach every worker-run merge state. (P53)
- A change that replaces comparator calls with a cheaper decision structure (offset-value codes, a tree of losers, a key prefix) is judged by the instructions of the whole phase against develop, not by the calls it removes: count the structure's decisions with uprobes, divide the self time of its own functions (perf record with dwarf call graphs) by that count, and compare that cost per decision with develop's comparator call on the same key, because a decision that costs more than the comparison it replaces makes the phase slower while every call count falls. The develop side is a develop build on the same database: a baseline made by switching the structure off inside the PR build keeps the PR's other changes (a wider merge fan-in) and is not develop. (P50)
- A TC case whose header says it runs on a plan an earlier run cached (without trace, with other bind values) is checked against every earlier statement of the file with the same text apart from `/*+ recompile */`, which the XASL cache key leaves out, so a recompile of that text replaces the entry and its clones; the precondition is shown on the pre-fix build, where the case must hit the defect the precondition exists for (its assert or wrong result), never by a pass on develop. (P62)
- A TC case added in a later round to guard a defect found on an earlier head of the same PR runs on that earlier head's build (its CI tarball), where it must fail, and its plan there is read with trace: a case appended after statements that create an index or update statistics runs on the plan they leave (a covering index scan that skips the sort), which can step around the path the defect is on, so a pass on the fixed head or on develop proves nothing; a fix the review proposes is run the same way (adhoc tree, both builds) before it is posted. (P63)
- A read-ahead or prefetch PR's cold-cache gain is measured on a layout where the pages it hints lie contiguous on disk (one large column, rows in insert order) beside the layout its author measured, against develop and the feature turned off: the kernel's own readahead already reads a contiguous run, so the hint gains only where the pages it names have gaps and costs its look-ahead everywhere else, cold included; a proposed fix for that cost runs on both layouts before it is posted. (P64)
- A TC author's question to the engine developer whether a TC's data may shrink (the writing rules send a scenario change to the developer of its issue) is answered with a run, not an opinion: a shrunken copy in an adhoc tree runs on a pre-fix and a develop build, and the developer consents when the same cases still show the threshold path in their traces with a margin over the threshold (`show heap capacity` pages), the pre-fix build still fails at least the same cases and every develop twin matches; the reply quotes the pages, the case sets and the time of both sizes beside the per-case CI time read from a gha-ci `summary_info`. (P66)
- A TC PR that changes how a shell case detects a failure (the error check or the wait condition before a verdict) is also run on a negative-control copy that forces that failure (an unpushed commit run with `TC_REF=<sha>`, as in `cubrid-tc-author` P5), because the case passes on the fixed build and fails on the pre-fix build without reaching the changed branch; what the PR body says about the old and the new behavior in that failure (how long the old wait lasted, what it saw) is read off the copy's logs, and a claim they contradict becomes a finding. (P65)
- When the gha-ci archive holds no pre-fix tarball for a TC PR that extends the TC of a merged fix (the archive keeps develop builds from 2026-11-20 on), the fail-before build is the latest develop with only the fix's guard reverted (a mutant in its own worktree, built release, its conf replaced by the factory conf of the same sha), never an install another session owns: a run of the PR's file on it must fail exactly the queries the guard covers while every twin and positive control matches the answer, and it judges shapes a historic pre-fix build cannot run because of another defect fixed later. (P67)
- A fact about VM daily that a shell rule or a review depends on (a kernel setting such as `kernel.yama.ptrace_scope`, a permission, a tool on the machines) is read off QA's daily results instead of being left unknown: the VM daily verdicts of a TC that ends NOK when the fact does not hold, in QA's results DB `qaresu` (`shell_main` category `shell` and `shell_debug`, `shell_items.env_node` and `test_result`), counted per machine; `shell_items` is filtered by `main_id` from `shell_main`, because a scan on its `case_file` or `end_time` alone runs past 120 s. (P69)
- A fix a review proposes is tried without a full engine build when it touches one or two `.c` files: those files, compiled with the release `cubridsa` flags of `compile_commands.json`, are linked into one shared object and put in front of the CI tarball's library (`LD_PRELOAD=<fix.so>:<install>/lib/libcubridsa.so.11.5 csql -S`, set for csql alone, never for `perf` or `bash`), the unmodified files built the same way are the control, and the comment says it ran serial only. (P70)

Completion: every Expected Result row and every TC scenario row has evidence (CI, the author's attached result, or a run), and the Runtime Verification section names each source with its build sha, build type and testcase ref.

### Step 3d: TLA+ Verification (concurrency-touching PRs)

TLA+ verification covers only an engine PR whose diff changes state that two or more threads, processes or transactions share, or the order in which they act on it — latches, locks, mutexes and atomics, MVCC and vacuum, parallel query workers and what they share with the leader, the page buffer, WAL, recovery and crash paths, cross-thread state machines, shared caches; every other engine PR (single-thread query semantics, parser and optimizer, type and domain decisions, error messages) skips Step 3d, and its TLA+ section reads `해당 없음` with the diff fact that places it outside. (P39)

A covered PR is verified in TLA+ with the `cubrid-tla` skill (invoke it with the Skill tool) before the report is written. The model lives in `.claude/review/PR-<NUMBER>/tla/<slug>/` and is built from the PR head the review reads, not from the PR description.

- **Claims** come from the JIRA body and attachments, every linked issue that specifies the same behavior, and every coverage claim of the PR description; the change's own correctness conditions (no leak, no lost error, latch and lock order, deadlock freedom) are claims too.
- **Fail-before / pass-after in the model.** For a fix, the merge-base behavior is a mutant: the JIRA defect must appear as a violation on it and not on the head variant. For a feature, each guard, ordering and check the PR adds gets a mutant.
- **Gate.** The step passes when `tools/tla/tla-check <dir>` prints `RESULT: OK`, its trace cfgs included (`cubrid-tla` TRACE.md).
- Step 3d passes only with trace validation, for every PR it covers: an instrumented build of the PR head records runs the model accepts and a corrupted run it refuses (`cubrid-tla` P50). (P28)
- **Findings.** A head-variant counterexample whose every step maps to the PR head's code is a Blocking finding once a runtime run reproduces it (Step 3c), and a Question finding carrying the mapped trace until then. A mutant the head's properties do not reject — a guard the PR adds whose removal breaks nothing — is a Question finding ("이 조건이 없으면 어떤 경우가 깨지나요?") unless a claim the model lacks explains it, in which case the claim is added. A JIRA claim the head variant violates is `미충족` in the JIRA -> Engine PR table.

The report's TL;DR label is `Blocking` or `작성자 확인 필요` while TLA+ verification is 실패 or 미완, and the engine PR's review event is never Approve then.

- Step 3d is done when `tools/tla/tla-check` prints `RESULT: OK` on the PR's model, not when the model is written: the review runs TLC with its mutants and witnesses, the Apalache inductive check (TLC's where Apalache cannot type IndInv), and the TLAPS proof on tlapm 1.6.0-pre only when the user explicitly asked for one (`cubrid-tla` P45, P46, P48), and a TLA+ section filled before that run says 미완. (P27)

Completion: the `## TLA+ Verification` section is filled from the skill's report block, with the spec directory, every claim's result, mutants, bounds, trace validation, and the `RESULT:` line of the final run.

### Step 4: Filter

Drop findings that are:

- **Pre-existing** (not introduced by this PR)
- **Already raised** in existing PR comments
- **Stylistic** (formatting, naming) unless CLAUDE.md mandates it — but **never drop Step 3b sanity findings** (comment hygiene, license headers, include order, etc.); those exist precisely because CI does not catch them
- **On unmodified lines**
- **Out of the PR's stated scope** — don't critique the design of code the PR didn't intend to change, even if the diff exposed it
- On a PR that undoes what an earlier change broke, a finding is compared first against develop's answer on the equivalent plan; the same answer on develop is "pre-existing, out of scope" — unless the PR's own change adds a new way into that defect, or the fix the user asked for is not real without it, in which case it is fixed in the PR at the root. (P12)
- A PR that turns off a develop optimization (the statistics/index aggregate evaluation, a count-only scan, the parallel scan, the page batch) to give a shape a value it already lacked before the regressing commit is a Blocking finding: measure develop against the head on that shape (release build, wall time on the perf servers, `perf stat -e instructions:u` only for a serial shape) and ask to keep develop's path, with the value left to its own issue; only the exclusion that undoes the regression itself stays. (P29)
- Before calling a changed row order a defect, cite what the SQL standard, vendor docs and the CUBRID manual guarantee (for CONNECT BY: parent-then-children only; root and sibling order is not), confirm the guaranteed part still holds, and downgrade to a request that the JIRA spec record the order change and the TC answers follow. (P11)
- CUBRID builds no Windows target from guava (11.5; CBRD-26051 removed the CircleCI and Jenkins Windows jobs), so a Windows link or API limit is a finding only for a backport to a pre-11.5 branch — check the target branch first. (P7)

Every surviving finding needs a code snippet or diagnostic as evidence.

### Step 5: Write the Report

1. **Draft the TL;DR + Summary first.** Write the verdict label and conclusion before the body — this forces a clear stance and reveals whether the rest of the report supports it.
2. **Write Findings tightly.** One sentence per item. Group as Blocking / Non-blocking / Questions, omitting any subsection that has no items. If no category has any items, replace the section body with a single `없음` line and omit all three subsections.
3. **Fill 문제 판정, JIRA -> Engine PR, develop 대비 달라지는 것, TC PRs, TLA+ Verification and Runtime Verification** per Step 2b, Approval Criteria, Step 3 (P59), Step 3d and Step 3c. Omit JIRA -> Engine PR only when there is no JIRA ticket; add Existing Comments only if useful.
4. **Check section skeleton.** Before saving PR-<NUMBER>-report.md, check its ## headings in exact report-template.md order (## Summary, ## Findings, ## 문제 판정, ## JIRA -> Engine PR, ## develop 대비 달라지는 것, ## TC PRs, ## TLA+ Verification, ## Runtime Verification, ## Existing Comments — omitting only ## 문제 판정 and ## JIRA -> Engine PR when there is no ticket or the PR changes only TCs and ## Existing Comments when none are unresolved) so long reviews or context compaction never drop or rename a required section. (P36)
5. **Save** to `PR-<NUMBER>-report.md` in the repo root (or cwd).
6. **Print** five things so the user can sanity-check the call at a glance: (1) the saved file path, (2) the verdict label extracted from the TL;DR (`Blocking` / `Non-blocking` / `작성자 확인 필요`), (3) the TL;DR sentence(s) without the label prefix, (4) the problem verdict and the JIRA and TC verdicts, (5) the TLA+ verdict with its `RESULT:` line, or `해당 없음` with its diff fact.

## Example Output

A finished ~40-line report is in `example-report.md` — a shape anchor, not a template to fill out verbatim.

## Mandatory: Self-Grill the Review (`domain-modeling`)

Every review report goes through a self-grill before anything is rendered for posting: the reviewing session works the design tree below itself, as a reviewer better than the human one would (AGENTS.md), weighing what serves CUBRID and its developers, and asks the user only a decision that is theirs as owner. Single-pass reviews drift toward weak evidence ("might be wrong" hedges), pre-existing-issue leakage, mis-scoped findings, and verdicts that don't match the findings. The grill is where the reviewer's decisions get made.

Run it with the `domain-modeling` discipline (Skill tool) for terms; the `grilling` interview loop with the user runs only when the user asks to be grilled in the message that triggered this skill.

- **Design tree**: the reviewer's decisions.
  - For each finding: keep, drop, severity, wording.
  - The JIRA -> Engine PR verdict, the TC verdict and the TLA+ verdict.
  - Each claim of the TLA+ model (a claim is never dropped or weakened to get a pass, except a narrowing P41 leaves to the reviewing session) and each fairness or environment assumption it needs.
  - The review event for the engine PR and for each TC PR (Approve / Comment / Request changes).
  - What gets posted.
- **Rounds**: settle each round's frontier at once, numbered, each decision with the SQL or code it hinges on. A verdict question waits until the findings it depends on are settled.
- **Facts and decisions are yours**: what the code does, what CI showed, whether a scenario reproduces — look it up or run it (Step 3c) — and every technical call the tree holds.
- **domain-modeling**: when a round settles a term (a CUBRID-internal concept the report glosses, or review vocabulary such as TC PR), write it to the repo's `GLOSSARY.md` at once if the repo has one. That file is a glossary only.
- **Review angle** (check every round):
  - each finding has file:line evidence with no hedging,
  - nothing pre-existing, CI-caught or out of scope leaked in,
  - the TL;DR label matches the findings,
  - both approval tables have evidence in every row,
  - the TLA+ section names its spec directory, bounds and final `RESULT:` line, every claim has a killing mutant, and no counterexample is unclassified (or reads `해당 없음` with the diff fact that places the PR outside Step 3d),
  - the length budget holds,
  - no emoji or non-BMP characters,
  - every CUBRID-internal term is glossed on first use,
  - every blocking finding states defect -> cause -> impact,
  - every sentence has an acting subject and a concrete verb; no evaluative word, label prefix or unverified hedge; every number carries its default, build or row count (Plain Language, voice-guide 1b).

Completion: the frontier is empty. Then revise the report in place, drop what the self-grill dropped, and fill the `**리뷰 결정:**` header line.

## Step 6: Render Post-Ready Comments (voice-guide)

After the self-grill finalizes `PR-<NUMBER>-report.md`, convert the surviving findings into review comments a CUBRID maintainer could paste as-is, following `voice-guide.md`. Save them to `PR-<NUMBER>-comments.md` in the same `PR-<NUMBER>/` directory, with one section per PR that gets a review (the engine PR and each TC PR). Put the review event (Approve / Comment / Request changes) above each section's bodies as metadata, never inside a body. Do **not** auto-post to GitHub — posting is outward-facing and requires explicit user confirmation, except in an orchestrated work session, which posts what it settled (P41). After saving, print the comments file path.

Mapping from report to comments:

- Each **Blocking / Question** finding -> one comment. Lead with `file:line` (inline target), then a 1-3 line body ending in a human reviewer ending: a real bug is short and assertive (`~해야 하는 것으로 보입니다`), a doubt is a question (`~지 않나요?`), a proposal is a suggestion (`~는 어떨까요?`). Cite an existing function / macro / pattern instead of explaining abstractly; attach a short reproducible SQL or a ` ```suggestion ` block when it helps.
- Each **Non-blocking** finding -> a comment; `NIT:` is the only severity label allowed in comment bodies, and `NIT:` labels only a trivial item (a stray blank line, a typo, a naming nit); a Non-blocking finding with substance — a coverage gap, a description claim the code contradicts — carries no label and is written in the suggestion voice (`~는 어떨까요?`). (P18)
- **Existing Comments** the report listed as unresolved: do **not** re-post a near-duplicate. Note in `PR-<NUMBER>-comments.md` that they should be answered as a reply on the existing thread instead.
- Optional top-level comment: one short paragraph summarizing the PR in plain human tone (no `##` headers, no verdict label, no lane / meta terms), followed by `확인 부탁드립니다` and `추가로 논의가 필요해 보이는 항목` groupings for documentation / scope items. Requests about the JIRA ticket (linking a duplicate, recording a regression cause) go here as asks to the author; this skill never writes to JIRA.
- On another team's PR, missing JIRA attachments (`design.md` / `test.md`), a missing regression TC and absent CI stay out of the post-ready comments by default — they are recorded in the local report's tables, and the session leaves them unposted. (P19)
- When a reviewer proposes a different architecture as a follow-up, the reply states the principle the PR protects, says the structure is open under that principle, and closes with "이슈로 올려 <reviewer>님께 assign, 검토 부탁" — no commitment to implement; the user decides whether to file it. (P20)
- When the user says a posted comment looks cut off, first establish the client they read it on (GitHub's Android app clips paragraphs that hold inline code), report server-side integrity as its own fact ("stored in full"), and write phone-read text as plain paragraphs without inline code or bold. (P21)
- Fetch PR comments with gh api --paginate so reviews past page 1 are never truncated; when routing findings to a local peer session (such as hc send) instead of GitHub, inspect the peer's worktree read-only (git -C <peer> log, status -s, diff) and re-check paginated PR comments first so already-fixed, in-flight or externally-reported items are not duplicated. (P35)
- A measurement table in a posted comment states the exact SQL expression of every row, and a row whose shape differs from the header's generic form gets its own expression: the author re-measures what the comment says, not what the reviewer ran. (P42)
- A review or reply body that names a PR or issue of another repository writes it as `<owner>/<repo>#<n>` (`CUBRID/cubrid-testcases-private-ex#5891`), never a bare `#<n>` or `private-ex #<n>`: GitHub links a bare number to that number in the repository the body is posted in. (P61)

Before saving, run the `voice-guide.md` Section 7 self-checklist (no English headers in bodies, no `Why:` / `Fix:` labels, every comment ends in a human ending, identifiers English, only `NIT:` as a label, no emoji / `LGTM` / `Strongly recommend`, no lane / meta terms, no comment body over 6 lines).

Posting, once the user confirms: one review per PR, with `commit_id` set to that PR's head SHA. Right before posting, every PR's head is fetched again: a moved engine head is compared by `git range-diff` and an identical patch is posted at the new head with `commit_id` updated, while a moved TC head is re-read and a finding it already fixed is dropped and the event recomputed (an evidence-backed Approve needs the new answer run); a head that moved by merging develop is also compared by its effective diff (old merge-base..old head against new merge-base..new head), because `git range-diff` leaves merge commits out and with them the conflict resolution. (P25) Each inline `line` must sit inside a diff hunk of that PR (`side: "RIGHT"` for added lines). Write the payload under `.git_ignored_dir/scratch/pr<NUMBER>/`:

```bash
gh api -X POST repos/<OWNER>/<REPO>/pulls/<N>/reviews --input <payload.json>
# payload: {"commit_id": "<head sha>", "event": "APPROVE|COMMENT|REQUEST_CHANGES", "body": "<top-level>",
#           "comments": [{"path": "<file>", "line": <n>, "side": "RIGHT", "body": "<comment>"}]}
```

## Replying on your own PR

The same skill serves when a CUBRID reviewer comments on the user's PR and the user asks for replies or for the review to be acted on.

- Replies on the user's own PR follow `voice-guide.md` (§1b tone): Korean, identifiers in backticks, actor-subject sentences, results with build and row counts (`debug 빌드: … / release 빌드: …`), no `문제:`/`원인:` labels, no evaluative words, no emoji, ending on a fact or a question; when the user finds an explanation hard to follow, go one decision at a time with the actual SQL. (P22)
- A review the user pastes is not turned straight into fixes: every finding is checked statically at the reviewed SHA and at runtime, and reported with verdict, measurement, the intent behind the code (which decision, which ticket) and what was missed then, before any edit. (P23)
- A reviewer-suggested assert goes in its own commit and is gated by optdebug CTP; one that fires is removed and the reply quotes the SQL case; no assert is added to develop-origin behavior the PR only moved (reply "develop 에서도 나는 동작, 별도 이슈"); every accepted change keeps develop's error code and message. (P24)
- Decisions on what to change are the session's, made with the evidence above and reported; replies are posted by the session, one review per PR with `commit_id` at that PR's head SHA (Step 6).
- A reply on the user's own PR opens with `@<login>` of the reviewer whose comment it answers (the thread's first comment, or the review whose body it answers), so the reviewer is notified that the answer is there; a reply round that answers several reviewers tags each in their own threads. Replies already posted without the tag are not edited (an edited mention notifies nobody): one PR comment tags each reviewer who has not reviewed since, naming the head and how many threads were answered. (P68)
