---
name: ci-test-result-handle
description: Act on a finished gha-ci run of a CUBRID engine PR — on green, report merge readiness; on failures, give every failed case one proven verdict (engine-caused, flake, always-failing, sync mismatch, one-shard rerun artifact), exclude the cases the PR did not break with a TEMP commit on the bot branch, and post the rerun. Use when a PR's CI finished, failed or went green, to triage or classify CI failures ("CI 실패 분류", "CI 결과 처리"), and as the CI step of cubrid-pr-merge and cubrid-pr-sync.
---

# ci-test-result-handle

**Input**: one `CUBRID/cubrid` PR number or URL. Report to the user in Korean. `(P<n>)` points to the incident in `PITFALLS.md`.

Without a question, this skill runs `cubrid-pr-sync`, posts `/run all`, `/run rerun` and `/run sql sql_by_cci`, and pushes TEMP commits to the bot branches. It edits no engine code and merges nothing.

## Terms

- **bot branch**: `tc/pr-<N>` in `cubrid-testcases` (sql, medium) and in `cubrid-testcases-private-ex` (shell).
- **merged run**: the `/run` of gha-ci. It tests the PR head merged with E, and `tc/pr-<N>` merged with the TC commit of E's row in the TC pin table (ADR 0093).
- **E**: the tip of the base branch when the run started. The check description names it: `merged develop <E>`.
- **temporary exclusion**: a TEMP commit on the bot branch that removes cases which this PR did not break. A green with it counts (ADR 0076).
- **머지 준비 완료**: the required checks are green, the PR is not a draft, and it has an APPROVED review.

## State

Keep the CI state in the auto-memory state file of the PR (`pr<N>-ci-state.md` when there is none): the head sha, the run id and its E, the number of reruns, each failed case with its verdict and evidence, each TEMP sha. A verdict without evidence there is not a verdict.

At each start, read it and `gh pr view <N> -R CUBRID/cubrid --json state,headRefOid,mergeStateStatus`. A merged or closed PR ends the work.

## Which run to post

`cubrid-pr-sync` "When to sync" governs this (P19):

- **Before each `/run all`, and before each push after a failed run**: sync.
- An engine fix goes onto the synced engine branch, with `/run all`.
- A TC-side fix (an answer, a TEMP exclusion) goes onto `tc/pr-<N>` after the sync. Then post `/run rerun <run id>` when the sync did not move the engine head, else `/run all`.
- Never post `/run <suite> head`.
- **A rerun tests the original E, TC pin and CTP again.** Only the PR's side is at its tip. A failure that needs a later develop commit goes away only with a sync and `/run all`. (P18)

## Read the run for the current head

1. `gh pr checks <N> -R CUBRID/cubrid`. When no run covers the current head, sync, post `gh pr comment <N> -R CUBRID/cubrid --body '/run all'`, and wait. The `headSha` of a comment-triggered run can be wrong: read the `resolved: ... sha=` lines of its `gate`/`plan` job log.
2. **It runs**: wait ("Waiting").
3. **It stopped on a conflict** (`conflict with <base> <E> in <repos>`, nothing built): go through the Overlap path of `cubrid-pr-sync`, then `/run all`. (P17)
4. **Failures in `test_sql`, `test_medium`, `test_shell`**: read `http://192.168.1.48:30080/runs/<run id>/<suite>/collect/failed.list`. Triage every case, act, and post one run for the full pass.
5. **Failures in `test_sql_by_cci`** (not a required check): look only for cases that this PR caused; they go back to the PR's lead. The others get no exclusion and no rerun. Report them as non-required, and ping nobody. (P13)
6. **`Check TC PRs` fails** (`Merge Blocked`): a TC PR conflicts with TC develop, has another base, or a branch with changes has no open TC PR.
   - First look for a stale read: the TC PRs are `MERGEABLE` now (`gh pr list -R CUBRID/<tc-repo> --head tc/pr-<N> --json mergeable`) and each `tc/pr-<N>` is 0 behind TC develop. Then only run the gate job again: `gh run rerun <id> -R CUBRID/cubrid --failed`. (P22)
   - Else correct the TC branch. A conflict: sync, `/run all`, then run that check again with the same command; `/run` alone does not lift the block. Never use only 'Update branch' on the TC PR. (P20)
7. **The required checks are green** (`gh pr checks <N> --required`, with `Check TC PRs`): do "On green".

## On green

1. **See what a rerun tested.** It reports under a new run id. (P3)
   - Its check descriptions name the `merged develop <E>` of the original run.
   - The `[checkout]` lines of `<suite>/plan/checkout` show the tip of `tc/pr-<N>` merged with the TC commit of the pin row.
   - `rerun_failed=` in `plan/split.meta` is the former number of failures. `plan/cases.list` names the cases.
2. **Draft engine PR**: make it ready with `gh pr ready <N>`. (P11)
3. **Each TC PR of ours with changed files** (`gh pr view <n> -R CUBRID/<tc-repo> --json isDraft,changedFiles,reviewRequests`): make it ready in the same step (`gh pr ready <n> -R CUBRID/<tc-repo>`). The bot merges it after the engine PR. (P16)
4. **Request `shparkcubrid`** on each PR that left draft, in the same step: `gh pr edit <n> -R CUBRID/<repo> --add-reviewer shparkcubrid`. Check it with `gh pr view <n> -R CUBRID/<repo> --json reviewRequests`. Select no other reviewer. (P12)
5. **Report** 머지 준비 완료 only when the PR is not a draft and has an APPROVED review (`gh api --paginate repos/CUBRID/cubrid/pulls/<N>/reviews`). Else report "CI green, 승인 대기". (P11) Name each non-required failure (`ci/circleci: download-build` is infrastructure).

