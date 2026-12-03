# cubrid-pr-merge — pitfalls

Incidents behind this skill's rules (ADR 0033).

### P1 — a conflict with develop is synced before anything else
- Rule: bring develop in through `cubrid-pr-sync` (its Overlap path: local merges in the PR's worktree, intent check, `-fsyntax-only` of the changed TUs), push, and post `/run all`: the old green belongs to the old head.
- Applies at: Loop, step 0
- Case (2026-12-03, #8867): the skill was invoked on a PR at `mergeStateStatus: DIRTY` with every check green from the old head; the first version had no step for it, and the user merged develop and posted `/run all` by hand.
- Source: first run of the skill, PR #8867

### P2 — N of N unrelated runs proves an always-failing case
- Rule: the case is in `failed.list` of every finished full shell/sql run of unrelated PRs since it appeared (at least 5 runs, N of N) and its engine commit is an ancestor of this head
- Applies at: Triage
- Case (2026-12-03, #8867): shell cbrd_28270 and cbrd_27494, added to TC develop on 12-02 and 12-03, failed in all 7 finished full shell runs of other PRs; a local develop-build reproduction would have added an hour and no information.
- Source: first run of the skill, PR #8867

### P3 — a lone failure the diff cannot reach gets one plain rerun
- Rule: the case fails in no other run, and it exercises nothing the PR's diff can reach (a broker parameter case against a parallel scan fix) — read the failing check in the shard's `feedback.log`
- Applies at: Triage
- Case (2026-12-03, #8867): shell cbrd_25369 (broker NET_BUF_SIZE, one fetch count read 0) failed only in this PR's run out of the last 120; the first table defaulted it to engine-caused and would have stopped a parallel scan PR. The rerun on the same head passed.
- Source: first run of the skill, PR #8867

### P4 — a rerun's green is read from its own run
- Rule: a `/run rerun` reports under a new run id (the URL in `gh pr checks`), and its `<suite>/plan/split.meta` must show this head's `sha`, the bot branch tip in `tc_sha`, and `rerun_failed=` the earlier failure count; `plan/cases.list` names the cases it ran.
- Applies at: Loop, step 4
- Case (2026-12-03, #8867): `/run rerun 47037272552` reported as run 47060167211 with `total=1` (the two excluded cases were gone from the bot branch), `rerun_failed=3`, `tc_sha=4019c708b`.
- Source: first run of the skill, PR #8867

### P5 — a QA Scenario the issue already carried is replaced and reported
- Rule: The script's `before:` line shows the QA Scenario the issue carried; when it differs from the computed one, the computed one is written and the final report says what it replaced.
- Applies at: Procedure, Jira
- Case (2026-12-03, CBRD-28489): the issue carried `Required` while both TC PRs were closed empty; the script wrote `Not Required` and the change was visible only in its before/after lines.
- Source: first run of the skill, PR #8867

### P6 — a core's stack decides before the failure rate
- Rule: A failed shell case with a core is judged by the core's stack before by how rarely it fails: the `CORE ANALYZER` block of `<suite>/shard/<nn>/artifacts/feedback.log` carries its `SUMMARY` line and frames, and a frame in a function the PR changed makes it engine-caused even when the case failed in 1 of 50 runs.
- Applies at: Triage
- Case (2026-12-03, #8887): five shell cases failed only in this PR's run out of the last 50 full shell runs, which reads like five suspected flakes. Each had a csql core in `parser_generate_xasl_pre ()`, a function the head commit changed: a use-after-free that crashes only when the freed block was reused. A plain rerun would have passed some of them and merged the crash.
- Source: second run of the skill, PR #8887
