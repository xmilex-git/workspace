---
name: cubrid-pr-sync
description: Synchronizes a CUBRID engine PR branch with develop, and its public and private TC branches where they conflict with their develop or need a newer TC. Use when the user provides a CUBRID/cubrid PR number or URL and asks to update, refresh, or sync the PR branches.
---

# CUBRID PR sync

A sync merges develop into the branches of one engine PR: always into the engine branch, and into a `tc/pr-<N>` of `CUBRID/cubrid-testcases` or `CUBRID/cubrid-testcases-private-ex` only when it is necessary. `(P<n>)` points to the sync in `PITFALLS.md`.

- **overlap**: a file that a behind branch and its develop both changed since their merge base. The script stops (exit 3).
- **intent check**: a list of what the PR and each overlapping develop commit want to do, with every item checked against the merged code.

## When to sync (P10)

- **Before every `/run all`, and before every push after a failed run.** The engine branch always takes develop, although gha-ci also merges it.
- A `tc/pr-<N>` takes its develop only when it conflicts with it, or when this PR must change or exclude a TC that develop added or changed after the branch was made.
- **After the sync**: an engine fix goes onto the synced engine branch, with `/run all`. A TC-side fix (an answer, a TEMP exclusion) goes onto `tc/pr-<N>`.
- **Which run**: `/run rerun <failed run id>` when the engine head did not move, else `/run all`. The rerun reads the latest `tc/pr-<N>`. (P6)
- **A PR whose run passed gets no sync** until something must be pushed (a review fix, a TC conflict at the merge gate). (P5)
- **Never merge develop into a `tc/pr-<N>` while the engine branch stays behind.** Drop such a merge: stash, reset to the remote tip, sync, fast-forward, pop. The one exception is after the engine merge (`cubrid-pr-merge` P22). (P1)

**Before the run**, search the cases that the sync brought (`git diff --stat <old tip>..<new tip> -- sql medium shell`) for the constructs of the PR's 동작 변화 list: a plan line, an error code, a function. Revise a case that needs the changed behavior on `tc/pr-<N>`, prove it on the develop build and on the PR head, push it with the sync, and name it in the PR body. (P8)

## Run

Run it immediately, without a question:

```bash
bash .agents/skills/cubrid-pr-sync/scripts/sync.sh <PR-number-or-URL> [public-tc] [private-tc]
```

- Name a TC repository to merge its develop too. Without a name, the script leaves a branch that is only behind (`LEFT`), and stops on a TC PR that conflicts (`CONFLICT`, exit 3).
- It makes merge commits only, checks everything before it writes, and verifies that each branch has its pinned develop commit. It never rebases or force-pushes. It needs `gh` with push access.
- **`OVERLAP` lines, exit 3**: nothing is merged. Go to "Overlap". A clean server-side merge can still break the build.
- After a partial success, correct the reported problem and run the same input again. Current branches are skipped.
- **Report** `MERGED`, `SKIPPED` or `LEFT` for each repository and the verification. When the engine branch is `MERGED`, say that nothing has built its new head yet. Do not wait for the CI.

The result of the CI run, also a `Check TC PRs` failure at the merge gate, belongs to `ci-test-result-handle`. (P11)

## Local checkouts

| | Worktrees | Push to |
|---|---|---|
| engine | `~/dev/cubrid-worktree/<name>` | `fork` (xmilex-git) |
| public TC | `~/dev/cubrid-tc-worktree/<name>` | `origin`, only `tc/pr-<N>` |
| private-ex TC | `~/dev/cubrid-tc-ex-worktree/<name>` | `origin`, only `tc/pr-<N>` |

- Add a worktree for a local merge: `git -C ~/dev/cubrid-worktree/develop worktree add ../pr-<N> <branch>`. Never check out in the worktree of another session.
- Push fast-forward only. A merge that is already on the remote stays.
- Before you push a local develop merge of the engine, fetch `origin develop`: the pre-push hook checks the style of all files changed since the merge-base (`cubrid-pr-create` P2).

## Overlap (P2)

Merge locally against the develop tips of the `STOPPED` line. Push only what is built and passed.

1. Check the engine side with `git merge-tree --write-tree HEAD origin/develop`. A clean result does not prove that the head builds. (P1)
2. Merge the tips into the local engine branch and into each `tc/pr-<N>` that the sync takes. Resolve conflicts by hand. When the script reported the 300-file limit of GitHub, list the shared files with `comm -12` over `git diff --name-only <merge-base> <branch>` and `git diff --name-only <merge-base> <develop>`.
3. Read develop's change of every overlapping file beside the PR's. A clean merge breaks in two ways: a changed signature of a function that the PR calls, or one defect corrected by both sides.
4. Do the intent check. Bring a conflict of intent to the user before you build.
5. Run `-fsyntax-only` on the changed TUs with the optdebug and release commands. When the merge touched engine code, also make an optdebug build and run a `just ctp` subset over the test directories of the overlapping files. Use `TC_REF=<local public-tc merge sha>` for sql and medium, and the private-ex merge sha for shell. The full suites run in the CI, never here (ADR 0081).
6. Check that the develop tips are still the pinned ones. If develop moved, do the local merges again: the script would merge the new commits without a build.
7. Push all branches. Run the script again: every repository shows `SKIPPED` and `VERIFIED`. Post `/run all`.

Do the same with all three branches when the engine merge conflicts, or when the engine branch has local commits that are not pushed. (P3)
