---
name: cubrid-pr-sync
description: Synchronizes a CUBRID engine PR branch with develop, and its public and private TC branches where they conflict with their develop or need a newer TC. Use when the user provides a CUBRID/cubrid PR number or URL and asks to update, refresh, or sync the PR branches.
---

# CUBRID PR sync

Update these branches from one CUBRID engine PR number, the first every time and the other two only when the rule under [Run](#run) takes them:

- the engine PR head branch from `CUBRID/cubrid:develop`
- `CUBRID/cubrid-testcases:tc/pr-<number>` from its `develop`
- `CUBRID/cubrid-testcases-private-ex:tc/pr-<number>` from its `develop`

Terms: **sync** = this merge of develop into the PR's engine branch, and into each `tc/pr-<N>` that needs it; **OVERLAP** = a file that a behind branch and its develop both changed since their merge base (the script stops, exit 3); **intent check** = listing what the PR and each overlapping develop commit set out to do and checking every item against the merged code. The syncs behind every `(P<n>)` are in `PITFALLS.md`.

## Run

Every `/run all` follows a sync (`cubrid-pr-sync`) right before it, and so does every push that follows a failed run: the sync merges develop into the engine branch every time, and into a `tc/pr-<N>` only when that branch conflicts with its develop or this PR must change or exclude a TC that develop added or changed after `tc/pr-<N>` was made. An engine fix is committed on the synced engine branch and pushed with the sync, then `/run all`; a TC-side fix (our TC's answer, a TEMP exclusion) goes onto `tc/pr-<N>` after the sync, then `/run rerun <run id>` when the sync left the engine head where it was and `/run all` when it moved it. (P10) gha-ci merges develop into the three branches for every `/run` anyway (a merged run, ADR 0093); the engine sync is still done, never skipped on that ground.

Develop content reaches a PR only through this sync — never `git merge origin/develop` into a `tc/pr-<N>` while the engine branch stays behind; a merge made outside it is dropped (stash, reset to the remote tip, sync, fast-forward, pop), and before the sync the engine side is checked with `git merge-tree --write-tree HEAD origin/develop`, knowing that a clean merge-tree does not prove the merged head builds. (P1) The one exception is after the engine merge: a TC PR the bot could not merge for a conflict gets TC develop merged into its `tc/pr-<N>` alone (`cubrid-pr-merge` P22).

A PR whose `/run all` or `/run rerun` passed gets no develop sync until something must be pushed to it (a review fix, a TC conflict at the merge gate). (P5)

After a sync that moved only the TC branches (engine head unchanged), post `/run rerun <failed run id>`, not `/run all`: the rerun runs only the failed cases and reads the latest `tc/pr-<N>` branches; a changed engine head needs `/run all`. (P6)

Before `/run all` or `/run rerun` follows a sync, the cases the sync brought onto `tc/pr-<N>` (`git diff --stat <old tip>..<new tip> -- sql medium shell`) are grepped for the constructs the PR's behavior changes name (the 동작 변화 list of its body: a stored function in a parallel index scan, a plan line, an error code); a case from TC develop that relies on the changed behavior is revised on `tc/pr-<N>`, proven on the develop build and the PR head, and pushed with the sync, and the PR body names it beside the other changed TCs. (P8)

A finished CI run after a sync — failures, reruns, a temporary exclusion on `tc/pr-<N>`, a case that fails only in a one-shard rerun — is handled by `ci-test-result-handle`.

When the user supplies a PR number or `https://github.com/CUBRID/cubrid/pull/<number>`, run immediately without asking for repository paths or confirmation:

```bash
bash .agents/skills/cubrid-pr-sync/scripts/sync.sh <PR-number-or-URL> [public-tc] [private-tc]
```

Naming a TC repository merges its develop into `tc/pr-<N>` too (a newer TC is needed); without it the script leaves a TC branch that is only behind (`LEFT`) and stops on one whose TC PR conflicts (`CONFLICT`, exit 3).

The script requires an authenticated `gh` with push access to all three target repositories. It performs a full preflight before writing, pins each `develop` tip, creates merge commits only for branches that are behind, fails fast on the first merge error, and verifies that every branch it took contains its pinned `develop` commit. It never rebases or force-pushes.

The preflight stops on an **overlap**: a file that a behind branch and develop both changed since their merge base. GitHub merges server-side and pushes at once, before anything builds, so an overlap that merges cleanly can still break the build or carry one fix twice (PR 8009 against #7991, 2026-10-01). On an overlap the script prints `OVERLAP` lines, merges nothing, and exits 3; continue with [Overlap](#overlap).

Report the script's per-repository `MERGED`, `SKIPPED` or `LEFT` result and final verification; when the engine branch was `MERGED`, say that nothing has built its new head yet. Do not wait for GitHub Actions or CircleCI; mention that new checks may still be running.

If a run partially succeeds, fix the reported conflict or permission problem and rerun the same input. Already-current branches are skipped.

A `Check TC PRs` failure (the TC Merge Gate comment `Merge Blocked`: a TC PR of this PR conflicts with TC develop, is onto another base, or a `tc/pr-<N>` with changes has no open TC PR) is fixed on the TC branch — a conflict by the sync, which then takes that TC branch too, a new `/run all` and then a re-run of that check (`gh run rerun <its run id> -R CUBRID/cubrid --failed`; it runs no TC, so `/run` alone does not lift its block) — never by 'Update branch' on the TC PR alone while the engine green stands. (P11)

## Local checkouts and CI

- Engine worktrees live under `~/dev/cubrid-worktree/<name>` (`develop` is the shared base), public TC under `~/dev/cubrid-tc-worktree/<name>`, private-ex under `~/dev/cubrid-tc-ex-worktree/<name>`; for a local merge, add a worktree for the PR's branch (`git -C ~/dev/cubrid-worktree/develop worktree add ../pr-<N> <branch>`) rather than checking out in a peer's worktree. Remotes: `origin` = CUBRID (push disabled), `fork` = xmilex-git; engine PR branches push to `fork`, `tc/pr-<N>` branches push to `origin` of the TC repos. Pushes are fast-forward only; nothing is force-pushed. An engine push runs the engine repo's pre-push hook, CI's `code-style` check over the files changed since the merge-base with `origin/develop` (`cubrid-pr-create` P2): fetch `origin develop` before pushing a local develop merge, and when the hook blocks, run `.github/workflows/codestyle.sh` on the files it lists, commit, and push again.
- A single-repo merge that is already on the remote is left in place (no force-push); the sync then brings the other two repos to the same develop tips.
- `/run all` is posted with `gh pr comment <N> -R CUBRID/cubrid --body '/run all'`; report the comment URL and read the run's verdicts once it finishes (`gh pr checks <N> -R CUBRID/cubrid`, per-case results on the gha-ci artifact server — `cubrid-pr-review/runtime.md`).

## Overlap

Merge locally against the develop tips the `STOPPED` line prints, and push only what has built and passed:

1. Merge those tips into the local engine PR branch and each local `tc/pr-<number>` the sync takes (a `CONFLICT`, or a newer TC is needed), and leave the others out of the steps below, resolving any conflict by hand. When the script reported GitHub's 300-file limit instead of file names, list the shared files locally with `comm -12` over `git diff --name-only <merge-base> <branch>` and `git diff --name-only <merge-base> <develop>`.
2. Read develop's change to every overlapping file beside the PR's. A clean merge breaks in two ways: develop changed the signature of a function the PR calls, or both sides fixed one defect differently.
3. List what the PR set out to do and what each develop commit that touched an overlapping file set out to do. Check every item against the merged code and the TCs that cover it, and bring any conflict between the two to the user before building.
4. An OVERLAP is handled with the local merges, conflict resolution, the intent check, `-fsyntax-only` of the changed TUs (optdebug and release compile commands) and, when the merge touched engine code, an optdebug build with a `just ctp` subset of the overlapping files' test directories — then confirm the develop tips are unchanged, push all three, rerun the script (SKIPPED/VERIFIED), post `/run all`, and read the CI run: a PR's whole-suite gate is its CI run, never a local whole-suite CTP (ADR 0081). A subset runs with `TC_REF=<local public-tc merge sha>` for sql and medium and the local private-ex merge sha for shell (per the `cubrid-build` and `ctp-run` skills). (P2)
5. Push all three, check that the develop tips still equal the ones the script printed, and rerun the script: every repository must show `SKIPPED` and `VERIFIED`. If develop moved, the rerun would merge the new commits unbuilt; redo the local merges instead.
6. When the engine merge conflicts or the engine branch carries unpushed local commits, all three merges are done locally against develop tips pinned once (engine conflicts by hand; each TC repo's develop into its local `tc/pr-<N>`), the gate runs with `TC_REF=<local merge sha>` (the runner resolves local commits), all three are pushed, and the script runs only to verify (every repo SKIPPED/VERIFIED); if develop moved after the pin, the local merges are redone rather than letting the script merge new commits unbuilt. (P3)
