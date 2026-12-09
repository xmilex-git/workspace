# cubrid-orchestrate-notify — pitfalls

Incidents behind this skill's rules (ADR 0033). A misjudged event (a skipped request, a noisy line) found in
operation becomes an entry here and its rule a line in SKILL.md step 2; the notify scope itself is revisited with
the user from `ticks.log` and the notifier transcript's token counts (ADR 0080).

### P1 — my own TC push came back as 새 커밋
- Rule: The bot TC PR of my own engine PR is `kind: tc` even when I left a review on it: what happens on it is judged as on my own PR, not as on a PR I review.
- Applies at: step 2, `scripts/collect.py` (PR grouping)
- Case (2026-12-06, first day of operation): work session cbrd-28629 pushed `193fe205a0` to `tc/pr-8938` (cubrid-testcases#4714, the bot TC PR of my engine PR #8938) and the next tick sent `[cbrd-28629] 새 커밋: CUBRID/cubrid-testcases#4714 (리뷰 중 PR)`. `collect.py` built `tc` as the bot TC PRs not already in `review`, and #4714 matched `reviewed-by:@me -author:@me` (author `app/cubrid-tc-sync-bot`, an earlier review of mine at `23a23e0915`). The grouping now removes my engine PRs' bot TC PRs from `review`.
- Source: the orchestrator session, routing that line

### P2 — a bare `/run rerun` comment came up as 확인 필요
- Rule: A comment that is only a CI command (`/run all`, `/run rerun <id>`, `/run <suite>`) is skipped on any PR: it asks nothing of me, and its result arrives as CI 실패 or CI green on my PRs.
- Applies at: step 2 (judging a comment)
- Case (2026-12-07): on PR #8943, which I review, the author's comment was the single line `/run rerun 47468331570`. The tick sent `[cbrd-28647] 확인 필요: ... 질문 없음, CI 재실행 요청으로 보임, 수정 푸시 여부 확인 필요`. The line itself said nothing was asked; the orchestrator had nothing to route and the user nothing to answer. A fix push on that PR is already reported as `새 커밋`.
- Source: the orchestrator session, routing that line

### P3 — eight 확인 필요 lines for another reviewer agreeing with my review
- Rule: On a PR I review (`kind: review`), another reviewer's reply that agrees with my comment or adds to it, and another reviewer's own findings, their report that a finding of theirs is now fixed, review or approval, are skipped even when they `@`-mention me, say what they checked, say 재요청 or ask for a fix to be looked at again, or carry a review body with no addressee such as "남긴 의견을 확인 부탁드립니다" (a reviewer's review body speaks to the PR's author; an event whose `by_pr_author` is false is never 증분 리뷰 요청) (증분 리뷰 요청 comes only from the PR's author; a reviewer's 재요청 re-requests the author's fix): the request in them is to the PR author, and what the author does with it reaches me as 증분 리뷰 요청. Send 확인 필요 only when the reply disagrees with me or asks me a question.
- Applies at: step 2 (judging a comment), `scripts/collect.py` (`pr_events`, field `by_pr_author`)
- Case (2026-12-07): on PR #8906 and TC PR cubrid-testcases-private-ex#5450, both reviewed by me, reviewer hornetmj replied to each of my threads with `@xmilex-git ... 동의합니다` plus detail for the author, replied to youngjinj's bug report, and left a review holding the earlier approval. One tick sent eight `확인 필요` lines (5 for #8906, 3 for #5450). None asked me anything; the orchestrator read the threads with `gh api .../pulls/<N>/comments` and routed nothing.
- Case (2026-12-07, later): reviewer soheejung-cs approved cubrid-testcases#4603 ("b56014803 확인, Case 9·10 추가"), a TC PR I had approved an hour earlier, and the tick sent it as `증분 리뷰 요청`. The approval came from another reviewer, not from the author, and asked nothing of me.
- Case (2026-12-07, PR #8906, author shparkcubrid): reviewer youngjinj replied in their own thread (4813873692, a MEDIAN cast failure ending in an assert) that b63d1de855 now ends those queries with develop's error and no assert. The tick sent it as `증분 리뷰 요청` ("youngjinj가 b63d1de855로 수정 후 재확인을 요청함"); it asked nothing of me, came from a reviewer, not the author, and the author's own request had already opened the round-3 review. The rule now names this kind of reply.
- Case (2026-12-07, PR #8906, later): reviewer hornetmj replied in two of my round-2 threads (4824517364 at external_sort.c:1292, 4824517635 at :1755) with `@xmilex-git 재요청 [성능]: ...`, restating my findings for the author and ending `반영되면 다시 확인하고 승인하겠습니다`, then left a review `남긴 의견을 확인 부탁드립니다`. Head was unchanged (b63d1de855). The tick sent `[cbrd-28360] 증분 리뷰 요청: hornetmj가 "재요청 [성능]"으로 ... 다시 봐 달라고 요청함`; the word 재요청 was taken for a request to me. The rule now names it.
- Case (2026-12-09): PR #8906 (CBRD-28360, author shparkcubrid), head 0cc66236aa unchanged since my r6 REQUEST_CHANGES 6245010952. Reviewer hornetmj submitted review 6252649764 with the body "남긴 의견을 확인 부탁드립니다." and a thread reply 4850354137 confirming that the `sort_nk_arena_fill` finding of theirs is fixed at 0cc66236a. The notifier sent both as 증분 리뷰 요청 for route cbrd-28360; the author had done nothing since r6. The orchestrator opened no session, and `collect.py` now puts `by_pr_author` on every PR comment, review and thread event (fifth case of this rule).
- Source: the orchestrator session, routing those lines

### P4 — QA review-result comments came up as 확인 필요 and started work nobody asked for
- Rule: A QA reviewer's review-result comment on a JIRA issue (a verdict such as '추가 확인 필요' with its findings) is always skipped, on my issues too, whatever it finds: it is written to the QA assignee, not to me, and no work follows from it. Sent as 확인 필요 are only a comment that mentions me by name (`[~<me.jira>]`) and, on my issue, a QA benchmark report (such as the per-build `JOB 결과입니다`) that names a slowdown of my change past the noise gate and asks for it to be checked: the slowdown is checked and answered even when no code change follows.
- Applies at: step 2 (judging a JIRA comment)
- Case (2026-12-07): QA reviewer hikwon left review results ('추가 확인 필요') on CBRD-28429, CBRD-28345, CBRD-28243 and CBRD-28183. The tick sent four `확인 필요` lines and the orchestrator opened work sessions for the two issues that are mine; they wrote follow-up TC PRs and reply drafts. The user (2026-12-07): "저런 알림은 알릴 필요도 없어. 날 향한 말이 아니라 QA assignee를 향한 말이라서."
- Case (2026-12-07, later): the two sessions opened for those comments produced three follow-up TC PRs (#5510, #4780, #5512) that then needed reviews and merges of their own. The user again: "이거는 우리가 대응 안해도된다고 말했자나, 이번 대응은 어쩔수 없지만 다음부턴 보지마." The exception for "asks the developer a question" was dropped.
- Case (2026-12-08): Junseok Lee, who posts the routine per-build `JOB 결과입니다` comments on the issues of a build range (17 issues carry one), left one on CBRD-28345 (mine, Resolved): 12 queries faster, 6 slower, 10c and 19d over the noise gate, ending `확인 부탁드립니다` and `검토 부탁드립니다`, with no `[~<me.jira>]`. The tick sent it as `확인 필요`. The orchestrator first skipped it as a QA review result and wrote that into this rule; the user corrected it: "저거 순서대로 실행되는 차이로 보입니다. 확인 부탁드립니다 << 이래서 확인은 해야해. 실제 코드수정까지 이어지진 않더라도." A QA benchmark report that names a slowdown of my change and asks for it to be checked is sent.
- Source: the user, to the orchestrator session

### P5 — an assignment before triage would have started the fix
- Rule: An issue newly assigned to me becomes work only in status `Confirmed` (triage done): `jira_assigned` — newly mine in `Confirmed`, or mine before triage and `Confirmed` now — is `새 배정`; `jira_assigned_unconfirmed` — newly mine in any other status (Open, Analysis, Develop, ...) — is `미확정 배정`, which starts an analysis of the situation, not the fix.
- Applies at: step 2, `scripts/collect.py` (`jira_events`, `CONFIRMED`, state field `assigned_status`)
- Case (2026-12-07): CBRD-28684 was filed that day (status Open, assignee shpark). The user said work starts when triage moves it to `Confirmed` with the assignee changed to them, and asked whether the notifier would see that. It would not: `jira_events` sent `새 배정` the moment a key entered "assignee = currentUser()", whatever the status, and never looked at a later status change, so an assignment before triage would have opened a fixing session, and a `Confirmed` that came after the assignment would have gone unseen. The user: "Confirmed가 아닌 상태로 배정된 이슈는 뭔상황인지 분석부터하게끔, 바로 이슈 해결로 돌입하지 않게끔 처리해". The collector now keeps each assigned issue's status and tells the two cases apart; verified offline with fake JQL results (new Confirmed, new Open, Open→Confirmed, Confirmed→Develop, the first tick after the upgrade), not yet on a live tick.
- Source: the user, to the orchestrator session

### P6 — another author's CI triage and force-merge request came up as 확인 필요
- Rule: On a PR I only review (`kind: review`), a comment about its CI — which failures are unrelated to the PR, a rerun, a run's result — and a request to merge it, force-merge it or bypass a check, addressed to whoever merges, are skipped even when they report failures: another author's CI is not a review item and the merge is not mine. Send 확인 필요 only when the comment `@`-mentions me and asks me something.
- Applies at: step 2 (judging a PR comment)
- Case (2026-12-07): on PR #8862 (CBRD-28451, author HyunukLee, my r2 Approve posted that morning), the author commented that the three failures of the last `/run all` (run 47735552319) were unrelated to the PR and asked mhoh3963 to force-merge it. The tick sent `[cbrd-28451] 확인 필요` because step 2's 확인 필요 covered any comment that "reports a failed or questionable ... CI result"; the orchestrator opened nothing (cubrid-orchestrate P7) and told the user. The user: "이건 이제 알리지 않게 notifier 쪽 자기개선해". The CI clause of 확인 필요 now covers only my own PRs and issues.
- Source: the user, to the orchestrator session

### P7 — a push to a PR I review came up as 새 커밋
- Rule: A push to a PR I review is not sent, and `collect.py` raises no event for it: a new head asks nothing of me, and the incremental review starts only when the author asks for it — a re-request or a comment saying the findings were addressed, sent as 증분 리뷰 요청.
- Applies at: step 2, `scripts/collect.py` (`pr_events`, `kind == "review"`)
- Case (2026-12-07): author pushes to the TC PRs of PR #8525 (CBRD-28060), cubrid-testcases-private-ex#4897 (head 52dd6b9d6e after my review at 41a13f7e03) and cubrid-testcases#4190 (head 8a60aede59 after e966954129), came as `[cbrd-28060] 새 커밋` lines with no request from the author. The orchestrator had no live session for the route and only told the user that nothing would start until a 증분 리뷰 요청. The user: "커밋만 올라온건 알림왜오는거야? 자기개선해". The collector no longer emits `new_commits`, and the orchestrator's routing table has no `새 커밋` row.
- Source: the user, to the orchestrator session

### P8 — my own newly filed issue came back as 미확정 배정
- Rule: An issue I filed and assigned to myself raises no `새 배정` or `미확정 배정` when it first appears: the orchestrator filed it and already knows; `collect.py` skips it while its status is not `Confirmed`, and its later move to `Confirmed` is still sent as `새 배정`.
- Applies at: step 2, `scripts/collect.py` (`jira_events`, field `reporter`)
- Case (2026-12-08): work session ws-691 filed CBRD-28704 (reporter and assignee the user, status Open) at the user's request; the next tick sent `[cbrd-28704] 미확정 배정: ... triage 전이라 분석만 필요`. The analysis was the work that filed it; the orchestrator opened nothing.
- Source: the orchestrator session, routing that line

### P9 — the author's report on an approved, unchanged PR came up as 증분 리뷰 요청
- Rule: On a PR I review (`kind: review`), an author's comment whose event carries `approved_at_head: true` — my latest decision is an APPROVED review of the current head — is skipped when it reports what the author did outside the code (the JIRA body, the PR body, a split issue) and asks nothing: no code changed since my approval, so there is nothing to review again. It is 확인 필요 when it asks me a question; a re-request is still 증분 리뷰 요청.
- Applies at: step 2 (judging a PR comment), `scripts/collect.py` (`pr_events`, field `approved_at_head`)
- Case (2026-12-08): PR #8962 (CBRD-28639, author soheejung-cs), my engine Approve 6236438818 at head eb17bc1560 suggested splitting the `mr_setval_string ()` site into its own issue and correcting the JIRA cause. The author answered "제안하신 대로 정리했습니다": CBRD-28740 split off, the JIRA title, body and Repro rewritten, the PR Remarks edited, no push, no question. The tick sent `[cbrd-28639] 증분 리뷰 요청`; the orchestrator opened nothing and told the user. The user: "이런 경우엔 알림을 안보내야하는거아냐? haiku가?". The collector now marks each `kind: review` event with `approved_at_head`.
- Source: the user, to the orchestrator session