## Waiting

- **In an orchestrated work session**: after the post, send `CI 대기` and end the turn. The notifier starts `/ci-test-result-handle <N>` when the run ends.
- **Else**: a `ScheduleWakeup` of 2700 s, never 3600 s, and a `run_in_background` script that polls `gh pr checks` until no `gha-ci: test_*` check is pending. (P5) The prompt is `/cubrid-pr-merge <N>` inside a merge, else `/ci-test-result-handle <N>`. After a `/run rerun`, the script first waits for a new run id in the checks. (P7)

## Triage

First give each case a verdict from the logs, the code and the other runs, and write the report and the correction (`cubrid-engine-dev`, ADR 0111). A local run comes one time, immediately before the push, the rerun or the comment, and only for a verdict that the logs do not prove.

Give each failed case exactly one verdict. Prove it in this order:

| Verdict | Evidence | Action |
|---|---|---|
| **always-failing case** | It is in `failed.list` of every finished full run of unrelated PRs since it appeared (5 runs at least, N of N), and its engine commit is an ancestor of the tested engine (`git merge-base --is-ancestor <commit> <head>`, or `<E>`) (P1). Or it fails on the develop archive build with TC develop (`just ctp <suite> <case dirs>`, `BUILD=` the unpacked `builds/develop/<sha>/debug`, `TC_REF=develop`) | temporary exclusion |
| **sync mismatch** | `tc/pr-<N>` has a TC develop commit that is newer than the pin row of E, from a TC PR that is not a `tc/pr-*`. `git log origin/develop -- <case path>` names the commit and its key. `git merge-base --is-ancestor <engine commit of that key> <E>` fails | temporary exclusion |
| **flake** | It is in `failed.list` of some, not all, runs of unrelated PRs, or of a develop run | first failure: plain `/run rerun`; second failure: temporary exclusion |
| **suspected flake** | It fails in no other run, and it tests nothing that the diff can reach. Read the failing check in `feedback.log` (P2) | plain `/run rerun`: a pass on the same head proves the flake, a failure is engine-caused |
| **engine-caused** | It passes on the develop build with the same TC ref and fails on the PR head. Also the default when nothing else is proven | **stop** |

- **A shell case with a core**: judge by the stack first. A frame in a function that the PR changed makes it engine-caused, also at 1 of 50 runs. The `CORE ANALYZER` block of `<suite>/shard/<nn>/artifacts/feedback.log` has the `SUMMARY` line and the frames. (P4)
- **A failure only in a one-shard `/run rerun`** gets no exclusion and is no second failure of a flake. The rerun puts the full top-level directory of each failed case into one shard, so state goes from one directory to the next. Clear it with `/run sql sql_by_cci`, or `/run medium`, never with another rerun. First read `plan/cases.list` and the case in recent full runs. (P9)
- **Before you say flake**, look the case up in the epic CBRD-28582 (`cubrid-jira search CBRD-28582`, then grep). It names the cause, the issue and the fix. When the case began to fail only recently, split the full runs by whether their E has the suspected commit. Record the cause that the output of the failing check shows, never a guess from an empty variable. Reproduce it with the exact client command of the case. When a "flake" fails a second time on this PR, count its failures in the full runs of this PR and of the other PRs over the same engine commits, and probe the cause before you repeat the verdict. (P23)
- **Before a local reproduction of a new develop failure**, look for existing work: `gh pr list -R CUBRID/<tc repo> --search "<case name>" --state all`, and a JQL `text ~ "<case name>"` over the last two weeks. (P10)

**Other runs** are on the artifact server. `http://192.168.1.48:30080/runs/` lists the ids; take the newest 120.

- `<id>/<suite>/collect/failed.list` and `verdict` exist only for a finished run (`curl -sf`; 404 = it runs).
- `<id>/<suite>/plan/split.meta` has `sha` and `total`: a full run has thousands of cases.
- `<id>/<suite>/plan/checkout` has the TC and CTP commits. `<id>/<suite>/shard/<nn>/artifacts/feedback.log` is the log of a shard.

## Temporary exclusion (P8)

Work in a worktree of the bot branch (`~/dev/cubrid-tc-worktree/`, `~/dev/cubrid-tc-ex-worktree/`). Add one; do not check out in the worktree of another session.

1. Sync, and name the TC repository when the case is not on `tc/pr-<N>` yet. Fast-forward the worktree to the remote tip.
2. Make one commit for the pass, titled `[TEMP, revert before merge] exclude <n> cases for CI`. It deletes the case files (case, answer; for shell the case directory), or takes the answers that an open TC PR already corrected. The body has one line for each case with its verdict. Push to `origin`, fast-forward only.
3. Record the sha.
4. Post the run only after `git ls-remote origin refs/heads/tc/pr-<N>` prints the TEMP sha. The run tested it only when its `<suite>/plan/checkout` names the sha. Do not compare commit times with comment times. (P21)

`cubrid-pr-merge` reverts each TEMP commit with `git revert` before the merge. The bot's squash merge would otherwise delete the files on TC develop.

## Stops

Change nothing more and report with the evidence:

- an **engine-caused** failure, with a recommended fix for the PR's lead,
- a case that still fails after its exclusion, or a fourth `/run rerun` on one head,
- an engine PR that was closed by accident, or a run that never reports.
