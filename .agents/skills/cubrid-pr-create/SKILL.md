---
name: cubrid-pr-create
description: Open a GitHub pull request for the CUBRID project. Use this when the user wants to create a PR for their CUBRID changes ('PR 만들어', 'PR 올려', '풀리퀘').
---

# CUBRID PR creator

`/cubrid-pr-create [CBRD-XXXXX] [base branch]`. `(P<n>)` points to the PR in `PITFALLS.md`.

**Read [tone_guide.md](./tone_guide.md) before you draft.** It governs the body: the skeleton, the length, the sentences.

## Title

`[CBRD-XXXXX] <JIRA ticket title, verbatim>`

- The number comes from the argument or the branch (`cbrd-26583-oos-compact` → `CBRD-26583`); else ask.
- Get the title with `/jira CBRD-XXXXX`. If it cannot be read, ask the user for it. Never write a title of your own.
- A Korean title stays Korean. Do not propose another one unless the user asks for a rename. (P1)

## Steps

1. **Look at the state**: `git status`, `git branch -vv`, `git remote -v`. If there are changes without a commit, ask the user: continue or commit first? If the branch has a PR already, show it and stop.
2. **Find the parameters.**
   - Base: `feat/oos*` → `feat/oos`; `CBRD-*` → `develop`; `cubvec/*` → `cubvec/cubvec`; else ask.
   - Target: `CUBRID/CUBRID`. Head: `<github-user>:<branch>` on the fork of the user.
3. **Read the change**: `git fetch <upstream-remote> <base-branch>`, `git log --oneline <upstream>/<base>..HEAD`, then the full `git diff <upstream>/<base>...HEAD`. Read the ticket with `/jira CBRD-XXXXX`.
4. **Run the formatter** ("Before every push"), so that the body describes the commits that you push.
5. **Draft** the title and the body by `tone_guide.md`. Use the example nearest in size, and [`pr-corpus/`](./pr-corpus/) (76 PRs, #4432–#6911) for the length. Describe the full change, not each commit. Do the self-check.
6. **Show the draft to the user and get the confirmation before you create the PR.**
7. **Push** to the fork, never directly to `CUBRID/cubrid`: `git push <fork-remote> <branch> -u`.
8. **Create** the PR and print its URL:

   ```bash
   gh pr create --repo CUBRID/CUBRID \
     --draft \
     --base <base-branch> \
     --head <user>:<branch> \
     --assignee xmilex-git \
     --title "[CBRD-XXXXX] Title" \
     --body "$(cat <<'EOF'
   http://jira.cubrid.org/browse/CBRD-XXXXX

   <한 문장 요약 (Purpose가 두 문단 이상일 때)>

   ### Purpose

   한국어 산문...
   EOF
   )"
   ```
9. **Subscribe the user to the two bot TC PRs**: when the comment "TC Branches Ready" is on the PR, run
   `~/mail-channel/target/release/mail-channel catch-up`. Without the subscription, GitHub sends no mail about a comment on them (ADR 0104).

## Before every push to the engine branch (P2)

Do this inside the engine worktree. `<pushed-base>` is the last pushed head, or `git merge-base HEAD origin/develop` for a first push.

1. `export PATH=/etc/dev4_skeleton/install/bin:$PATH` (GNU indent 2.2.11, as in the CI).
2. `for f in $(git diff --name-only <pushed-base> HEAD -- 'src/*.c' 'src/*.h' 'src/*.cpp' 'src/*.hpp'); do bash .github/workflows/codestyle.sh $f; done`. In zsh, never loop over `for f in $F`. When no `file~` backups appear, the formatter did not run.
3. Commit its diff. `git diff --stat` is then empty. A commit of whitespace only needs no build.

- **The pre-push hook blocks a push that the CI's `code-style` would fail** (installed by `just install-engine-hooks`). Then run `codestyle.sh` on the files that it lists, and commit.
- **C++ constructs in a `.c` file** (`template <...>`, `if constexpr`, `std::index_sequence`) break GNU indent for all later functions. (P3)
  - Put exactly that block between `/* *INDENT-OFF* */` and `/* *INDENT-ON* */`, in a whitespace-only commit of its own.
  - Check with `indent -l120 -lc120 -st <file>`, never in place. Compare with the develop base to separate the hunks of the PR from older ones.
