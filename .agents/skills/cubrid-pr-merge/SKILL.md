---
name: cubrid-pr-merge
description: Merge one CUBRID engine PR (or a standalone TC PR) unattended — CI brought to green through ci-test-result-handle, TEMP reverts, squash merge, Jira body and design.md/test.md brought up to the merged code and posted, Jira Resolved.
disable-model-invocation: true
---

# CUBRID PR merge

**Input**: one engine PR of `CUBRID/cubrid` (merge **and** Jira Resolved), or one TC PR URL (**merge only**, Jira untouched). One PR for each invocation.

**The invocation is the approval.** Do every step without a question: TEMP commits and reverts, syncs, `/run` comments, resolved threads, the squash merge, the Jira steps. Stop only at "Stops". Report to the user in Korean. `(P<n>)` points to the incident in `PITFALLS.md`.

The engine PR merges first. Then the bot (TC Pin) squash-merges its TC PRs with changes and closes the empty ones. This skill never merges, closes or readies a TC PR of an engine PR (ADR 0093). A green under temporary exclusion counts (ADR 0076).

## State

Keep the state in the auto-memory file of the PR (`pr<N>-merge-state.md` when there is none): the CI state of `ci-test-result-handle`, and the revert sha of each TEMP commit. At each start, read it and `gh pr view <N> -R CUBRID/cubrid --json state,headRefOid,mergeStateStatus`. A merged or closed PR ends the loop.

## 1. Get the CI green

- **Conflict with develop** (`mergeStateStatus: DIRTY`): go through the Overlap path of `cubrid-pr-sync`, push, and post `/run all`. The old green belongs to the old head. A worktree with an open merge belongs to another session: read `git status` there first. (P1)
- **Everything else up to green**, also a `Check TC PRs` failure (P20): invoke `ci-test-result-handle` on this PR. Its wake-up prompt here is `/cubrid-pr-merge <N>`. Its stops are also stops here.

## 2. After green

1. **Review.** The PR is not a draft and has one APPROVED review of anyone (`gh pr view <N> -R CUBRID/cubrid --json isDraft`, `gh api --paginate repos/CUBRID/cubrid/pulls/<N>/reviews`). If not, stop; never take it out of draft here. (P15) Later commits and new review requests do not block: list them in the report.
2. **No TC in the change set** (both TC PRs have 0 changed files): run `cubrid-tc-author` for the issue. (P16)
   - sql or shell: put the TC onto `tc/pr-<N>` after its new cases passed in three of three CTP runs on the build of the PR head. Request `shparkcubrid` on its TC PR. No new `/run all` is necessary.
   - Out of scope: leave both.
3. **Comments on the TC PRs.** Every inline comment of a person on a TC PR with changes has a commit or a reply that says why not (`gh api --paginate repos/CUBRID/<tc-repo>/pulls/<n>/comments`). (P10)
4. **Revert every TEMP commit**, newest first: `git revert --no-edit <sha>`, push, no force-push, no new `/run`.
5. **Check what the bot will merge** in each TC repository: `git fetch origin develop +refs/heads/tc/pr-<N>:refs/remotes/origin/tc/pr-<N>`, then `git diff --name-status origin/develop...origin/tc/pr-<N>`. It lists only the TC files of this PR, and each `D` line is intended. Any other line stops the merge. (P21)
6. **Squash message** in `.git_ignored_dir/scratch/pr<N>-squash.txt`. The subject is the PR title and ` (#<N>)`. The body is English plain text without markdown or backticks:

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

   Translate the Korean body and add what later commits changed. Write diagrams as prose. End Remarks with the paths of added TCs. Leave out the test history.
7. **Merge**: `gh pr merge <N> -R CUBRID/cubrid --squash --match-head-commit <headOid> --subject "..." --body-file <file>`, then `gh api repos/CUBRID/cubrid/commits/<mergeOid>`.
   - BLOCKED with green checks: `gh api -X PUT repos/CUBRID/cubrid/pulls/<N>/merge -f sha=<head> -f merge_method=squash` names the reason. For `All comments must be resolved`, resolve every open thread (GraphQL `resolveReviewThread`) and merge.
8. **Exclusion comment.** If cases were excluded, post one Korean comment on the engine PR: path, verdict, reason with the run URL, TEMP and revert shas. Write a PR of another repository as `CUBRID/<repo>#<n>`, never as a bare `#<n>`. (P17)
9. **Jira**, for every CBRD key that the PR body says it fixes (not for a standalone TC PR):
   - **First bring the texts up to the merged commit** when the issue is assigned to the user. No question is necessary. (P19)
     1. Correct the drafts under `.git_ignored_dir/jira/<KEY>/` for every commit after they were written; if there are none, write them with `cubrid-jira-issue-write`.
     2. `cubrid-jira update <KEY> --description-file <file> --from jira --server https://jira.cubrid.org --yes`, in the subshell with `set -a` of the `jira` skill (a plain `source` gives no credentials). Read the body back and compare it byte for byte before step 3.
     3. Replace `design.md` and `test.md` by `cubrid-jira-issue-write/rest.md`: POST, download by the new ids, `cmp`, DELETE the old ids.
   - **Then resolve**:

     ```bash
     bash .agents/skills/cubrid-pr-merge/scripts/jira-resolve.sh <CBRD-KEY> <Required|"Not Required"> [fix version]
     ```

     QA Scenario is `Required` when a TC PR of this PR has changed files at the merge, else `Not Required`. The default fix version is `guava`. When the `before:` line shows another QA Scenario, write the computed one and report what it replaced. (P5)
     JIRA wants the fix version in Planned Version(s) too. The script fills that field only when it is empty. When it holds another version, the script stops: report both values. (P23)
10. **The bot's TC merge**: `gh pr view <n> -R CUBRID/<tc-repo> --json state,mergedAt,mergedBy`. One with changes is MERGED, an empty one CLOSED; the bot tries again every 5 minutes. Report one that is still OPEN and leave it to the notifier. When the bot reports a conflict, merge TC develop into that `tc/pr-<N>` alone. (P22)
11. **Clean up without a question** (P12): the worktrees, the installs under `~/optdebug` and `~/release`, archive copies, probe databases, CTP run dirs and cores of all sessions of this PR. Use literal absolute paths. Leave and name what another open PR or session uses.
    - `git worktree remove` refuses an engine worktree because of its submodules. When `git -C <wt> status --short` and `git -C <wt> submodule foreach --quiet 'git status --short'` print nothing, use `git worktree remove --force <wt>`. Leave and name a dirty one. (P13)
    - Delete the state file of the PR and its line in `MEMORY.md`.
12. **Report**: the merge commit, the last line of the script for each Jira issue, the body bytes and attachment ids, the state of each TC PR, excluded cases with verdicts, resolved threads, commits after the approval, non-required failures, what was removed.

## Stops

Change nothing more and report with the evidence:

- a stop of `ci-test-result-handle`; this skill edits no engine code,
- a green CI on a draft, or without an approval,
- a line of the TC diff that this PR does not intend (P21),
- an engine PR that was closed by accident, or a Jira transition or value that is missing.
