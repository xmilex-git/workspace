# PITFALLS — the cases behind the rules

`### P<n>` holds the cases that paid for the rule marked `(P<n>)`. The rule itself is only in `SKILL.md` or a file that `SKILL.md` names.

For a new case, add one `- Case (YYYY-MM-DD):` line under its rule. For a new rule, write the rule in `SKILL.md` and its entry here in the same commit. A `Case (reason)` line gives the why of a rule.

### P1 — no TC branch ahead of the engine branch
- Case (2026-09-29, PR #7866): testcases develop was merged into `tc/pr-7866` alone to pick up `cbrd_26473.answer_cci`; the user: "develop 머지할거면 세 레포 다 머지하는 /cubrid-pr-sync 를 사용해야한다??" The three branches are validated as a set in CI; one repo ahead is engine↔testcases skew (ctp-run P3).
- Case (2026-10-01, PR 8009 against #7991): the pushed merge `0a9e157a3` did not compile against #7991's new `new_memoize_storage (…, bool match_only)` and duplicated #7991's memo renewal; `1fbdbe1c4` fixed it. The user asked for the intent check ("7991 이 하고자 했던 일과 8009가 하고자 하는 일이 전부 해결되는지를 봐야할거같네"), which became the Overlap section.
- Case (2026-11-02, PR 8317 review round): following the general "fetch and rebase before committing" rule, the lead rebased the pushed engine branch onto develop alone and gated that build; the CTP run on the un-synced `tc/pr-8317` gave 69 NOKs that were only develop's new trace and plan text, and pushing would have needed a force-push. The branch was rebuilt as fork head + the new commit, the three develop tips merged locally (P3) and the gate rerun with `TC_REF=<local tc merge sha>`.
- Source: memory:develop-merge-via-pr-sync

### P2 — on OVERLAP, the PR's CI is the whole-suite gate
- Case (reason): PR 8009 against #7991 (2026-10-01): GitHub merges server-side and pushes at once, before anything builds, so an overlap that merges cleanly can still break the build or carry one fix twice.
- Case (2026-10-27, PR 8207 sync #4): the sync stopped on OVERLAP, the local merge was done, and the skill's local optdebug+CTP gate was launched; the user: "어이 로컬 ctp하지말고 /run all로 검증해라" — CI runs the same suites, so the local gate only delayed the push.
- Case (2026-12-06, user decision with the orchestration skills): with several work sessions sharing this host, every whole-suite CTP of a PR moved to its CI `/run all`; the rule lost its "when the user asked" condition and the local step 4 shrank to the build and the overlapping directories' subset (ADR 0081).
- Source: memory:pr-sync-overlap-verify-via-run-all (this rule replaced an unconditional step 4 on 2026-10-28); widened 2026-12-06

### P3 — when the script cannot merge
- Case (#374, PR 8022 against #7866): the engine branch had local commits not yet pushed, so the server-side script could not be used; the three local merges, a `TC_REF=<sha>` gate and a verify-only script run were the path.
- Case (2026-12-21, PR 9349 review round 2): develop moved twice while the re-merged head built and gated (3 engine commits each time, a header change rebuilding 500-1400 targets on a host at load 100+). The second move added a declaration next to the one the PR deletes in `heap_file.h`, so `git merge-tree --write-tree HEAD origin/develop` conflicted: a push at the earlier pin would have failed gha-ci's merged run at its merge step. Before the push, the newest develop goes through `git merge-tree` against the gated head; a conflict, or a develop change to the PR's files, means the merges are redone.
- Source: memory:develop-merge-via-pr-sync

### P5 — a passed run is left alone; a mismatch moves the TC branch back
- Case (2026-11-10, #8470): after `/run rerun` was posted, develop had moved 6 commits that overlapped all 11 files of the PR, and the sync script stopped on OVERLAP; merging would have cost a local merge, build and gate of all three repos. The user: "rerun 통과하면 sync 하지말고 그냥 두자. 앞으로도. 만약 엔진 - tc 어긋남이 발생하면 tc 브랜치를 develop 선으로 후퇴시키는 방안으로 앞으로는 처리하자." Moving a pushed TC branch back needs a force-push or a rebuilt branch: confirm the push with the user the first time.
- Case (2026-12-05, #8960): the bot cut both `tc/pr-8960` branches from TC develop hours after the engine base 9506a1b8e2, so run 47335081404 failed shell cbrd_28503 (TIMEOUT HANG, engine 7b1239e7b1 missing) and sql cbrd_27929 (engine f584d6335b missing: its tb x tc derived table filled the CI disk, `pgbuf_allocate_bcb` asserted `r != -1123`, 19 later cases lost the server, the release cci shard hung 2 h); the branches were rebuilt as the last TC develop commit before each unpaired TC + the bot's empty chore commit (+ the PR's own TC cherry-picked) and pushed with `--force-with-lease=<old tip>`, then `/run rerun`. The first-time confirmation was given by the user on 2026-12-05; the TC PR's inline comments stayed attached because the TC file blob was unchanged.
- Case (2026-12-14, ADR 0093): once the bot merges TC PRs only after their engine PRs, TC develop holds no TC ahead of its engine from a `tc/pr-*` branch, and a merged run tests `tc/pr-<N>` with E's pin row; the move back of a TC branch stays only for the transition. A passed PR still gets no sync without a push (the user's 2026-12-14 decisions kept it).

### P6 — a TC-only sync is followed by `/run rerun`
- Case (2026-10-28, #8207): the user said `/run rerun` reruns only the failed cases and reads the latest tc/pr-N branches, so a full `/run all` after a TC-only sync is wasted.
- Source: memory:tc-only-sync-then-run-rerun

### P8 — the cases a sync brings are read against the PR's behavior changes
- Case (2026-11-28, #8782): the sync of 11-27 brought `cbrd_28430` (private-ex #5210, merged that day), whose parallel index scans all carry `max(f_pe(b))`, a PARALLEL_ENABLE stored function that keeps the heap lookup in key order. The PR opens the index scan of a block that calls a stored function without workers (its Implementation 5), so run 46009935436 failed that one shell case at its positive control (`px_workers=none`) while develop `f638ca0958` and four other PRs passed it. The intent check of the OVERLAP had read only the engine files both sides changed. Fixed on `tc/pr-8782` (`50e23b0d1`: `cost_heap_fetch_per_oid=1` in place of the function), proven on the build before CBRD-28430 (7 checks NOK), develop and the PR head (11/11), then `/run rerun`.

### P10 — every tested push carries develop on the engine branch, and on a TC branch that needs it
- Case (2026-12-14): asked whether the routine three-repo sync could stop now that `/run` tests the merge with develop (CUBRIDQA-1741; recommendation: sync only on a conflict, per repository), the user: "run all 하기전에 무조건 3레포 sync를 맞추고, 그 run이 실패했을때 엔진쪽에 커밋을 넣고 push하기전에 무조건 sync를 3레포 맞추고 push하게끔 … tc쪽 수정은 sync 후에 수정넣어서 run all 혹은 run rerun" (`cubrid-orchestrate/principles.md`, ADR 0093; the same rule is ci-test-result-handle P19).
- Case (2026-12-22): the merged rulebooks (cubrid-testcases#5279, private-ex#6037) merge the base branch into `tc/pr-<N>` only on a conflict or for a TC the base added later, since the CI merges it before it builds. Offered to follow them for the TC branches and keep the engine sync, the user: "응 바꿔". Supersedes the three-repo part of the 2026-12-14 decision.
- Source: the user, to the orchestrator session

### P11 — from the bot merge on, a `Check TC PRs` failure is a real block
- Case (2026-12-14, CUBRIDQA-1742, CUBRID/cubrid#9130): TC Merge Gate now passes a TC PR that is empty, behind TC develop or unreviewed, and blocks only what would stop the bot's merge after the engine PR; the sweep never lifts a block. The user chose the three-repo sync and a new `/run all` for a TC conflict at the merge gate: "b로 해." (the same rule is ci-test-result-handle P20). P4's stale sweep and recreated empty drafts belong to the gate before the switch.
- Source: the user, to the orchestrator session
