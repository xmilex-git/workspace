---
name: ci-test-result-handle
description: Act on a finished gha-ci run of a CUBRID engine PR — on green, report merge readiness; on failures, give every failed case one proven verdict (engine-caused, flake, always-failing, sync mismatch, one-shard rerun artifact), exclude the cases the PR did not break with a TEMP commit on the bot branch, and post the rerun. Use when a PR's CI finished, failed or went green, to triage or classify CI failures ("CI 실패 분류", "CI 결과 처리"), and as the CI step of cubrid-pr-merge and cubrid-pr-sync.
---

# ci-test-result-handle

Input: one `CUBRID/cubrid` PR number or URL. Report in Korean.

Terms (GLOSSARY): **bot branch** = `tc/pr-<N>` in `cubrid-testcases` (sql, medium) and `cubrid-testcases-private-ex` (shell); **merged run** = a `/run` that tested the PR head merged with E, the tip of its base branch when the run started (check description `merged develop <E>`), and `tc/pr-<N>` merged with the TC commit of E's row in the **TC pin table**; **flake**, **always-failing case**, **sync mismatch**, **temporary exclusion**; **머지 준비 완료** = the required gha-ci checks green and at least one APPROVED review. Why a green under exclusion counts: ADR 0076; why we sync anyway and the bot merges TC PRs: ADR 0093.

Without asking, this skill runs `cubrid-pr-sync`, posts `/run all`, `/run rerun` and `/run sql sql_by_cci`, and pushes TEMP commits to the bot branches. It edits no engine code and merges nothing: an engine-caused failure goes back to the PR's lead, a merge to `cubrid-pr-merge`.

