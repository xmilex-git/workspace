# PITFALLS — the rules in SKILL.md and the syncs that produced them

Each `P<n>` is one rule. The **Rule** line is the exact sentence SKILL.md carries at the step named in
**Applies at**; keep the two byte-identical. **Source** is where the lesson lived before it was folded
in here (auto-memory slugs are deleted once absorbed; kept for traceability only).

Adding a case: one `Case (YYYY-MM-DD):` line under the rule it confirms, in the session that hit it.
A new rule only when no rule fits — then add the sentence to SKILL.md in the same commit.

### P1 — three repos or none
- Rule: Develop content reaches a PR only through this three-repo sync — never `git merge origin/develop` into one of the three branches alone; a single-repo merge that already exists is dropped (stash, reset to the remote tip, sync, fast-forward, pop), and before the sync the engine side is checked with `git merge-tree --write-tree HEAD origin/develop`, knowing that a clean merge-tree does not prove the merged head builds.
- Applies at: Run
- Case (2026-09-29, PR #7866): testcases develop was merged into `tc/pr-7866` alone to pick up `cbrd_26473.answer_cci`; the user: "develop 머지할거면 세 레포 다 머지하는 /cubrid-pr-sync 를 사용해야한다??" The three branches are validated as a set in CI; one repo ahead is engine↔testcases skew (ctp-run P3).
- Case (2026-10-01, PR 8009 against #7991): the pushed merge `0a9e157a3` did not compile against #7991's new `new_memoize_storage (…, bool match_only)` and duplicated #7991's memo renewal; `1fbdbe1c4` fixed it. The user asked for the intent check ("7991 이 하고자 했던 일과 8009가 하고자 하는 일이 전부 해결되는지를 봐야할거같네"), which became the Overlap section.
- Case (2026-11-02, PR 8317 review round): following the general "fetch and rebase before committing" rule, the lead rebased the pushed engine branch onto develop alone and gated that build; the CTP run on the un-synced `tc/pr-8317` gave 69 NOKs that were only develop's new trace and plan text, and pushing would have needed a force-push. The branch was rebuilt as fork head + the new commit, the three develop tips merged locally (P3) and the gate rerun with `TC_REF=<local tc merge sha>`.
- Source: memory:develop-merge-via-pr-sync

### P2 — on OVERLAP, CI gates when the user asked for `/run all`
- Rule: When the user's request already includes `/run all`, an OVERLAP is handled with the local merges, conflict resolution, the intent check and `-fsyntax-only` of the changed TUs (optdebug and release compile commands) only — then confirm the develop tips are unchanged, push all three, rerun the script (SKIPPED/VERIFIED), post `/run all`, and read the CI run; without a `/run all` ask, the local optdebug build and CTP gate of step 4 apply.
- Applies at: Overlap
- Case (2026-10-27, PR 8207 sync #4): the sync stopped on OVERLAP, the local merge was done, and the skill's local optdebug+CTP gate was launched; the user: "어이 로컬 ctp하지말고 /run all로 검증해라" — CI runs the same suites, so the local gate only delayed the push.
- Source: memory:pr-sync-overlap-verify-via-run-all (this rule replaced an unconditional step 4 on 2026-10-28)

### P3 — when the script cannot merge
- Rule: When the engine merge conflicts or the engine branch carries unpushed local commits, all three merges are done locally against develop tips pinned once (engine conflicts by hand; each TC repo's develop into its local `tc/pr-<N>`), the gate runs with `TC_REF=<local merge sha>` (the runner resolves local commits), all three are pushed, and the script runs only to verify (every repo SKIPPED/VERIFIED); if develop moved after the pin, the local merges are redone rather than letting the script merge new commits unbuilt.
- Applies at: Overlap
- Case (#374, PR 8022 against #7866): the engine branch had local commits not yet pushed, so the server-side script could not be used; the three local merges, a `TC_REF=<sha>` gate and a verify-only script run were the path.
- Source: memory:develop-merge-via-pr-sync

### P4 — BLOCKED with green checks is a stale sweep
- Rule: An engine PR at `mergeStateStatus: BLOCKED` with an approved review and a `Check TC PRs` FAILURE titled "TC changes are not on TC develop yet" is the TC Merge Gate's 15-minute `resweep` posting into another check suite on the same head — a later gate success lands elsewhere and never clears it; the fix is moving the head (any push, for example this sync's merge), and after an engine PR close/reopen the recreated empty draft TC PRs block the gate until they are closed and the failed gate job is re-run.
- Applies at: Run
- Case (2026-10-08, #8058): the rollup kept the sweep's FAILURE although the gate workflow had succeeded; a user PAT cannot post check runs, so only a new head cleared it. Close/reopen (`tc-branch-finalize.yml`, `tc-branch-sync.yml`): closing deletes both `tc/pr-<N>` branches and their draft PRs; reopening recreates them from TC develop with new drafts; wait for the finalize run before reopening or the sync skips "branch exists" and the finalize deletes it afterwards; `/run` needs `tc/pr-<N>` to exist but not an open TC PR.
- Source: memory:tc-merge-gate-stale-sweep-check

### P5 — a passed run is left alone; a mismatch moves the TC branch back
- Rule: A PR whose `/run all` or `/run rerun` passed is left as it is and gets no develop sync; when the engine head and a `tc/pr-<N>` branch disagree (the TC branch carries a newer develop's testcases than the engine head), the TC branch is moved back to the develop line the engine head was built on instead of merging develop into all three
- Applies at: Run, before any `/run`
- Case (2026-11-10, #8470): after `/run rerun` was posted, develop had moved 6 commits that overlapped all 11 files of the PR, and the sync script stopped on OVERLAP; merging would have cost a local merge, build and gate of all three repos. The user: "rerun 통과하면 sync 하지말고 그냥 두자. 앞으로도. 만약 엔진 - tc 어긋남이 발생하면 tc 브랜치를 develop 선으로 후퇴시키는 방안으로 앞으로는 처리하자." Moving a pushed TC branch back needs a force-push or a rebuilt branch: confirm the push with the user the first time.
- Case (2026-12-05, #8960): the bot cut both `tc/pr-8960` branches from TC develop hours after the engine base 9506a1b8e2, so run 47335081404 failed shell cbrd_28503 (TIMEOUT HANG, engine 7b1239e7b1 missing) and sql cbrd_27929 (engine f584d6335b missing: its tb x tc derived table filled the CI disk, `pgbuf_allocate_bcb` asserted `r != -1123`, 19 later cases lost the server, the release cci shard hung 2 h); the branches were rebuilt as the last TC develop commit before each unpaired TC + the bot's empty chore commit (+ the PR's own TC cherry-picked) and pushed with `--force-with-lease=<old tip>`, then `/run rerun`. The first-time confirmation was given by the user on 2026-12-05; the TC PR's inline comments stayed attached because the TC file blob was unchanged.

### P6 — a TC-only sync is followed by `/run rerun`
- Rule: After a sync that moved only the TC branches (engine head unchanged), post `/run rerun <failed run id>`, not `/run all`: the rerun runs only the failed cases and reads the latest `tc/pr-<N>` branches; a changed engine head needs `/run all`.
- Applies at: Run, after a sync
- Case (2026-10-28, #8207): the user said `/run rerun` reruns only the failed cases and reads the latest tc/pr-N branches, so a full `/run all` after a TC-only sync is wasted.
- Source: memory:tc-only-sync-then-run-rerun

### P7 — another PR's early TC is reverted on the TC branch, temporarily
- Rule: When a PR's CI fails only on cases another PR's TC put on TC develop before its engine PR merged, push a commit titled "[TEMP, revert before merge]" to `tc/pr-<N>` that removes those cases (or takes the answers an open TC PR already fixed for them), post `/run rerun <run id>`, record the commit sha in the PR's state, and undo it with a `git revert` commit (no force-push) before the TC PR is merged or closed — never a three-repo develop sync for this.
- Applies at: Run, on a CI NOK
- Case (2026-11-15, #8509, CMS cases of CBRD-27601): a develop sync of all three repos was proposed; the user: "tc쪽에 해당건들 revert하는 커밋 넣어서 테스트 run rerun으로 통과시키고 머지전에 해당 커밋빼고 머지하면됨."
- Case (2026-12-05, #8960 / #8938 / #8978): `_13_issues/_26_2h/cbrd_28239` failed on every head since CBRD-28345 because its TC develop answer predates the hash join trace; cubrid-testcases#4755 (draft) fixes the answer, and the CI results of all three PRs matched it with 0 diff lines. The TEMP commits took that answer instead of deleting the case (6e6984126 / 3bb3a8d1c / 12f99a707, one file each, made with a scratch index and `git commit-tree` so no peer worktree was touched), each proven by `just ctp sql _13_issues/_26_2h` on the PR's optdebug install with `TC_REF=<TEMP sha>` before the fast-forward push.
- Source: memory:ci-cross-pr-tc-nok-temp-revert

### P8 — the cases a sync brings are read against the PR's behavior changes
- Rule: Before `/run all` or `/run rerun` follows a sync, the cases the sync brought onto `tc/pr-<N>` (`git diff --stat <old tip>..<new tip> -- sql medium shell`) are grepped for the constructs the PR's behavior changes name (the 동작 변화 list of its body: a stored function in a parallel index scan, a plan line, an error code); a case from TC develop that relies on the changed behavior is revised on `tc/pr-<N>`, proven on the develop build and the PR head, and pushed with the sync, and the PR body names it beside the other changed TCs.
- Applies at: Run, after a sync
- Case (2026-11-28, #8782): the sync of 11-27 brought `cbrd_28430` (private-ex #5210, merged that day), whose parallel index scans all carry `max(f_pe(b))`, a PARALLEL_ENABLE stored function that keeps the heap lookup in key order. The PR opens the index scan of a block that calls a stored function without workers (its Implementation 5), so run 46009935436 failed that one shell case at its positive control (`px_workers=none`) while develop `f638ca0958` and four other PRs passed it. The intent check of the OVERLAP had read only the engine files both sides changed. Fixed on `tc/pr-8782` (`50e23b0d1`: `cost_heap_fetch_per_oid=1` in place of the function), proven on the build before CBRD-28430 (7 checks NOK), develop and the PR head (11/11), then `/run rerun`.

### P9 — a case that fails only in a one-shard rerun gets a full sql run
- Rule: A `/run rerun` runs every failed case's whole top-level directory in one shard (`par=1`, directories in name order), so a case that fails only there — it inherits session variables or server state from the directories ahead of it — is cleared by `/run sql sql_by_cci` (ten shards split by top-level directory), never by another rerun; read the rerun's `plan/cases.list` and the case in `failed.list` of recent full runs before calling it the PR's.
- Applies at: Run, after a `/run rerun`
- Case (2026-12-05, #8937 / #8960): `_36_guava/cbrd_27510/cases/01_fetch_gate_probes` (`set @p = 0.5` → -1071 ER_SES_TOO_MANY_VARIABLES: the session already held the variables earlier cases set without DROP VARIABLE) and `_36_guava/cbrd_27379/cases/02_hash_join_mode` (spill `reversed: true`, RUNTIME FILTER without `off after`; cci too) failed in the four reruns whose one shard ran all ~2,010 `_13_issues` cases first (#8948 47468623816, #8960 47495176740, #8937 47499532362, #8878 47500858425), passed in the five reruns holding 0 or ~600 `_13_issues` cases, and in none of 207 finished full runs (`_13_issues` = shard 03, `_36_guava` = shard 09) showed these diffs; one failed `_13_issues` case alone made a 2,017-case rerun (47496842610). The 27379/02 NOKs of three full runs (47316871421, 47340609604, 47465847937) were other diffs of those PRs (predicate order 32 lines, pre-CBRD-28345 trace 938 lines), first misread as reruns.
- Case (2026-12-05, the same two PRs): `/run sql sql_by_cci` on the unchanged heads (#8960 run 47507039019 on TC 6e6984126, #8937 run 47507045914 on TC d6caf4fef) passed sql and sql_by_cci with 0 NOK over 17,994 / 17,990 cases each, `_36_guava` in shard 09.
