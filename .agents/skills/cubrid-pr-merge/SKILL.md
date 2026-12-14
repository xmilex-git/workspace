---
name: cubrid-pr-merge
description: Merge one CUBRID engine PR (or a standalone TC PR) unattended — CI brought to green through ci-test-result-handle, TEMP reverts, squash merge, Jira body and design.md/test.md brought up to the merged code and posted, Jira Resolved.
disable-model-invocation: true
---

# CUBRID PR merge

Input: one `CUBRID/cubrid` PR number or URL (engine merge **+ Jira Resolved**), or one TC PR URL (**merge only**, Jira untouched). One PR per invocation.

**The invocation is the approval.** The user has read the PR; every step below runs without a question: TEMP commits and reverts on the bot branches, three-repo syncs, `/run all` and `/run rerun` comments, resolving review threads, the squash merge, Jira reassignment and transitions. The only stops are the ones in [Stops](#stops). Report in Korean.

Terms (GLOSSARY): **bot branch** = `tc/pr-<N>` in `cubrid-testcases` (sql, medium) and `cubrid-testcases-private-ex` (shell); **temporary exclusion**. Why a green under exclusion counts: ADR 0076. The engine PR merges first and the bot (TC Pin) then squash-merges its TC PRs with changes and closes the empty ones: this skill never merges, closes or readies a TC PR (ADR 0093).

A gha-ci switch is under way: until the sign in [Transition](#transition-temporary) is seen, read that section first; it overrides the rules it names.

Under `cubrid-orchestrate` this skill is typed into the PR's work session only after the user approved the orchestrator's 머지 준비 완료 report, so its loop normally starts at green.

## State

Keep the PR's state in its auto-memory state file (`pr<N>-merge-state.md` when the PR has none): the CI state `ci-test-result-handle` keeps there (head sha, run ids, verdicts, each TEMP commit sha) and each TEMP commit's revert sha. Every wake-up starts by reading it and `gh pr view <N> -R CUBRID/cubrid --json state,headRefOid,mergeStateStatus`; a merged or closed PR ends the loop.

## 1. Loop: get CI green

Each pass:

0. **Conflict with develop** (`mergeStateStatus: DIRTY`) → bring develop in through `cubrid-pr-sync` (its Overlap path: local merges in the PR's worktree, intent check, `-fsyntax-only` of the changed TUs), push, and post `/run all`: the old green belongs to the old head. (P1) A worktree with a merge already in progress is someone else's work — read `git status` there first. A `Check TC PRs` failure (the TC Merge Gate comment `Merge Blocked`: a TC PR of this PR conflicts with TC develop, is onto another base, or a `tc/pr-<N>` with changes has no open TC PR) is fixed on the TC branch — a conflict by the three-repo sync and a new `/run all` — never by 'Update branch' on the TC PR alone while the engine green stands. (P20)
1. **Everything else up to green** — the run for the current head, waiting, triage, temporary exclusion, a rerun's evidence — follows `ci-test-result-handle` (invoke it with the Skill tool on this PR; its wake-up prompt here is `/cubrid-pr-merge <N>`). Its stops are this skill's stops. When it reports the required checks green, go to the procedure below.

## 2. Procedure once CI is green

1. **Review.** The engine PR is out of draft and has one APPROVED review from anyone (`gh pr view <N> -R CUBRID/cubrid --json isDraft`, `gh api --paginate repos/CUBRID/cubrid/pulls/<N>/reviews`); a draft or a PR with no approval stops here, and this skill never takes it out of draft itself. (P15) Commits after the approval and re-requested reviewers do not block; list them in the final report.
2. **Revert every TEMP commit** with `git revert --no-edit <sha>` (newest first) and push; no force-push. The engine checks stay as they are: the green under exclusion is the merge evidence.
3. **TC PRs** (`gh pr view <n> -R CUBRID/<tc-repo> --json state,changedFiles,headRefOid,reviewRequests`), each of the two:
   - **No TC in the change set** (both TC PRs have 0 changed files): before the merge, run `cubrid-tc-author` for the issue. When it judges sql or shell, its TC goes onto `tc/pr-<N>` once its new cases pass in every one of three containerized CTP runs on the PR head's build — neither flaky nor always failing — its TC PR gets `shparkcubrid` requested, and the bot merges it after the engine PR like any TC PR with changed files; no `/run all` follows the added TC, the engine checks keep their green. When it judges the change out of scope, both stay as they are: the bot closes TC PRs with no change. (P16)
   - Before the engine merge, every inline comment a human reviewer left on a TC PR with changed files has a commit that applies it or a reply that says why not (`gh api --paginate repos/CUBRID/<tc-repo>/pulls/<n>/comments`): the bot merges the TC PR right after the engine PR, an approval on the engine PR does not answer them, and QA reads an unanswered one as a review finding left open. (P10)
   - Right before the merge, after the TEMP reverts are pushed, `git diff --name-status origin/develop...origin/tc/pr-<N>` in each TC repository (after `git fetch origin develop +refs/heads/tc/pr-<N>:refs/remotes/origin/tc/pr-<N>`) lists only this PR's TC files, and each `D` line is a deletion the PR means: the bot's squash merge applies the branch to TC develop as it is, deletions included; any other line stops the merge. (P21)
4. **Squash message** into `.git_ignored_dir/scratch/pr<N>-squash.txt`:
   - Subject: the PR title unchanged + ` (#<N>)`.
   - Body: English plain text, no markdown or backticks —

     ```
     http://jira.cubrid.org/browse/CBRD-XXXXX

     Purpose
     ...

     Implementation
     <file name per line, files sharing one explanation in one block>
     ...

     Remarks
     ...
     ```

     Translate the Korean PR body, add what later commits changed, turn flow diagrams into Purpose prose, end Remarks with the TC paths when a TC PR added cases. Test history (exclusions) stays out of it.
5. **Merge.** `gh pr merge <N> -R CUBRID/cubrid --squash --match-head-commit <headOid> --subject "..." --body-file <file>`, then `gh api repos/CUBRID/cubrid/commits/<mergeOid>`.
   - BLOCKED with green checks: `gh api -X PUT repos/CUBRID/cubrid/pulls/<N>/merge -f sha=<head> -f merge_method=squash` names the reason. `All comments must be resolved` → resolve every open review thread (GraphQL `resolveReviewThread`) and merge.
6. **Exclusion comment.** When anything was excluded, post one Korean comment on the engine PR right after the merge: per case its path, verdict, the reason with the evidence run URL, the TEMP and revert shas. A PR or issue of another repository is written `CUBRID/<repo>#<n>` in it, never a bare `#<n>`, which GitHub links to the engine repository. (P17)
7. **Jira.** For every CBRD key the PR body says it fixes:

   ```bash
   bash .agents/skills/cubrid-pr-merge/scripts/jira-resolve.sh <CBRD-KEY> <Required|"Not Required"> [fix version]
   ```

   Before `jira-resolve.sh`, an issue assigned to the user gets its JIRA body and its `design.md`/`test.md` brought up to the merged commit and posted without asking: the drafts under `.git_ignored_dir/jira/<KEY>/` (written first with `cubrid-jira-issue-write` when there are none) are corrected for every commit after they were written — review fixes, later commits, the TC's final checks and numbers — the body goes up with `cubrid-jira update <KEY> --description-file <file> --from jira --server https://jira.cubrid.org --yes` and is read back and compared byte for byte, and both files are POSTed to `https://jira.cubrid.org/rest/api/2/issue/<KEY>/attachments`, downloaded again by the ids the POST returned and `cmp`-ed, and replace older attachments of the same names (DELETE of the old ids); the final report carries the attachment ids and the body's byte count. (P19)

   QA Scenario is `Required` when a TC PR of this engine PR has changed files at the merge (the bot merges it), `Not Required` when both have none. Fix version defaults to `guava`. The script reassigns the issue to the user whoever holds it, walks (Start Develop →) Accept the fix → Check in fix, verifies every step by reading the status back, and leaves an already-resolved issue alone. The script's `before:` line shows the QA Scenario the issue carried; when it differs from the computed one, the computed one is written and the final report says what it replaced. (P5) A standalone TC PR merge skips this step.
8. **The bot's TC merge.** After the Jira step, `gh pr view <n> -R CUBRID/<tc-repo> --json state,mergedAt,mergedBy` for each TC PR: one with changed files is MERGED by the bot, one without is CLOSED (TC Pin runs seconds after the develop push and retries every 5 minutes). One still OPEN goes into the final report as such and is left to the notifier, which routes the bot's comment on the engine PR; when that comment says the TC PR conflicts, TC develop is merged into `tc/pr-<N>` alone, the one single-repo merge there is, because the engine is already in develop. (P22)
9. **Close the state**: delete the PR's state file and its `MEMORY.md` line.
   **Clean up**, without asking: after the merge the session removes everything it and the earlier sessions of this PR left on the host — the engine and TC worktrees (`git worktree remove`), the installs under `~/optdebug`, `~/release` and the archive copies, probe and A/B databases, CTP run dirs and cores — with literal absolute paths, and the final report lists what was removed; a path another open PR or session still uses stays and is named. (P12)
   An engine worktree carries the cubrid-cci and cubrid-jdbc submodules, so `git worktree remove` refuses it (`working trees containing submodules cannot be moved or removed`): when `git -C <wt> status --short` and `git -C <wt> submodule foreach --quiet 'git status --short'` both print nothing, remove it with `git worktree remove --force <wt>`; a dirty one stays and is named. (P13)
10. **Final report** (Korean): merge commit, each Jira's final line from the script, the body bytes and attachment ids of P19, each TC PR's state after the bot (P22), excluded cases with verdicts, resolved threads, commits after approval, non-required CI failures.

## Stops

Stop the loop, change nothing more, and report with the evidence:

- A stop of `ci-test-result-handle` (an engine-caused failure, a case still failing after its exclusion, a fourth `/run rerun` on one head); this skill does not edit engine code.
- CI green on a draft engine PR, or with no approval.
- A TC diff line this PR does not mean (P21).
- A blocker this skill may not work around: engine PR closed by accident, a Jira transition or allowed value that is missing.

## Transition (temporary)

The bot merges TC PRs from CUBRIDQA-1742 on (ADR 0093). Sign: `gh pr view 9130 -R CUBRID/cubrid --json mergedAt` is not empty, or a TC PR was merged by `cubrid-tc-sync-bot`. Until it is seen, the TC PRs are merged by this skill before the engine PR, and the rules below replace step 3, step 8 and P21 (the TC PRs are merged by then); a session that sees the sign reports `[<route>] 진행: 새 gha-ci 모드 관측` and this section is deleted from every skill at once (`cubrid-orchestrate/principles.md`, "A transition rule is deleted the moment the new mode is seen"), each PITFALLS `- Rule:` only it carries becoming `- Retired rule (ADR 0093):`, case kept.

- `Check TC PRs` stays red until the TC PRs merge, so P20 does not apply before step 3; the invocation also approves TC PR close and merge.
- QA Scenario is `Required` when a TC PR of this engine PR merged with changes, `Not Required` when both were closed empty.
- A stale `Check TC PRs` gate is a stop.
- Step 3, before the switch (in P16 a judged TC PR is merged like any TC PR with changed files, and out of scope closes both as below; P10 applies before each TC PR's merge):

  3. **TC PRs** (`gh pr view <n> -R CUBRID/<tc-repo> --json state,isDraft,changedFiles,headRefOid,mergeStateStatus`), each of the two:
     - **No TC in the change set** (both TC PRs have 0 changed files): before closing them, run `cubrid-tc-author` for the issue. When it judges sql or shell, its TC PR joins the change set once its new cases pass in every one of three containerized CTP runs on the PR head's build — neither flaky nor always failing — and is merged like any TC PR with changed files; no `/run all` follows the added TC, the engine checks keep their green. When it judges the change out of scope, close both as below. (P16)
     - **0 changed files** (init commit only, or TEMP + revert): re-read `state,changedFiles,headRefOid` right before, close with the comment `No TC changes needed for CUBRID/cubrid#<N>.`, confirm `CLOSED`.
     - **changed files**: part of the change set, approved with the engine PR. `gh pr ready` if draft — Every PR of ours that leaves draft — the engine PR and each TC PR in either TC repo — gets `shparkcubrid` requested as a reviewer in the same step (`gh pr edit <n> -R CUBRID/<repo> --add-reviewer shparkcubrid`, checked in `gh pr view <n> -R CUBRID/<repo> --json reviewRequests`): he assigns the reviewers and leaves, or reviews it himself, so no other reviewer is picked at that step. (P18) — then squash-merge with a message that says `Related engine PR: CUBRID/cubrid#<N>` — never `Fixes`/`Closes`/`Resolves`, which would close the engine PR. Right after, confirm the engine PR is still OPEN at the expected head; a closed engine PR is a stop.
     - Before a TC PR with changed files is merged, every inline comment a human reviewer left on it has a commit that applies it or a reply that says why not (`gh api --paginate repos/CUBRID/<tc-repo>/pulls/<n>/comments`): an approval on the engine PR does not answer them, and QA reads an unanswered one as a review finding left open. (P10)
     - Then re-run the failed `Check TC PRs` gate, one at a time (`gh run rerun <run id> -R CUBRID/cubrid --failed`, `gh run watch ... --exit-status`); when both `github-checks / Check TC PRs` and `TC Merge Gate / Check TC PRs` are required, both must pass. A rerun reads `queued` with 0 jobs for its first seconds, so the gate is judged by `gh run watch`: a stale gate result pinned to the head, or a rerun that the watch leaves queued with 0 jobs, is a stop: no admin merge, no check manipulation. (P11) A `gh run watch` started in the same command as the rerun can still read the previous attempt and print `has already completed with 'failure'`, so the watch starts only after `gh run view <run id> --json attempt,status` shows the new attempt, and its own exit code is read, not that of a pipe after it. (P14)