Two gha-ci switches are under way: until both signs in [Transition](#transition-temporary) are seen, read that section first; it overrides the rules it names.

## State

Keep the PR's CI state in its auto-memory state file (`pr<N>-ci-state.md` when the PR has none): engine head sha, current run id and its E, rerun count, each failed case with its verdict and evidence, each TEMP commit sha. Every invocation starts by reading it and `gh pr view <N> -R CUBRID/cubrid --json state,headRefOid,mergeStateStatus`; a merged or closed PR ends the work. A verdict without its evidence line in the state file is not a verdict.

## 1. Read the run for the current head

Every `/run all` follows a three-repo sync (`cubrid-pr-sync`) right before it, and so does every push that follows a failed run: an engine fix is committed on the synced engine branch and pushed with the sync, then `/run all`; a TC-side fix (our TC's answer, a TEMP exclusion) goes onto the synced `tc/pr-<N>` after the sync, then `/run rerun <run id>` when the sync left the engine head where it was and `/run all` when it moved it. (P19) The gate is a merged run; `/run <suite> head` is never posted.

1. `gh pr checks <N> -R CUBRID/cubrid`. When no gha-ci run covers the current engine head, sync (P19), post `gh pr comment <N> -R CUBRID/cubrid --body '/run all'` and wait. A comment-triggered run's `headSha` can differ from what it tested: read the `resolved: ... sha=` lines of its `gate`/`plan` job log, and E from the `merged develop <E>` of its check descriptions.
2. **Still running** → wait.
3. **Stopped on a conflict** → A run that stopped on a merge conflict (a gha-ci status description `conflict with <base> <E> in <repos>`, nothing built, the files at the top of its run summary) is brought back through `cubrid-pr-sync` (its Overlap path for whichever repository conflicts) and a new `/run all`, never `/run <suite> head`. (P17)
4. **Finished with failures in `test_sql`, `test_sql_by_cci`, `test_medium` or `test_shell`** → read `http://192.168.1.48:30080/runs/<run id>/<suite>/collect/failed.list`, [triage](#triage) every case, act, then post the one run P19 names for the whole pass (or `/run sql sql_by_cci` for a one-shard artifact) and wait. `test_sql_by_cci` is not a required check (`gh pr checks <N> --required` does not list it): its failed cases are triaged only to find the ones this PR caused, which go back to the PR's lead; every other case gets no TEMP exclusion and no rerun and goes into the report as a non-required failure, and nobody is pinged about it. (P13)
5. **Required checks green** (`gh pr checks <N> --required`, `Check TC PRs` included) → first confirm what a rerun tested: a `/run rerun` reports under a new run id (the URL in `gh pr checks`); its check descriptions name the original run's `merged develop <E>`, the `[checkout]` line of each TC repository in `<suite>/plan/checkout` shows the `tc/pr-<N>` tip merged with the pin row's TC commit, and `plan/split.meta` shows `rerun_failed=` the earlier failure count; `plan/cases.list` names the cases it ran. (P3) A `Check TC PRs` failure (the TC Merge Gate comment `Merge Blocked`: a TC PR of this PR conflicts with TC develop, is onto another base, or a `tc/pr-<N>` with changes has no open TC PR) is fixed on the TC branch — a conflict by the three-repo sync and a new `/run all` — never by 'Update branch' on the TC PR alone while the engine green stands. (P20) Then report: a draft engine PR is first made ready for review (`gh pr ready <N>`), and the PR is 머지 준비 완료 only when it is not a draft and has at least one APPROVED review (`gh api --paginate repos/CUBRID/cubrid/pulls/<N>/reviews`); otherwise it is "CI green, 승인 대기". (P11) Every PR of ours that leaves draft — the engine PR and each TC PR in either TC repo — gets `shparkcubrid` requested as a reviewer in the same step (`gh pr edit <n> -R CUBRID/<repo> --add-reviewer shparkcubrid`, checked in `gh pr view <n> -R CUBRID/<repo> --json reviewRequests`): he assigns the reviewers and leaves, or reviews it himself, so no other reviewer is picked at that step. (P12) In that same step each TC PR of ours with changed files (`gh pr view <n> -R CUBRID/<tc-repo> --json changedFiles,reviewRequests`) gets `shparkcubrid` requested too, though it never was a draft: the bot opens it ready and merges it after the engine PR, so this is its only reviewer request; the engine merge still needs only the engine PR's approval. (P16) A non-required failure (`ci/circleci: download-build` is infrastructure) goes into the report.

## Waiting

- **Under `cubrid-orchestrate`** (this session is a work session): after posting, send `CI 대기` and end the turn. The notifier sees the run finish and the orchestrator types `/ci-test-result-handle <N>` in.
- **Otherwise**: A wait on CI is a `ScheduleWakeup` of 2700 s, never 3600 s, plus a `run_in_background` script that polls `gh pr checks` and exits when no `gha-ci: test_*` check is pending: the harness compacts an idle session about 55 minutes after its last turn, and a wake-up due after that compaction did not fire. (P5) The wake-up prompt is the invoking skill's: `/cubrid-pr-merge <N>` inside a merge, else `/ci-test-result-handle <N>`. After a `/run rerun`, the background watcher waits for the `gha-ci: test_*` checks to point at a run id other than the one just rerun and then for none to be pending: the checks keep the old run's result until the rerun's plan reports, so a watcher that only waits for "none pending" exits at once. (P7)

## Triage

Every failed case gets exactly one verdict, proven in this order — cheapest evidence first:

| Verdict | Evidence | Action |
|---|---|---|
| **always-failing case** | the case is in `failed.list` of every finished full shell/sql run of unrelated PRs since it appeared (at least 5 runs, N of N) and its engine commit is an ancestor of the engine the run tested (`git merge-base --is-ancestor <commit> <head>`, or `<E>`) (P1); or it fails on the develop archive build with TC develop (`just ctp <suite> <case dirs>`, `BUILD=` the unpacked `builds/develop/<sha>/debug`, `TC_REF=develop`) | temporary exclusion |
| **sync mismatch** | `tc/pr-<N>` carries a TC develop commit newer than E's pin row — a TC PR not from `tc/pr-*` (QA, a fork) merged onto TC develop ahead of the engine commit it needs, and E lacks that commit: `git log origin/develop -- <case path>` in the TC repo names the commit and its CBRD key, then `git merge-base --is-ancestor <engine commit of that key> <E>` | temporary exclusion |
| **flake** | the same case in `failed.list` of some, not all, unrelated PRs' runs or a develop dispatch | first failure: plain `/run rerun`; the same case failing again: temporary exclusion |
| **suspected flake** | the case fails in no other run, and it exercises nothing the PR's diff can reach (a broker parameter case against a parallel scan fix) — read the failing check in the shard's `feedback.log` (P2) | plain `/run rerun`; passing on the same head proves the flake, failing again is engine-caused |
| **engine-caused** | passes on the develop build with the same TC ref and fails on the PR head — and the default whenever none of the above is proven | **stop** |

Other runs are read from the artifact server: the index `http://192.168.1.48:30080/runs/` lists run ids (take the newest ~120), `<id>/<suite>/collect/failed.list` and `verdict` exist only for finished runs (`curl -sf`, a 404 is a running run), and `<id>/<suite>/plan/split.meta` names the run's `sha` and `total` (a full run has thousands; a rerun a handful), and `<id>/<suite>/plan/checkout` the TC and CTP commits it tested (`[checkout]` lines). One shard's log is `<id>/<suite>/shard/<nn>/artifacts/feedback.log`.

A failed shell case with a core is judged by the core's stack before by how rarely it fails: the `CORE ANALYZER` block of `<suite>/shard/<nn>/artifacts/feedback.log` carries its `SUMMARY` line and frames, and a frame in a function the PR changed makes it engine-caused even when the case failed in 1 of 50 runs. (P4)

A `/run rerun` tests the original run's E, TC pin and CTP again and only the PR's side at its tip, so a failure that goes away only with a develop commit after E (a develop regression since fixed, a TC answer develop revised for an engine commit after E) is retested by the three-repo sync and `/run all`, never by a rerun. (P18)

A failure that appears only in a one-shard `/run rerun` is not a flake's second failure and gets no exclusion. A `/run rerun` runs every failed case's whole top-level directory in one shard (`par=1`, directories in name order), so a case that fails only there — it inherits session variables or server state from the directories ahead of it — is cleared by `/run sql sql_by_cci` (ten shards split by top-level directory), or for medium by `/run medium` (all eight directories in order), never by another rerun; read the rerun's `plan/cases.list` and the case in `failed.list` of recent full runs before calling it the PR's. (P9)

Before a local reproduction of a case that newly fails on develop, look for work already on it: `gh pr list -R CUBRID/<tc repo> --search "<case name>" --state all` and a JQL `text ~ "<case name>"` over the last two weeks, because the author of the commit that broke it may already have filed the issue and revised the case. (P10)

## Temporary exclusion

In a worktree of the bot branch (`~/dev/cubrid-tc-worktree/`, `~/dev/cubrid-tc-ex-worktree/`; add one for `tc/pr-<N>` rather than checking out in a peer's):

When a PR's CI fails on cases it did not break, the TEMP commit titled "[TEMP, revert before merge]" goes onto `tc/pr-<N>` after the three-repo sync (`cubrid-pr-sync`): it removes those cases (or takes the answers an open TC PR already fixed for them), its sha goes into the PR's state, `/run rerun <run id>` follows when the sync left the engine head where it was and `/run all` when it moved it, and it is undone with a `git revert` commit (no force-push) before the engine PR merges. (P8)

1. Sync the three branches (`cubrid-pr-sync`); the worktree of `tc/pr-<N>` fast-forwards to the synced tip.
2. One commit per pass that deletes the excluded case files (case, answer, and for shell the case directory), titled `[TEMP, revert before merge] exclude <n> cases for CI`, body = one line per case with its verdict. Push to `origin` (fast-forward). A file deleted on `tc/pr-<N>` that TC develop has would be deleted on TC develop by the bot's squash merge, which is why the revert is owed.
3. Record the sha, post the run of P19.

The TEMP commits are reverted by `cubrid-pr-merge` right before the merge; the green under exclusion stays the merge evidence (ADR 0076).

## Stops

Stop, change nothing more, and report with the evidence:

- **engine-caused** failure — with a recommended engine fix; the PR's lead makes it.
- A case still failing after its exclusion, or a fourth `/run rerun` on one head.
- A blocker this skill may not work around: an engine PR closed by accident, a run that never reports.

## Transition (temporary)

Two gha-ci switches are under way (ADR 0093). Until a switch's sign is seen, its subsection below overrides the rules it names. The first time this skill sees a sign, it sends `[<route>] 진행: 새 gha-ci 모드 관측` with the sign and where it was seen to the orchestrator under `cubrid-orchestrate` (the session its orchestrator file names, cubrid-orchestrate P38; the user otherwise), and that subsection is deleted from every skill at once (`cubrid-orchestrate/principles.md`, "A transition rule is deleted the moment the new mode is seen"); each PITFALLS `- Rule:` only the subsection carries becomes `- Retired rule (ADR 0093):`, case kept.

### Until merged runs (CUBRIDQA-1741)

Sign: a gha-ci check description reads `merged develop <commit>`. Before it a run tests the branches as they are, with no E: no run stops on a conflict (P17), a rerun misses no develop fix (P18), and the ancestor check of P1 is against this head.

- Step 5 reads a rerun's own run from `<suite>/plan/split.meta`: this head's `sha`, the bot branch tip in `tc_sha`, `rerun_failed=` the earlier failure count.
- A failure list that several unrelated PRs' runs share case for case, while other runs of the same period pass those cases, is split before it is called a flake: take the TC develop commit of that period that rewrote answers in bulk (`git log origin/develop -- <answer of a failed case>` in the TC repo) and tabulate, with `git merge-base --is-ancestor <that commit> <tc_sha>`, whether each failing and each passing run's `tc_sha` (from `plan/split.meta`) contains it; when exactly the failing runs lack it, the verdict is sync mismatch and the fix is a merge of TC develop into this PR's bot branches (TEMP commits kept) followed by `/run sql sql_by_cci`, never an exclusion of the list. (P14)

### Until the bot merges TC PRs (CUBRIDQA-1742)

Sign: `gh pr view 9130 -R CUBRID/cubrid --json mergedAt` is not empty, or a TC PR was merged by `cubrid-tc-sync-bot`. Before it:

- Step 5: `Check TC PRs` is aside — it passes only once the TC PRs merge, inside `cubrid-pr-merge` — and P20 does not apply; the TC PRs stay draft until `cubrid-pr-merge`, which requests their reviewer when it makes them ready, and P16 does not apply.
- A sync mismatch also covers another PR's `tc/pr-*` TC that reached TC develop before its engine PR merged (the squash commit messages on both develops carry the CBRD key).
- A case that fails in most but not all runs of other PRs is checked for a sync mismatch before it is called a flake: `git log origin/develop -3 -- <case dir>` in the TC repo names the PR that last touched the case or its answers, and when that key's engine PR is still open (`gh pr list -R CUBRID/cubrid --search "<CBRD key> in:title" --state all`) the case fails on every branch that took the TC commit and passes on the branches that have not, so the run counts alone read as a flake. (P6)
- A sync mismatch whose fix is a TC develop commit that revised the failing cases for an engine commit already in this head is fixed by `git cherry-pick -x` of only those revising commits onto the bot branch when TC develop also carries cases of engine PRs this head lacks (`git merge-base --is-ancestor <their engine commit> <engine head>` for each TC commit between the branch's cut and develop): a merge of develop there trades the old mismatch for new ones; the cherry-picks are no TEMP commits and owe no revert, and the rerun is `/run rerun <run id>`. (P15)
