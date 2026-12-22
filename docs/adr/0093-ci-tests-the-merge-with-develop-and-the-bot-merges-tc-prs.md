---
status: accepted
date: 2026-12-14
---

# CI는 develop과 합쳐 시험하고 봇이 TC PR을 머지한다; 우리는 시험받는 push마다 엔진 브랜치를 sync한다

gha-ci가 두 단계로 바뀐다(QA 공지 2026-12-14). CUBRIDQA-1741(CUBRID/cubrid#9144)부터 `/run`은 **합친 run**이다:
run이 시작할 때 엔진 PR base 끝 commit E를 잡고, 엔진 = PR head + E, TC = `tc/pr-<N>` + E의 **TC pin 표** 줄 TC commit을
runner 안에서 합쳐 시험한다(push 없음). 체크 설명에 `merged develop <E>`가 붙고, 합치다 충돌하면 빌드 없이 멈추며 설명이
`conflict with <base> <E> in <repos>`로 시작한다. `split.meta`의 `tc_sha`·`tc_branch`는 없어지고 시험한 TC·CTP commit은
`runs/<id>/<suite>/plan/checkout`의 `[checkout]` 줄에 남는다. `/run rerun <id>`는 원래 run의 E·TC pin·CTP를 그대로 쓰고 PR 쪽
(head, `tc/pr-<N>`)만 지금 끝을 쓴다. CUBRIDQA-1742(CUBRID/cubrid#9130)부터는 엔진 PR만 사람이 머지하고, 봇(TC Pin)이 바로 뒤
TC PR을 squash 머지(초안이면 풀고)하고 변경 없는 TC PR은 닫는다. TC PR은 처음부터 ready로 열리고, 사람은 TC PR을 머지·닫기
하지 않으며 `tc/pr-<N>`를 지우지 않는다. TC Merge Gate(`Check TC PRs`)는 TC PR이 TC base와 충돌할 때(또는 base 이름이 다르거나
변경 있는 `tc/pr-<N>`에 열린 TC PR이 없을 때)만 막고, 봇 머지가 실패하면 엔진 PR에 작성자를 부르는 댓글이 달린다.

이에 맞춰 사용자가 정했다(2026-12-14, `cubrid-orchestrate/principles.md`):

1. `/run all` 직전에는 언제나 sync(`cubrid-pr-sync`)를 한다. 엔진 브랜치는 매번, `tc/pr-<N>`는 TC develop과 충돌하거나
   그 뒤 develop에 들어온 TC를 이 PR이 고치거나 빼야 할 때만 합친다(2026-12-22에 바뀜, 아래). 실패한 run 뒤 엔진 수정은 sync한 엔진 브랜치에 커밋해
   sync와 함께 push하고 `/run all`. TC 쪽 수정(우리 TC 답, TEMP 제외)은 sync 뒤에 넣고, sync가 엔진 head를 그대로 두었으면
   `/run rerun <id>`, 움직였으면 `/run all`.
2. TEMP 제외 커밋도 sync 뒤에 넣고 엔진 머지 전에 revert한다. 임시 제외 아래의 green은 여전히 머지 증거다(ADR 0076).
3. TC PR 리뷰어: 엔진 PR을 ready로 바꾸는 바로 그 단계에서, 변경 파일이 있는 우리 TC PR에도 `shparkcubrid`를 요청한다. 엔진
   머지는 엔진 PR 승인 하나로 충분하고, TC PR의 사람 인라인 댓글은 엔진 머지 전에 모두 답한다.
4. green 뒤 TC develop이 움직여 머지 게이트에서 TC PR이 충돌하면 sync(그 TC 브랜치 포함)와 `/run all`을 다시 하고 green을 받아 머지한다.
   TC만 'Update branch'하고 엔진 green을 유지하는 길은 쓰지 않는다. 엔진이 이미 머지된 뒤 봇의 TC 머지가 충돌로 멈추면 그때만
   `tc/pr-<N>`에 TC develop을 단독으로 merge한다(엔진은 이미 develop에 있다).

기계적으로 따라오는 것:

- 게이트는 합친 run이다. `/run <suite> head`(합치지 않은 run)는 쓰지 않는다.
- rerun의 증거는 `plan/checkout`의 `[checkout]` 줄(엔진 head + E, TC `tc/pr-<N>` 끝 + pin)이고, 상시 실패 판정의 조상 검사는
  시험한 엔진(head 또는 E)에 대해 한다.
- rerun은 원래 E를 쓰므로, develop 쪽 수정을 받아야 사라지는 실패는 sync와 `/run all`로 다시 시험한다. 충돌로 멈춘 run도
  sync(Overlap 절차)와 `/run all`이다.
- 동기화 불일치(다른 PR의 TC가 그 엔진보다 먼저 TC develop에 있는 것)는 봇 머지 뒤에는 `tc/pr-*`가 아닌 TC PR(QA·fork)이 TC
  develop에 먼저 들어간 경우로 좁아진다.
- 엔진 머지 직전에 두 TC 저장소의 `git diff --name-status origin/develop...origin/tc/pr-<N>`이 이 PR의 TC 파일만 보이는지 본다:
  `tc/pr-<N>`에서 지운 파일은 squash 머지로 TC develop에서도 지워진다. TC 변경을 빼려면 revert commit을 push한다.
- notifier는 머지된 내 엔진 PR도 그 TC PR이 열려 있는 동안 계속 보고(봇 머지 실패 댓글), 충돌로 멈춘 run을 `CI 충돌`로,
  봇 단계의 `Check TC PRs` 실패를 확인 필요로 알린다.

## 이행

두 단계의 전환은 날짜가 아니라 표식으로 본다. CUBRIDQA-1741은 gha-ci 체크 설명의 `merged develop <commit>`, CUBRIDQA-1742는
`gh pr view 9130 -R CUBRID/cubrid --json mergedAt`이 비어 있지 않거나 tc-sync-bot이 머지한 TC PR이다. 표식 전의 옛 규칙과 표식은
스킬마다 `Transition` 절 하나에 모았고, 표식을 처음 본 세션이 알리면 그 절을 통째로 지운다(principles.md "A transition rule is
deleted the moment the new mode is seen"). 지울 때 그 절에만 있던 PITFALLS 규칙은 `- Retired rule (ADR 0093):`으로 바꾸고 사례는
남긴다.

## 검토한 안

- **충돌이 날 때만 저장소별로 sync**(CI가 어차피 develop과 합쳐 시험하므로): 2026-12-14에 사용자가 기각했다. 2026-12-22에 팀
  룰북(cubrid-testcases#5279, private-ex#6037)이 TC 브랜치를 그렇게 정해, 사용자가 TC 브랜치만 룰북을 따르게 바꿨다("응 바꿔").
  엔진 브랜치는 그대로 매번 맞춘다.
- **머지 게이트의 TC 충돌을 TC PR의 'Update branch'로만 풀고 엔진 green 유지**: 사용자가 기각했다(Q3 "b로 해"). 합친 TC가 바뀌면
  다시 시험한다.

## 결과

- ADR 0076(임시 제외 아래 green은 머지 증거)은 그대로다. 다만 그 ADR이 기각한 "sync 후 `/run all`"은 이제 제외를
  대신하는 안이 아니라 제외에 앞서는 단계다.
- `cubrid-pr-merge`는 TC PR을 ready로 바꾸거나 머지·닫지 않고 `Check TC PRs`를 다시 돌리지 않는다. 엔진 머지 뒤 봇이 TC PR을
  머지했거나 닫았는지 확인하고, 아니면 보고에 적고 notifier가 봇 댓글을 잡게 둔다. QA Scenario는 머지 시점 TC PR의
  changedFiles로 정한다.
