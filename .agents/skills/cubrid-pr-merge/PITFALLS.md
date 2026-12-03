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

### P7 — a wake-up due after the idle compaction does not fire
- Rule: A wait on CI is a `ScheduleWakeup` of 2700 s, never 3600 s, plus a `run_in_background` script that polls `gh pr checks` and exits when no `gha-ci: test_*` check is pending: the harness compacts an idle session about 55 minutes after its last turn, and a wake-up due after that compaction did not fire.
- Applies at: Loop step 2
- Case (2026-12-04, #8887): a 3600 s wake-up was scheduled at 23:03:11 for 00:02:00. The session was idle from 23:04:56; the harness compacted it at 23:59:16 (`Compacted while idle, before the prompt cache expired`) and the transcript's `session_cron_carry` record of that moment still held the wake-up, while the next one at 00:01:17 held none. No `scheduled_task_fire` came at 00:02:00; the user noticed at 00:02:54. The earlier 3600 s wake-up of the same session (19:42:00) fired one second late, with no idle compaction before it.
- Source: second run of the skill, PR #8887

### P8 — a TC merged ahead of its open engine PR reads as a flake in the run counts
- Rule: A case that fails in most but not all runs of other PRs is checked for a sync mismatch before it is called a flake: `git log origin/develop -3 -- <case dir>` in the TC repo names the PR that last touched the case or its answers, and when that key's engine PR is still open (`gh pr list -R CUBRID/cubrid --search "<CBRD key> in:title" --state all`) the case fails on every branch that took the TC commit and passes on the branches that have not, so the run counts alone read as a flake.
- Applies at: Triage
- Case (2026-12-04, #8887): shell `cbrd_27240` failed in 17 of 24 and `cbrd_26111` in 18 of 28 full shell runs of other PRs, and both were first recorded as flakes for a plain rerun. `git log origin/develop -- <dir>` showed private-ex #5352 (54c519247, merged 2026-12-03) adding the cbrd_27240 case and a `max_prepared_transactions` line to five cbrd_26111 answers, while its engine PR #8886 (CBRD-27240) was open and the parameter was on no engine develop commit. Both failed on the develop archive 4f8ad702f2 with TC develop as well. They were excluded before the rerun was posted; a plain rerun would have failed them again and cost one more pass.
- Source: second run of the skill, PR #8887

### P9 — a watcher started right after `/run rerun` sees the old run's finished checks
- Rule: After a `/run rerun`, the background watcher waits for the `gha-ci: test_*` checks to point at a run id other than the one just rerun and then for none to be pending: the checks keep the old run's result until the rerun's plan reports, so a watcher that only waits for "none pending" exits at once.
- Applies at: Loop step 3
- Case (2026-12-04, #8887): the first watcher's condition was "4 test checks, none pending". At 02:27:29, 23 s after `/run rerun 47122424038`, the four checks still showed that run's results (2 fail, 2 pass, 0 pending); they turned to pending under run 47162740439 by 02:32. The watcher for the rerun therefore counted the test_sql and test_shell checks still pointing at the old run id and exited only when that count was 0 with nothing pending.
- Source: second run of the skill, PR #8887
