# PITFALLS — the cases behind the rules

`### P<n>` holds the cases that paid for the rule marked `(P<n>)`. The rule itself is only in `SKILL.md` or a file that `SKILL.md` names.

For a new case, add one `- Case (YYYY-MM-DD):` line under its rule. For a new rule, write the rule in `SKILL.md` and its entry here in the same commit. A `Case (reason)` line gives the why of a rule.

### P1 — a conflict with develop is synced before anything else
- Case (2026-12-03, #8867): the skill was invoked on a PR at `mergeStateStatus: DIRTY` with every check green from the old head; the first version had no step for it, and the user merged develop and posted `/run all` by hand.
- Source: first run of the skill, PR #8867

### P5 — a QA Scenario the issue already carried is replaced and reported
- Case (2026-12-03, CBRD-28489): the issue carried `Required` while both TC PRs were closed empty; the script wrote `Not Required` and the change was visible only in its before/after lines.
- Source: first run of the skill, PR #8867

### P10 — a TC PR merged with a reviewer's inline suggestion neither applied nor answered
- Case (2026-12-04, found 2026-12-07): the merge of PR #8912 (CBRD-28243) squash-merged cubrid-testcases-private-ex#5391 while shparkcubrid's inline suggestion 4794177360 ("print serial.log when the serial check fails") had no reply and no commit. The QA review of CBRD-28243 (comment 4780455) listed it as "reviewer finding, not applied", and a follow-up TC PR had to carry it.
- Case (2026-12-14, ADR 0093): the bot merges TC PRs right after the engine PR (CUBRIDQA-1742), so the answer is owed before the engine merge; the user kept the rule (`cubrid-orchestrate/principles.md`, "every human inline comment on a TC PR is answered before it").
- Source: work session cbrd-28243, answering that QA review

### P12 — the merge left worktrees, installs and a 1.1 GB database, and the user was asked whether to delete them
- Case (2026-12-07): after PR #8978 (CBRD-28634) merged, the session's report ended with "남은 것(지우지 않음)": two engine worktrees, `~/optdebug/CUBRID-CBRD-28634`, `~/release/CUBRID-CBRD-28634`, `~/release/CUBRID-develop-8af5558c64` and the A/B database under `scratch/cbrd28634/rss` (about 1.1 GB). The orchestrator asked the user three times whether to delete them. The user: "응. 정리하는거까지 skill에 넣고 다시 물어보지마".
- Source: the user, to the orchestrator session

### P13 — `git worktree remove` refused every engine worktree because of its submodules
- Case (2026-12-07, private-ex #5510 / CBRD-28243): the cleanup after the merge removed the two TC worktrees with plain `git worktree remove`, but the engine worktrees `CBRD-28634`, `develop-8af5558c64` and `CBRD-28243` all failed with that message. All three had empty status in the worktree and in both submodules, and `--force` removed them.
- Source: cubrid-pr-merge run, work session cbrd-28243

### P15 — the merge gate did not look at draft state
- Case (2026-12-07): CBRD-28684's PR #9011 was opened as a draft with no reviewer, and its work session laid out its plan as CI result → develop sync → new-TC `/run` → '머지 준비 완료'; the orchestrator relayed that plan to the user, having told the session "머지는 '머지 준비 완료' 로 올리면 사용자에게 묻는다". Nothing on the path took the PR out of draft or waited for a review. The user: "머지를 어캐하냐? 스킬 개선해. draft 해제 및 리뷰 1건이상 받아야 머지 가능하게끔."
- Source: the user, to the orchestrator session

### P16 — the merge path had no step for a PR that came without a TC
- Case (2026-12-14, ADR 0093): the bot merges TC PRs with changes after the engine PR and closes the empty ones (CUBRIDQA-1742), so the added TC is left to it and the out-of-scope case closes nothing by hand; the TC PR that gained a case after the green gets the reviewer request ci-test-result-handle P16 gives TC PRs with changes.
- Case (2026-12-08): approving the merge of PR #9011 (CBRD-28684, TC PR cubrid-testcases#4797 approved), the user set the rule for every merge: "TC 포함, TC 없으면 tc author로 추가한다음 flaky하거나 always false 한지 보고 머지 진행, TC 추가 후 run all은 안함, 이 사항들 스킬 자기개선해". Until then step 3 closed two empty TC PRs with `No TC changes needed`, whether or not the change could carry a case.
- Source: the user, to the orchestrator session

### P17 — the exclusion comment linked a private-ex PR to an engine PR of the same number
- Case (2026-12-08): the exclusion comment on PR #9011 (CBRD-28684) cited the private-ex answer commit as `00d286c3e(#5270)`; on CUBRID/cubrid that is engine PR #5270, not cubrid-testcases-private-ex#5270. The session saw it on reading the comment back and edited it to `CUBRID/cubrid-testcases-private-ex#5270` (issuecomment-7505932656).
- Source: this session, on reading back its own comment

### P19 — the merge resolved the issue but left its body revision and design.md/test.md as unposted drafts
- Case (2026-12-14, CBRD-28805, PR #9121 merged as eaa0264588): step 7 ran only `jira-resolve.sh`; the body revision (7103 bytes, written 12-10 against 195b8de21f) and design.md/test.md stayed under `.git_ignored_dir/jira/CBRD-28805/` because the work session's state said "JIRA body/attachments only on ask" (cubrid-jira-issue-write P1), and the merge report listed them as kept drafts. The user: "갱신 후 첨부 본문이고 왜 이걸 물어보고하지? 자기개선해". Corrected for the review comment 1889d682e3 and TC check 9, the body went up at 7537 bytes (read back equal) and design.md / test.md as attachments 1022984 / 1022985 (6263 / 8119 bytes, cmp equal).
- Source: the user, via the orchestrator session

### P20 — a TC conflict at the merge gate is synced and run again
- Case (2026-12-14, CUBRIDQA-1742): from the bot merge on, TC Merge Gate blocks only when the bot could not merge a TC PR after the engine PR (a conflict with TC develop that came after the green run). The user chose the three-repo sync and a new `/run all` over a TC-only 'Update branch' that keeps the engine green: "b로 해." (`cubrid-orchestrate/principles.md`, ADR 0093; the same rule is ci-test-result-handle P20).
- Source: the user, to the orchestrator session

### P21 — the bot's squash merge carries every deletion on `tc/pr-<N>` to TC develop
- Case (2026-12-14, CUBRIDQA-1742, CUBRID/cubrid#9130): "TC 변경을 빼려면 revert commit push — tc/pr-N 에서 지운 파일은 TC develop 에서도 지워짐." Until then we merged the TC PRs ourselves and saw their diff in the merge; a TEMP exclusion whose revert failed to push would now delete those cases from TC develop with no person looking at the TC PR.
- Source: QA notice of 2026-12-14 and the orchestrator's spec for this revision

### P22 — the merge ends before the bot has merged the TC PRs
- Case (2026-12-14, CUBRIDQA-1742, CUBRID/cubrid#9130): when TC Pin cannot merge a TC PR it stops the pin table before the engine commit, sets the TC PR back to "Do not merge by hand", and comments on the engine PR once per head and kind, mentioning its author (`<!-- tc-pin stopped ... -->`); a conflict asks for TC develop merged into `tc/pr-<N>`, any other error needs nothing on the branch. The user: "엔진이 이미 머지된 뒤 봇 TC 머지가 충돌로 멈추면 그때만 tc/pr-N 에 TC develop 을 단독 merge" (`cubrid-orchestrate/principles.md`).
- Source: QA notice of 2026-12-14 and the orchestrator's spec for this revision

### P23 — JIRA refused the resolve because Planned Version(s) was empty
- Case (2026-12-28, CUBRID/cubrid#9330, CBRD-28848): the script moved the issue to Handover, then "Check in fix" answered HTTP 400. The script threw the text away: "Every Fix Version/s must also be in Planned Version(s)." The field was empty. The 12 newest issues resolved with the fix version guava all had planned = guava. The orchestrator decided: fill an empty field, stop at another version, print the answer of JIRA on each error.
- Source: the merge session of PR 9330 and the decision of the orchestrator
