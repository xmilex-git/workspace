# ci-test-result-handle — pitfalls

Incidents behind this skill's rules (ADR 0033). The entries moved here on 2026-12-06 from the skills that handled CI results before this one; each keeps its old number in a `Moved from` line.

### P1 — N of N unrelated runs proves an always-failing case
- Rule: the case is in `failed.list` of every finished full shell/sql run of unrelated PRs since it appeared (at least 5 runs, N of N) and its engine commit is an ancestor of the engine the run tested (`git merge-base --is-ancestor <commit> <head>`, or `<E>`)
- Applies at: Triage
- Case (2026-12-03, #8867): shell cbrd_28270 and cbrd_27494, added to TC develop on 12-02 and 12-03, failed in all 7 finished full shell runs of other PRs; a local develop-build reproduction would have added an hour and no information.
- Case (2026-12-14, ADR 0093): gha-ci began testing each `/run` merged with develop (CUBRIDQA-1741, CUBRID/cubrid#9144) and the bot began merging TC PRs after the engine PR (CUBRIDQA-1742, CUBRID/cubrid#9130); a merged run tests the head merged with E, so a commit in E but not in the head is in the tested engine.
- Source: first run of the skill, PR #8867
- Moved from: cubrid-pr-merge P2 (2026-12-06)

### P2 — a lone failure the diff cannot reach gets one plain rerun
- Rule: the case fails in no other run, and it exercises nothing the PR's diff can reach (a broker parameter case against a parallel scan fix) — read the failing check in the shard's `feedback.log`
- Applies at: Triage
- Case (2026-12-03, #8867): shell cbrd_25369 (broker NET_BUF_SIZE, one fetch count read 0) failed only in this PR's run out of the last 120; the first table defaulted it to engine-caused and would have stopped a parallel scan PR. The rerun on the same head passed.
- Case (2026-11-20 → 12-05, gha-ci shell): `_37_elderberry/.../cbrd_27780` NOK in 6 of about 36 runs of unrelated PRs and 2 of 28 later ones, passed on rerun of 44693982637, never reproduced locally (develop 030b650ff optdebug, 9 parallel copies OK); `cbrd_23842_cdc/ddl/view/view03` NOK in 3 of 109 runs (CDC misses the last DDL), local OK: both flakes.
- Case (2026-10-06, PR 8022 run 37168626427): sql `_06_optimizing_limit/_01_no_data_filter` is a TC defect, not a flake of the PR: its ORDER BY-less `limit 2,8` subqueries depend on heap placement, and one zero-wait latch conflict in bestspace `L1_fix` at insert puts one row on a new page (forced in gdb on develop 15e7dc8b5: the exact CI rows). Harness: `.git_ignored_dir/scratch/nodatafilter-repro/`.
- Source: first run of the skill, PR #8867
- Moved from: cubrid-pr-merge P3 (2026-12-06)

### P3 — a rerun's green is read from its own run
- Rule: a `/run rerun` reports under a new run id (the URL in `gh pr checks`); its check descriptions name the original run's `merged develop <E>`, the `[checkout]` line of each TC repository in `<suite>/plan/checkout` shows the `tc/pr-<N>` tip merged with the pin row's TC commit, and `plan/split.meta` shows `rerun_failed=` the earlier failure count; `plan/cases.list` names the cases it ran.
- Applies at: Read the run, step 4
- Case (2026-12-03, #8867): `/run rerun 47037272552` reported as run 47060167211 with `total=1` (the two excluded cases were gone from the bot branch), `rerun_failed=3`, `tc_sha=4019c708b`.
- Case (2026-12-14, ADR 0093): gha-ci began testing each `/run` merged with develop (CUBRIDQA-1741, CUBRID/cubrid#9144) and the bot began merging TC PRs after the engine PR (CUBRIDQA-1742, CUBRID/cubrid#9130); `split.meta` lost `tc_sha` and `tc_branch`, and the tested TC and CTP commits moved to `plan/checkout` (`[checkout] cubrid-testcases @ tc/pr-121 d3d0ca0391… + develop bf9f19cd8f… -> be873b0edc…`); a rerun keeps the original E, TC pin and CTP and takes only the PR's side at its tip.
- Source: first run of the skill, PR #8867
- Moved from: cubrid-pr-merge P4 (2026-12-06)

### P4 — a core's stack decides before the failure rate
- Rule: A failed shell case with a core is judged by the core's stack before by how rarely it fails: the `CORE ANALYZER` block of `<suite>/shard/<nn>/artifacts/feedback.log` carries its `SUMMARY` line and frames, and a frame in a function the PR changed makes it engine-caused even when the case failed in 1 of 50 runs.
- Applies at: Triage
- Case (2026-12-03, #8887): five shell cases failed only in this PR's run out of the last 50 full shell runs, which reads like five suspected flakes. Each had a csql core in `parser_generate_xasl_pre ()`, a function the head commit changed: a use-after-free that crashes only when the freed block was reused. A plain rerun would have passed some of them and merged the crash.
- Case (2026-12-05 → 12-07, shell `_06_issues/_15_1h/bug_bts_14565`): NOK in 54 of 324 full shell runs of unrelated PRs since CBRD-27358 (#8815, 12-03) and passing on `/run rerun`, which reads as a flake; the csql core's stack (`sm_ch_name` assert / `is_label_allowed` under `sensitivity_label_drop_of_dropped_class`, or the planner's freed `_db_class`) is a develop defect, filed as CBRD-28653: a DROP that loses a deadlock to `UPDATE STATISTICS ON ALL CLASSES` reads the class it freed.
- Source: second run of the skill, PR #8887
- Moved from: cubrid-pr-merge P6 (2026-12-06)

### P5 — a wake-up due after the idle compaction does not fire
- Rule: A wait on CI is a `ScheduleWakeup` of 2700 s, never 3600 s, plus a `run_in_background` script that polls `gh pr checks` and exits when no `gha-ci: test_*` check is pending: the harness compacts an idle session about 55 minutes after its last turn, and a wake-up due after that compaction did not fire.
- Applies at: Waiting
- Case (2026-12-04, #8887): a 3600 s wake-up was scheduled at 23:03:11 for 00:02:00. The session was idle from 23:04:56; the harness compacted it at 23:59:16 (`Compacted while idle, before the prompt cache expired`) and the transcript's `session_cron_carry` record of that moment still held the wake-up, while the next one at 00:01:17 held none. No `scheduled_task_fire` came at 00:02:00; the user noticed at 00:02:54. The earlier 3600 s wake-up of the same session (19:42:00) fired one second late, with no idle compaction before it.
- Source: second run of the skill, PR #8887
- Moved from: cubrid-pr-merge P7 (2026-12-06)

### P6 — a TC merged ahead of its open engine PR reads as a flake in the run counts
- Retired rule (ADR 0093): A case that fails in most but not all runs of other PRs is checked for a sync mismatch before it is called a flake: `git log origin/develop -3 -- <case dir>` in the TC repo names the PR that last touched the case or its answers, and when that key's engine PR is still open (`gh pr list -R CUBRID/cubrid --search "<CBRD key> in:title" --state all`) the case fails on every branch that took the TC commit and passes on the branches that have not, so the run counts alone read as a flake.
- Applies at: Transition (Triage until the switch)
- Case (2026-12-04, #8887): shell `cbrd_27240` failed in 17 of 24 and `cbrd_26111` in 18 of 28 full shell runs of other PRs, and both were first recorded as flakes for a plain rerun. `git log origin/develop -- <dir>` showed private-ex #5352 (54c519247, merged 2026-12-03) adding the cbrd_27240 case and a `max_prepared_transactions` line to five cbrd_26111 answers, while its engine PR #8886 (CBRD-27240) was open and the parameter was on no engine develop commit. Both failed on the develop archive 4f8ad702f2 with TC develop as well. They were excluded before the rerun was posted; a plain rerun would have failed them again and cost one more pass.
- Case (2026-11-20, private-ex `cbrd_27863`): the TC bounded a dba CAS login at 8 server requests (CBRD-27863, #8447); CBRD-27445 (#8337) adds a challenge and response per login, so develop sends 10 and every head with #8337 failed. The bound went to 10 in private-ex #5063 (881b221ae); a branch cut before it fails on the bound, not on the PR.
- Source: second run of the skill, PR #8887
- Moved from: cubrid-pr-merge P8 (2026-12-06)

### P7 — a watcher started right after `/run rerun` sees the old run's finished checks
- Rule: After a `/run rerun`, the background watcher waits for the `gha-ci: test_*` checks to point at a run id other than the one just rerun and then for none to be pending: the checks keep the old run's result until the rerun's plan reports, so a watcher that only waits for "none pending" exits at once.
- Applies at: Waiting
- Case (2026-12-04, #8887): the first watcher's condition was "4 test checks, none pending". At 02:27:29, 23 s after `/run rerun 47122424038`, the four checks still showed that run's results (2 fail, 2 pass, 0 pending); they turned to pending under run 47162740439 by 02:32. The watcher for the rerun therefore counted the test_sql and test_shell checks still pointing at the old run id and exited only when that count was 0 with nothing pending.
- Source: second run of the skill, PR #8887
- Moved from: cubrid-pr-merge P9 (2026-12-06)

### P8 — another PR's early TC is reverted on the TC branch, temporarily
- Rule: When a PR's CI fails on cases it did not break, the TEMP commit titled "[TEMP, revert before merge]" goes onto `tc/pr-<N>` after the sync (`cubrid-pr-sync`): it removes those cases (or takes the answers an open TC PR already fixed for them), its sha goes into the PR's state, `/run rerun <run id>` follows when the sync left the engine head where it was and `/run all` when it moved it, and it is undone with a `git revert` commit (no force-push) before the engine PR merges.
- Applies at: Temporary exclusion
- Case (2026-11-15, #8509, CMS cases of CBRD-27601): a develop sync of all three repos was proposed; the user: "tc쪽에 해당건들 revert하는 커밋 넣어서 테스트 run rerun으로 통과시키고 머지전에 해당 커밋빼고 머지하면됨."
- Case (2026-12-05, #8960 / #8938 / #8978): `_13_issues/_26_2h/cbrd_28239` failed on every head since CBRD-28345 because its TC develop answer predates the hash join trace; cubrid-testcases#4755 (draft) fixes the answer, and the CI results of all three PRs matched it with 0 diff lines. The TEMP commits took that answer instead of deleting the case (6e6984126 / 3bb3a8d1c / 12f99a707, one file each, made with a scratch index and `git commit-tree` so no peer worktree was touched), each proven by `just ctp sql _13_issues/_26_2h` on the PR's optdebug install with `TC_REF=<TEMP sha>` before the fast-forward push.
- Case (2026-12-14, ADR 0093, reversing "never a three-repo develop sync for this"): with gha-ci testing the merge with develop, the user: "temp 제외할때 sync 맞추고 run all/ run rerun 하고 엔진 머지 전에 그 커밋 빼야해". The TC PR is merged by the bot after the engine PR, so the revert is owed before the engine merge.
- Source: memory:ci-cross-pr-tc-nok-temp-revert
- Moved from: cubrid-pr-sync P7 (2026-12-06)

### P9 — a case that fails only in a one-shard rerun gets a full sql run
- Rule: A `/run rerun` runs every failed case's whole top-level directory in one shard (`par=1`, directories in name order), so a case that fails only there — it inherits session variables or server state from the directories ahead of it — is cleared by `/run sql sql_by_cci` (ten shards split by top-level directory), or for medium by `/run medium` (all eight directories in order), never by another rerun; read the rerun's `plan/cases.list` and the case in `failed.list` of recent full runs before calling it the PR's.
- Applies at: Triage
- Case (2026-12-05, #8937 / #8960): `_36_guava/cbrd_27510/cases/01_fetch_gate_probes` (`set @p = 0.5` → -1071 ER_SES_TOO_MANY_VARIABLES: the session already held the variables earlier cases set without DROP VARIABLE) and `_36_guava/cbrd_27379/cases/02_hash_join_mode` (spill `reversed: true`, RUNTIME FILTER without `off after`; cci too) failed in the four reruns whose one shard ran all ~2,010 `_13_issues` cases first (#8948 47468623816, #8960 47495176740, #8937 47499532362, #8878 47500858425), passed in the five reruns holding 0 or ~600 `_13_issues` cases, and in none of 207 finished full runs (`_13_issues` = shard 03, `_36_guava` = shard 09) showed these diffs; one failed `_13_issues` case alone made a 2,017-case rerun (47496842610). The 27379/02 NOKs of three full runs (47316871421, 47340609604, 47465847937) were other diffs of those PRs (predicate order 32 lines, pre-CBRD-28345 trace 938 lines), first misread as reruns.
- Case (2026-12-05, the same two PRs): `/run sql sql_by_cci` on the unchanged heads (#8960 run 47507039019 on TC 6e6984126, #8937 run 47507045914 on TC d6caf4fef) passed sql and sql_by_cci with 0 NOK over 17,994 / 17,990 cases each, `_36_guava` in shard 09.
- Case (2026-12-14, PR 9121 CBRD-28805): the one-shard medium rerun 49201487074 (`_02_xtests` alone, 444 cases, par=1) failed joins10 and joins12 on the order of two rows (joins10.sql has no ORDER BY), as PR 8940's one-shard medium rerun 49199340702 did; 0 of 118 full medium runs failed them. `/run medium` (run 49204023677, 975 cases, the eight directories in order) passed with 0 NOK.
- Moved from: cubrid-pr-sync P9 (2026-12-06)

### P10 — a new develop failure may already have its issue and its TC fix
- Rule: Before a local reproduction of a case that newly fails on develop, look for work already on it: `gh pr list -R CUBRID/<tc repo> --search "<case name>" --state all` and a JQL `text ~ "<case name>"` over the last two weeks, because the author of the commit that broke it may already have filed the issue and revised the case.
- Applies at: Triage
- Case (2026-12-07, develop dispatch 47364542508): shell `bug_bts_12516` failed in 12 of 84 full shell runs on heads with CBRD-28520 (eb4b7a676a), 0 of 79 without; two local A/B rounds (eb4b7a676a 2/2 NOK, a76b0c0f68 2/2 OK) and csql timings proved the slowdown, and the user then asked for a new JIRA issue and a TC PR. Both existed before the analysis started: CBRD-28679 (filed 12-07 11:59 KST by the author of CBRD-28520, naming bug_bts_12516, engine PR #8996) and private-ex #5513 (df23da82e, merged 13:05 KST), which revised the case.
- Source: work session ci-47364542508

### P11 — a green draft PR with no review was headed for 머지 준비 완료
- Rule: Then report: a draft engine PR is first made ready for review (`gh pr ready <N>`), and the PR is 머지 준비 완료 only when it is not a draft and has at least one APPROVED review (`gh api --paginate repos/CUBRID/cubrid/pulls/<N>/reviews`); otherwise it is "CI green, 승인 대기".
- Applies at: step 4 (required checks green)
- Case (2026-12-07): CBRD-28684's PR #9011 was opened as a draft with no reviewer, and its work session laid out its plan as CI result → develop sync → new-TC `/run` → '머지 준비 완료'; the orchestrator relayed that plan to the user, having told the session "머지는 '머지 준비 완료' 로 올리면 사용자에게 묻는다". Nothing on the path took the PR out of draft or waited for a review. The user: "머지를 어캐하냐? 스킬 개선해. draft 해제 및 리뷰 1건이상 받아야 머지 가능하게끔."
- Case (2026-12-14, ADR 0093): "its TC PRs stay draft until `cubrid-pr-merge`" left the rule; the bot opens TC PRs ready and merges them itself (P16).
- Source: the user, to the orchestrator session

### P12 — a PR left draft with no reviewer request
- Rule: Every PR of ours that leaves draft — the engine PR and each TC PR in either TC repo — gets `shparkcubrid` requested as a reviewer in the same step (`gh pr edit <n> -R CUBRID/<repo> --add-reviewer shparkcubrid`, checked in `gh pr view <n> -R CUBRID/<repo> --json reviewRequests`): he assigns the reviewers and leaves, or reviews it himself, so no other reviewer is picked at that step.
- Applies at: step 4 (required checks green)
- Case (2026-12-09): the user, to the orchestrator session: "그 pr을 draft->open으로 바꿀때, 앞으로 반드시 shparkcubrid 를 리뷰어로 지정하게끔 바꿔줘. 그럼 그 사람이 리뷰어를 지정하고 본인은 빠질거야. 아님 본인이 리뷰할수도있고. 이건 tc pr 전부 포함이야." Until then a green engine PR was made ready with no reviewer request (PR 9053 had only the author's pick beyondykk9), TC PRs were made ready at merge with none, and a merged-mode TC PR got one team member picked by participation and load.
- Source: the user, to the orchestrator session

### P13 — non-required sql_by_cci failures were TEMP-excluded on every PR
- Rule: `test_sql_by_cci` is not a required check (`gh pr checks <N> --required` does not list it): its failed cases are triaged only to find the ones this PR caused, which go back to the PR's lead; every other case gets no TEMP exclusion and no rerun and goes into the report as a non-required failure, and nobody is pinged about it.
- Applies at: 1. Read the run, step 3
- Case (2026-12-09, PR 9053 CBRD-28680): develop's CCI submodule bump fbe655f64a (PR 8931) made 326 sql_by_cci cases fail on every develop-based PR, and each of my PRs carried a TEMP exclusion commit for them on `cubrid-testcases` `tc/pr-<N>` (PR 9053: 021501d86, reverted at merge), while the orchestrator kept asking the user whether to ping the change's author. The user: "안알려도 돼. 차피 sql by cci는 필수 체크가 아니지않아?" — the required list of PR 9053 and PR 9032 holds `test_sql`, `test_medium`, `test_shell` and the builds, not `test_sql_by_cci`.
- Source: the user's feedback in the orchestrator session

### P14 — a list many PRs fail together was a TC branch cut before a bulk answer commit
- Retired rule (ADR 0093): A failure list that several unrelated PRs' runs share case for case, while other runs of the same period pass those cases, is split before it is called a flake: take the TC develop commit of that period that rewrote answers in bulk (`git log origin/develop -- <answer of a failed case>` in the TC repo) and tabulate, with `git merge-base --is-ancestor <that commit> <tc_sha>`, whether each failing and each passing run's `tc_sha` (from `plan/split.meta`) contains it; when exactly the failing runs lack it, the verdict is sync mismatch and the fix is a merge of TC develop into this PR's bot branches (TEMP commits kept) followed by `/run sql sql_by_cci`, never an exclusion of the list.
- Applies at: Transition (Triage until the switch)
- Case (2026-12-10/11, PR 9121 CBRD-28805): the ten-shard run 48527186968 failed the same 155 sql cases (`0E-10` printed `0.0000000000`, timestamptz boundary values) as the full runs of PRs 8544, 9077, 9105, 9055, 9103 and 9120, spread identically over shards 01-09, while PRs 9034, 8837, 9093, 9131, 9133, 8941 and two develop dispatches passed them in the same hours; jdbc submodule pins (all a6b9bf918a), CTP sha (all 2306858dd4 after the cut) and runner pool did not separate them. The variable was the TC branch: cubrid-testcases develop bfe6a0dcd ([CUBRIDQA-1704] consolidation of CTP answers, #4938, 2,341 files) goes with CTP 2306858dd4, and 7 of 7 failing runs' `tc_sha` lacked it while 8 of 8 passing ones held it. Merging develop into both bot branches (63b1a355a, e3fd60021) and `/run sql sql_by_cci` followed.
- Case (same PR, the misread before it): the one-shard `/run rerun` 48520807142 failed 10 `_13_issues` cases (bug_3203, cbrd_27337, cbrd_28321 and seven more) with the same `0E-10` diffs; they were called a P9 one-shard artifact and a `/run sql sql_by_cci` was spent on it, but they were 10 members of the 155-case list above, failing because the bot branch predated bfe6a0dcd, not because of state the shard inherited.
- Source: orchestrator session (CBRD-28247 PR 9133 classification clue), 2026-12-11

### P15 — a develop merge into the bot branch would have brought cases whose engine commits the head lacks
- Retired rule (ADR 0093): A sync mismatch whose fix is a TC develop commit that revised the failing cases for an engine commit already in this head is fixed by `git cherry-pick -x` of only those revising commits onto the bot branch when TC develop also carries cases of engine PRs this head lacks (`git merge-base --is-ancestor <their engine commit> <engine head>` for each TC commit between the branch's cut and develop): a merge of develop there trades the old mismatch for new ones; the cherry-picks are no TEMP commits and owe no revert, and the rerun is `/run rerun <run id>`.
- Applies at: Transition (Triage until the switch)
- Case (2026-12-12, PR 9177 CBRD-27838): run 48736311386 failed shell cbrd_28399 and cbrd_28482, which failed in 29 of 30 full shell runs of that day; every failing run's `tc_sha` lacked private-ex develop 965d9268d / 38d87a740 (12-11 revisions of the two cases for CBRD-28312 #9033 and CBRD-28604 #9018, both engine commits already in the head), and the one passing run had neither case. Private-ex develop past the branch's cut also held TCs of CBRD-26923, 28280, 27424 and 28618 whose engine commits were not in the head, so a merge would have added those as new failures. `git cherry-pick -x` of the two commits onto `tc/pr-9177` (ff2312e68 -> a3fefa59c) and `/run rerun` 48828667252 passed all three shell cases (view03 the plain flake beside them).
- Source: work session cbrd-27838, 2026-12-12

### P16 — TC PRs the bot merges itself get their reviewer with the engine PR's ready
- Rule: In that same step each TC PR of ours with changed files (`gh pr view <n> -R CUBRID/<tc-repo> --json isDraft,changedFiles,reviewRequests`) is marked ready (`gh pr ready <n> -R CUBRID/<tc-repo>`) and gets `shparkcubrid` requested too: the bot opens it as a draft for its author to mark ready and merges it after the engine PR (CUBRIDQA-1742, engine #9301), so this is its only reviewer request; the engine merge still needs only the engine PR's approval.
- Applies at: 1. Read the run, step 5 (required checks green)
- Case (2026-12-14, CUBRIDQA-1742): TC PRs are opened without draft and the bot merges them after the engine PR, so the request P12 tied to a TC PR leaving draft (made by `cubrid-pr-merge`) would never come. Asked when TC PRs get a reviewer (with the engine PR's ready, at the first TC push, CODEOWNERS only, wait for TC approval), the user: "응 그렇게 하자" (with the engine PR's ready; `cubrid-orchestrate/principles.md`).
- Case (2026-12-17, #9327): engine develop 0e338fecd8 ("[CUBRIDQA-1742] Open TC PRs as drafts again", #9301) makes TC Branch Sync open the TC PR as a draft for its author to mark ready, and TC Pin marks a draft ready before it merges it. On the green rerun 50088179447 both TC PRs of #9327 (cubrid-testcases #5193, private-ex #5939) were still drafts after `gh pr ready 9327`; they were marked ready by hand and `shparkcubrid` requested on each.
- Source: the user, to the orchestrator session

### P17 — a merged run stops on a conflict before it builds
- Rule: A run that stopped on a merge conflict (a gha-ci status description `conflict with <base> <E> in <repos>`, nothing built, the files at the top of its run summary) is brought back through `cubrid-pr-sync` (its Overlap path for whichever repository conflicts) and a new `/run all`, never `/run <suite> head`.
- Applies at: 1. Read the run, step 3
- Case (2026-12-14, CUBRIDQA-1741, CUBRID/cubrid#9144): a merged run merges E into the head, `tc/pr-<N>` and the CTP branch inside the runner and stops before the build on a conflict in any of them (trial run 48516441681 on the fork: build and plan skipped, the conflict in all three status descriptions). The run suggests `/run <suite> head`, which tests the branches unmerged; the gate stays a merged run (ADR 0093).
- Source: QA notice of 2026-12-14 and the orchestrator's spec for this revision

### P18 — a rerun keeps the original E
- Rule: A `/run rerun` tests the original run's E, TC pin and CTP again and only the PR's side at its tip, so a failure that goes away only with a develop commit after E (a develop regression since fixed, a TC answer develop revised for an engine commit after E) is retested by the sync and `/run all`, never by a rerun.
- Applies at: Triage
- Case (2026-12-14, CUBRIDQA-1741, CUBRID/cubrid#9144): "`/run rerun <id>` 는 원래 run 의 E · TC commit · CTP develop commit 을 그대로 쓴다. PR 쪽(head · `tc/pr-<N>` · `testtools=` 브랜치)은 지금 끝을 쓴다." A develop fix after E reaches a rerun through neither side.
- Source: QA notice of 2026-12-14 and the orchestrator's spec for this revision

### P19 — every tested push carries develop on the engine branch, and on a TC branch that needs it
- Rule: Every `/run all` follows a sync (`cubrid-pr-sync`) right before it, and so does every push that follows a failed run: the sync merges develop into the engine branch every time, and into a `tc/pr-<N>` only when that branch conflicts with its develop or this PR must change or exclude a TC that develop added or changed after `tc/pr-<N>` was made. An engine fix is committed on the synced engine branch and pushed with the sync, then `/run all`; a TC-side fix (our TC's answer, a TEMP exclusion) goes onto `tc/pr-<N>` after the sync, then `/run rerun <run id>` when the sync left the engine head where it was and `/run all` when it moved it.
- Applies at: 1. Read the run (before step 1), Temporary exclusion
- Case (2026-12-14): asked whether the routine three-repo sync could stop now that `/run` tests the merge with develop (recommendation: sync only on a conflict, per repository), the user: "run all 하기전에 무조건 3레포 sync를 맞추고, 그 run이 실패했을때 엔진쪽에 커밋을 넣고 push하기전에 무조건 sync를 3레포 맞추고 push하게끔 … tc쪽 수정은 sync 후에 수정넣어서 run all 혹은 run rerun" (`cubrid-orchestrate/principles.md`, ADR 0093).
- Case (2026-12-22): the merged rulebooks (cubrid-testcases#5279, private-ex#6037) merge the base branch into `tc/pr-<N>` only on a conflict or for a TC the base added later, since the CI merges it before it builds. Offered to follow them for the TC branches and keep the engine sync, the user: "응 바꿔". Supersedes the three-repo part of the 2026-12-14 decision.
- Source: the user, to the orchestrator session

### P20 — a TC conflict at the merge gate is synced and run again
- Rule: A `Check TC PRs` failure (the TC Merge Gate comment `Merge Blocked`: a TC PR of this PR conflicts with TC develop, is onto another base, or a `tc/pr-<N>` with changes has no open TC PR) is fixed on the TC branch — a conflict by the sync, which then takes that TC branch too, a new `/run all` and then a re-run of that check (`gh run rerun <its run id> -R CUBRID/cubrid --failed`; it runs no TC, so `/run` alone does not lift its block) — never by 'Update branch' on the TC PR alone while the engine green stands.
- Applies at: 1. Read the run, step 5; cubrid-pr-merge §1
- Case (2026-12-14, CUBRIDQA-1742): from the bot merge on, TC Merge Gate blocks only when the bot could not merge a TC PR after the engine PR. Asked how to clear a TC PR that conflicts with TC develop after a green run, the user chose the three-repo sync and a new `/run all` over a TC-only 'Update branch' that keeps the engine green: "b로 해." Only after the engine merge, when the bot's TC merge stops on a conflict, is TC develop merged into `tc/pr-<N>` alone.
- Source: the user, to the orchestrator session

### P21 — the TEMP push is on the remote before the /run, and the run's checkout shows it
- Rule: The `/run` that follows a TEMP commit is posted only after `git ls-remote origin refs/heads/tc/pr-<N>` in that TC repository prints the TEMP sha, and the run is read as testing it only when its `<suite>/plan/checkout` line for that repository names the sha; a commit's committer date is never compared with a GitHub comment time to judge the order, because it comes from this host's clock and is taken before the push.
- Applies at: Temporary exclusion, step 4
- Case (2026-12-17, #9327): the orchestrator read the TEMP commits 0004ccae1 (committer 21:46:37 KST) and c72b599d4 (23:24:58 KST) as pushed after the `/run all` comments 7806390112 (12:46:37Z) and 7809048799 (14:24:46Z). This host's clock ran 31 s ahead of GitHub's (`date -u` 14:31:10Z against the GitHub API `Date` 14:30:39 GMT). Each push had been followed by `git ls-remote` printing the TEMP sha before the comment, and the `[checkout] cubrid-testcases-private-ex @ tc/pr-9327` lines of runs 50056198189 and 50075205235 named 0004ccae1 and c72b599d4.
- Source: the orchestrator's order check, to the CBRD-29057 work session

### P22 — a TC Merge Gate block right after a push was a stale mergeability read
- Rule: A block whose TC PRs read `MERGEABLE` now (`gh pr list -R CUBRID/<tc-repo> --head tc/pr-<N> --json mergeable`) while every `tc/pr-<N>` is 0 behind TC develop is the gate reading GitHub's mergeability before it caught up with a push: only the failed gate job is run again (`gh run rerun <id> --failed`), with no sync and no new `/run`.
- Applies at: 1. Read the run, step 5
- Case (2026-12-19, PR 7837): ws-662 force-pushed `c7de8a070a` and fast-forwarded private-ex `tc/pr-7837` (which had conflicted with TC develop before) to a TC-develop-0-behind `a94815909`; the gate run 50348085422 ran at 17:20:10Z, seconds after the push, and blocked on private-ex #4040 "conflicts with develop". Minutes later both #3398 and #4040 read `MERGEABLE`; the failed job alone (attempt 2, job 155321774050) passed in 12 s. P20's sync and `/run all` would have restarted a whole-suite run for nothing.
- Source: the orchestrator's check of the notifier line

### P23 — a flake's cause was written down from an empty variable
- Rule: Before a failure is called a flake, the case name is looked up in the CI TC health epic CBRD-28582 (`cubrid-jira search CBRD-28582`, then grep), which names the known cause, issue and fix commit, and when the case began failing only recently the full runs are split by whether their E contains the suspected develop commit; the state records the cause read from the failing check's own command output, never guessed from the variable that came out empty.
- Applies at: Triage
- Case (2026-12-23, #9415, shell cbrd_25660): recorded as "3 of 101 runs, cub_pl's pid read too early after the start". The log said otherwise: `cubrid server start` after a `kill -9` printed "is running" and started nothing. Split by CUBRID/cubrid#9332, 10 of 308 full runs failed with it and 0 of 311 without it. CBRD-28582 had named the case, #9332 and CBRD-29180 since 2026-12-21; its fix #9392 (volume lock) does not reach this failure, which both runs of #9415 showed.
- Source: the orchestrator's doubt about two failures in a row at a 3 % rate
