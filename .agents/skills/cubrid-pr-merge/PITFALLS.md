# cubrid-pr-merge — pitfalls

Incidents behind this skill's rules (ADR 0033).

### P1 — a conflict with develop is synced before anything else
- Rule: bring develop in through `cubrid-pr-sync` (its Overlap path: local merges in the PR's worktree, intent check, `-fsyntax-only` of the changed TUs), push, and post `/run all`: the old green belongs to the old head.
- Applies at: Loop, step 0
- Case (2026-12-03, #8867): the skill was invoked on a PR at `mergeStateStatus: DIRTY` with every check green from the old head; the first version had no step for it, and the user merged develop and posted `/run all` by hand.
- Source: first run of the skill, PR #8867

### P2 — N of N unrelated runs proves an always-failing case
- Moved to: ci-test-result-handle P1 (2026-12-06)

### P3 — a lone failure the diff cannot reach gets one plain rerun
- Moved to: ci-test-result-handle P2 (2026-12-06)

### P4 — a rerun's green is read from its own run
- Moved to: ci-test-result-handle P3 (2026-12-06)

### P5 — a QA Scenario the issue already carried is replaced and reported
- Rule: The script's `before:` line shows the QA Scenario the issue carried; when it differs from the computed one, the computed one is written and the final report says what it replaced.
- Applies at: Procedure, Jira
- Case (2026-12-03, CBRD-28489): the issue carried `Required` while both TC PRs were closed empty; the script wrote `Not Required` and the change was visible only in its before/after lines.
- Source: first run of the skill, PR #8867

### P6 — a core's stack decides before the failure rate
- Moved to: ci-test-result-handle P4 (2026-12-06)

### P7 — a wake-up due after the idle compaction does not fire
- Moved to: ci-test-result-handle P5 (2026-12-06)

### P8 — a TC merged ahead of its open engine PR reads as a flake in the run counts
- Moved to: ci-test-result-handle P6 (2026-12-06)

### P9 — a watcher started right after `/run rerun` sees the old run's finished checks
- Moved to: ci-test-result-handle P7 (2026-12-06)

### P10 — a TC PR merged with a reviewer's inline suggestion neither applied nor answered
- Rule: Before the engine merge, every inline comment a human reviewer left on a TC PR with changed files has a commit that applies it or a reply that says why not (`gh api --paginate repos/CUBRID/<tc-repo>/pulls/<n>/comments`): the bot merges the TC PR right after the engine PR, an approval on the engine PR does not answer them, and QA reads an unanswered one as a review finding left open.
- Applies at: section 2 step 3 (TC PRs, changed files)
- Case (2026-12-04, found 2026-12-07): the merge of PR #8912 (CBRD-28243) squash-merged cubrid-testcases-private-ex#5391 while shparkcubrid's inline suggestion 4794177360 ("print serial.log when the serial check fails") had no reply and no commit. The QA review of CBRD-28243 (comment 4780455) listed it as "reviewer finding, not applied", and a follow-up TC PR had to carry it.
- Case (2026-12-14, ADR 0093): the bot merges TC PRs right after the engine PR (CUBRIDQA-1742), so the answer is owed before the engine merge; the user kept the rule (`cubrid-orchestrate/principles.md`, "every human inline comment on a TC PR is answered before it").
- Source: work session cbrd-28243, answering that QA review

### P11 — a gate rerun reads queued with 0 jobs before its job is created
- Retired rule (ADR 0093): A rerun reads `queued` with 0 jobs for its first seconds, so the gate is judged by `gh run watch`: a stale gate result pinned to the head, or a rerun that the watch leaves queued with 0 jobs, is a stop: no admin merge, no check manipulation.
- Applies at: section 2 step 3 (re-run the failed `Check TC PRs` gate)
- Case (2026-12-07, PR #8937): right after `gh run rerun 47300233018 --failed`, `gh run view` printed `queued` with 0 jobs, which the old wording ("a rerun queued with 0 jobs is a stop") made a stop. The `gh run watch --exit-status` started next saw the `Check TC PRs` job created and passed (exit 0), and the PR went CLEAN.
- Source: work session cbrd-28201, merging PR #8937

### P12 — the merge left worktrees, installs and a 1.1 GB database, and the user was asked whether to delete them
- Rule: **Clean up**, without asking: after the merge the session removes everything it and the earlier sessions of this PR left on the host — the engine and TC worktrees (`git worktree remove`), the installs under `~/optdebug`, `~/release` and the archive copies, probe and A/B databases, CTP run dirs and cores — with literal absolute paths, and the final report lists what was removed; a path another open PR or session still uses stays and is named.
- Applies at: section 2 step 8 (close the state)
- Case (2026-12-07): after PR #8978 (CBRD-28634) merged, the session's report ended with "남은 것(지우지 않음)": two engine worktrees, `~/optdebug/CUBRID-CBRD-28634`, `~/release/CUBRID-CBRD-28634`, `~/release/CUBRID-develop-8af5558c64` and the A/B database under `scratch/cbrd28634/rss` (about 1.1 GB). The orchestrator asked the user three times whether to delete them. The user: "응. 정리하는거까지 skill에 넣고 다시 물어보지마".
- Source: the user, to the orchestrator session

### P13 — `git worktree remove` refused every engine worktree because of its submodules
- Rule: An engine worktree carries the cubrid-cci and cubrid-jdbc submodules, so `git worktree remove` refuses it (`working trees containing submodules cannot be moved or removed`): when `git -C <wt> status --short` and `git -C <wt> submodule foreach --quiet 'git status --short'` both print nothing, remove it with `git worktree remove --force <wt>`; a dirty one stays and is named.
- Applies at: section 2 step 8 (clean up)
- Case (2026-12-07, private-ex #5510 / CBRD-28243): the cleanup after the merge removed the two TC worktrees with plain `git worktree remove`, but the engine worktrees `CBRD-28634`, `develop-8af5558c64` and `CBRD-28243` all failed with that message. All three had empty status in the worktree and in both submodules, and `--force` removed them.
- Source: cubrid-pr-merge run, work session cbrd-28243

### P14 — a watch started with the gate rerun read the previous attempt's failure
- Retired rule (ADR 0093): A `gh run watch` started in the same command as the rerun can still read the previous attempt and print `has already completed with 'failure'`, so the watch starts only after `gh run view <run id> --json attempt,status` shows the new attempt, and its own exit code is read, not that of a pipe after it.
- Applies at: section 2 step 3 (re-run the failed `Check TC PRs` gate)
- Case (2026-12-07, PR #8960): `gh run rerun 47640159560 --failed; gh run watch 47640159560 --exit-status | tail` printed `Run TC Merge Gate (47640159560) has already completed with 'failure'`, and the `exit=0` that followed was `tail`'s. `gh run view` then showed attempt 2 `queued`; a second watch, its exit code read directly, ended 0 with `Check TC PRs` success and the PR went CLEAN.
- Source: work session cbrd-28627, merging PR #8960

### P15 — the merge gate did not look at draft state
- Rule: **Review.** The engine PR is out of draft and has one APPROVED review from anyone (`gh pr view <N> -R CUBRID/cubrid --json isDraft`, `gh api --paginate repos/CUBRID/cubrid/pulls/<N>/reviews`); a draft or a PR with no approval stops here, and this skill never takes it out of draft itself.
- Applies at: §2 step 1 (Review), Stops
- Case (2026-12-07): CBRD-28684's PR #9011 was opened as a draft with no reviewer, and its work session laid out its plan as CI result → develop sync → new-TC `/run` → '머지 준비 완료'; the orchestrator relayed that plan to the user, having told the session "머지는 '머지 준비 완료' 로 올리면 사용자에게 묻는다". Nothing on the path took the PR out of draft or waited for a review. The user: "머지를 어캐하냐? 스킬 개선해. draft 해제 및 리뷰 1건이상 받아야 머지 가능하게끔."
- Source: the user, to the orchestrator session

### P16 — the merge path had no step for a PR that came without a TC
- Rule: **No TC in the change set** (both TC PRs have 0 changed files): before the merge, run `cubrid-tc-author` for the issue. When it judges sql or shell, its TC goes onto `tc/pr-<N>` once its new cases pass in every one of three containerized CTP runs on the PR head's build — neither flaky nor always failing — its TC PR gets `shparkcubrid` requested, and the bot merges it after the engine PR like any TC PR with changed files; no `/run all` follows the added TC, the engine checks keep their green. When it judges the change out of scope, both stay as they are: the bot closes TC PRs with no change.
- Applies at: §2 step 3 (TC PRs)
- Case (2026-12-14, ADR 0093): the bot merges TC PRs with changes after the engine PR and closes the empty ones (CUBRIDQA-1742), so the added TC is left to it and the out-of-scope case closes nothing by hand; the TC PR that gained a case after the green gets the reviewer request ci-test-result-handle P16 gives TC PRs with changes.
- Case (2026-12-08): approving the merge of PR #9011 (CBRD-28684, TC PR cubrid-testcases#4797 approved), the user set the rule for every merge: "TC 포함, TC 없으면 tc author로 추가한다음 flaky하거나 always false 한지 보고 머지 진행, TC 추가 후 run all은 안함, 이 사항들 스킬 자기개선해". Until then step 3 closed two empty TC PRs with `No TC changes needed`, whether or not the change could carry a case.
- Source: the user, to the orchestrator session

### P17 — the exclusion comment linked a private-ex PR to an engine PR of the same number
- Rule: A PR or issue of another repository is written `CUBRID/<repo>#<n>` in it, never a bare `#<n>`, which GitHub links to the engine repository.
- Applies at: §2 step 6 (exclusion comment)
- Case (2026-12-08): the exclusion comment on PR #9011 (CBRD-28684) cited the private-ex answer commit as `00d286c3e(#5270)`; on CUBRID/cubrid that is engine PR #5270, not cubrid-testcases-private-ex#5270. The session saw it on reading the comment back and edited it to `CUBRID/cubrid-testcases-private-ex#5270` (issuecomment-7505932656).
- Source: this session, on reading back its own comment

### P18 — a TC PR made ready at merge with no reviewer request
- Retired rule (ADR 0093): Every PR of ours that leaves draft — the engine PR and each TC PR in either TC repo — gets `shparkcubrid` requested as a reviewer in the same step (`gh pr edit <n> -R CUBRID/<repo> --add-reviewer shparkcubrid`, checked in `gh pr view <n> -R CUBRID/<repo> --json reviewRequests`): he assigns the reviewers and leaves, or reviews it himself, so no other reviewer is picked at that step.
- Applies at: step 3 (TC PRs, changed files)
- Case (2026-12-09): the user, to the orchestrator session: "그 pr을 draft->open으로 바꿀때, 앞으로 반드시 shparkcubrid 를 리뷰어로 지정하게끔 바꿔줘. 그럼 그 사람이 리뷰어를 지정하고 본인은 빠질거야. 아님 본인이 리뷰할수도있고. 이건 tc pr 전부 포함이야." Until then a green engine PR was made ready with no reviewer request (PR 9053 had only the author's pick beyondykk9), TC PRs were made ready at merge with none, and a merged-mode TC PR got one team member picked by participation and load.
- Source: the user, to the orchestrator session

### P19 — the merge resolved the issue but left its body revision and design.md/test.md as unposted drafts
- Rule: Before `jira-resolve.sh`, an issue assigned to the user gets its JIRA body and its `design.md`/`test.md` brought up to the merged commit and posted without asking: the drafts under `.git_ignored_dir/jira/<KEY>/` (written first with `cubrid-jira-issue-write` when there are none) are corrected for every commit after they were written — review fixes, later commits, the TC's final checks and numbers — the body goes up with `cubrid-jira update <KEY> --description-file <file> --from jira --server https://jira.cubrid.org --yes` and is read back and compared byte for byte, and both files are POSTed to `https://jira.cubrid.org/rest/api/2/issue/<KEY>/attachments`, downloaded again by the ids the POST returned and `cmp`-ed, and replace older attachments of the same names (DELETE of the old ids); the final report carries the attachment ids and the body's byte count.
- Applies at: step 7 (Jira)
- Case (2026-12-14, CBRD-28805, PR #9121 merged as eaa0264588): step 7 ran only `jira-resolve.sh`; the body revision (7103 bytes, written 12-10 against 195b8de21f) and design.md/test.md stayed under `.git_ignored_dir/jira/CBRD-28805/` because the work session's state said "JIRA body/attachments only on ask" (cubrid-jira-issue-write P1), and the merge report listed them as kept drafts. The user: "갱신 후 첨부 본문이고 왜 이걸 물어보고하지? 자기개선해". Corrected for the review comment 1889d682e3 and TC check 9, the body went up at 7537 bytes (read back equal) and design.md / test.md as attachments 1022984 / 1022985 (6263 / 8119 bytes, cmp equal).
- Source: the user, via the orchestrator session

### P20 — a TC conflict at the merge gate is synced and run again
- Rule: A `Check TC PRs` failure (the TC Merge Gate comment `Merge Blocked`: a TC PR of this PR conflicts with TC develop, is onto another base, or a `tc/pr-<N>` with changes has no open TC PR) is fixed on the TC branch — a conflict by the sync, which then takes that TC branch too, a new `/run all` and then a re-run of that check (`gh run rerun <its run id> -R CUBRID/cubrid --failed`; it runs no TC, so `/run` alone does not lift its block) — never by 'Update branch' on the TC PR alone while the engine green stands.
- Applies at: §1 step 0
- Case (2026-12-14, CUBRIDQA-1742): from the bot merge on, TC Merge Gate blocks only when the bot could not merge a TC PR after the engine PR (a conflict with TC develop that came after the green run). The user chose the three-repo sync and a new `/run all` over a TC-only 'Update branch' that keeps the engine green: "b로 해." (`cubrid-orchestrate/principles.md`, ADR 0093; the same rule is ci-test-result-handle P20).
- Source: the user, to the orchestrator session

### P21 — the bot's squash merge carries every deletion on `tc/pr-<N>` to TC develop
- Rule: Right before the merge, after the TEMP reverts are pushed, `git diff --name-status origin/develop...origin/tc/pr-<N>` in each TC repository (after `git fetch origin develop +refs/heads/tc/pr-<N>:refs/remotes/origin/tc/pr-<N>`) lists only this PR's TC files, and each `D` line is a deletion the PR means: the bot's squash merge applies the branch to TC develop as it is, deletions included; any other line stops the merge.
- Applies at: §2 step 3 (TC PRs)
- Case (2026-12-14, CUBRIDQA-1742, CUBRID/cubrid#9130): "TC 변경을 빼려면 revert commit push — tc/pr-N 에서 지운 파일은 TC develop 에서도 지워짐." Until then we merged the TC PRs ourselves and saw their diff in the merge; a TEMP exclusion whose revert failed to push would now delete those cases from TC develop with no person looking at the TC PR.
- Source: QA notice of 2026-12-14 and the orchestrator's spec for this revision

### P22 — the merge ends before the bot has merged the TC PRs
- Rule: After the Jira step, `gh pr view <n> -R CUBRID/<tc-repo> --json state,mergedAt,mergedBy` for each TC PR: one with changed files is MERGED by the bot, one without is CLOSED (TC Pin runs seconds after the develop push and retries every 5 minutes). One still OPEN goes into the final report as such and is left to the notifier, which routes the bot's comment on the engine PR; when that comment says the TC PR conflicts, TC develop is merged into `tc/pr-<N>` alone, the one single-repo merge there is, because the engine is already in develop.
- Applies at: §2 step 8 (the bot's TC merge)
- Case (2026-12-14, CUBRIDQA-1742, CUBRID/cubrid#9130): when TC Pin cannot merge a TC PR it stops the pin table before the engine commit, sets the TC PR back to "Do not merge by hand", and comments on the engine PR once per head and kind, mentioning its author (`<!-- tc-pin stopped ... -->`); a conflict asks for TC develop merged into `tc/pr-<N>`, any other error needs nothing on the branch. The user: "엔진이 이미 머지된 뒤 봇 TC 머지가 충돌로 멈추면 그때만 tc/pr-N 에 TC develop 을 단독 merge" (`cubrid-orchestrate/principles.md`).
- Source: QA notice of 2026-12-14 and the orchestrator's spec for this revision
