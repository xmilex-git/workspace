# PR #6037 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#6037](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/6037)
**제목:** [CUBRIDQA-1806] Follow the bot's TC PR flow and complete the commit words in the shell rulebook
**작성자:** tw-kang
**HEAD SHA:** `2618713e71` (develop merge-base `78efd3a2a1`)
**JIRA:** CUBRIDQA-1806 (Sub-task, In Progress, 담당 taewoo kang) / 연관: CUBRIDQA-1735 (상위)
**TC PR:** 이 PR 자체가 TC repo 문서 PR. 엔진 PR 없음. sql 쪽 짝은 CUBRID/cubrid-testcases#5279
**리뷰 일시:** 2026-12-22
**리뷰 결정:** Comment (review 6452700523, inline 5011400795, 5011400808)

> **TL;DR** (Non-blocking): 봇의 TC PR 흐름을 적은 문장은 실제 워크플로와 맞는다. 다만 :46이 충돌을 푼 뒤의 `/run`을 빠뜨렸고, base merge를 충돌일 때만으로 좁혀 나중에 develop에 들어온 TC를 고칠 길을 막는다.

## Summary

- **변경 요약**: `shell/AGENTS.md` 한 파일(+8/-8). TC PR 머지와 닫기를 봇에게 맡기고, squash 본문 쓰는 법과 커밋 낱말 규칙을 채움
- **주요 이슈**: :46 두 가지
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. `shell/AGENTS.md:46` 예가 충돌을 푼 뒤 `/run` 없이 `Check TC PRs`만 다시 돌린다. 이 검사는 충돌 여부만 보고, TC push는 엔진 head를 바꾸지 않아 이전 CI 통과가 남는다. 손으로 푼 TC가 시험 없이 develop에 머지된다. 근거: `tc-merge-gate.yml`의 `Merge Blocked` 코멘트 2단계 "Run `/run <suite>` again, so the fixed TC is tested", `docs/pull-requests.md` "test it with `/run`, and re-run the gate".
2. `shell/AGENTS.md:46` "only when ... reports a conflict"는 브랜치를 만든 뒤 develop에 들어온 TC를 고쳐야 하는 경우를 막는다. 그 TC는 브랜치에 없고 CI는 충돌이 아니라 NOK를 낸다. 실제 사례: `tc/pr-8782`의 `a544032a03`에는 `cbrd_28430.sh`가 없고(404), develop merge `f63ccb9432`로 들어온 뒤 `50e23b0d1`이 고쳤다.

## develop 대비 달라지는 것

룰북 문장과 엔진 repo develop `b702ce4075`의 워크플로 코드 대조.

| 룰북 문장 | 실제 | 판정 |
|---|---|---|
| :20, :62 엔진 머지 뒤 봇이 squash 머지, 변경 없으면 닫음, 브랜치 삭제 | `tc-pin.yml` `land ()`, `tc-branch-finalize.yml` | 맞음 |
| :20 머지 없이 닫히면 닫고 삭제, reopen이면 되살림 | `tc-branch-sync.yml` reopened 분기. private-ex#5613(변경 2파일)이 2026-12-09 07:01Z에 복구됨 | 맞음 (엔진 docs는 아직 "lost") |
| :38 기본 제목, 머지 때 제목 사용 | `tc-branch-sync.yml` `TC_PR_TITLE`. private-ex#5976, #5988은 기본 제목 그대로 머지됨 | 맞음 |
| :40 본문이 없으면 커밋 메시지, HTML 주석 제외, 자리표시가 남으면 무시 | `tc-pin.yml` squash body 부분. 채운 #6021과 안 채운 #5988의 커밋 본문으로 확인 | 맞음 |
| :46 CI가 빌드 전에 base를 엔진과 `tc/pr-<N>`에 합침 | `gha-ci.yml` `merge` job (`/run ... head`는 예외) | 맞음 |
| :46 충돌 보고 위치(CI, `Check TC PRs`, 머지 뒤 봇 코멘트) | `gha-ci.yml`, `tc-merge-gate.yml`, `tc-pin.yml` `stopped ()` | 맞음 |
| :46 충돌을 푼 뒤 절차 | 게이트 코멘트에는 `/run` 단계가 있음 | Finding 1 |
| :62 변경 없는 TC PR은 엔진 PR을 막지 않음 | `tc-merge-gate.yml` `FILES = 0`이면 통과 | 맞음 |
| :64 release에서는 봇이 돌지 않고 CI가 shell을 돌리지 않음 | release/11.4, 11.3에 `tc-*.yml` 없음. CircleCI는 medium, sql(11.4는 plcsql도). Jenkins 이미지 기본값 `TEST_SUITE medium:sql` | 맞음 |

:48 커밋 낱말: #5842의 sjkimxxx 지적 2건(merge 커밋, 이동 커밋)이 반영됨. `writing-rules.md` :181, :183, :185의 `_25_unstable` 이동과도 맞는다.

## TC PRs

옮기거나 고친 TC 없음. JIRA의 룰북 할 일 2건(표시 쓰는 법, 예전 절차 수정) 중 shell 쪽은 충족, sql 쪽은 #5279.

## TLA+ Verification

해당 없음: diff는 `shell/AGENTS.md` markdown 한 파일이고 엔진 코드가 없다.

## Runtime Verification

문서 PR이라 엔진 빌드와 CTP는 돌리지 않았다. 워크플로 코드, TC PR 이벤트 기록, develop의 squash 커밋을 읽어 확인했다.

## 우리 스킬과 다른 곳 (로컬 기록)

| 항목 | 룰북 | 우리 스킬 |
|---|---|---|
| base merge | 충돌일 때만 `tc/pr-<N>`에 merge | `cubrid-pr-sync` P10, `ci-test-result-handle` P19: `/run all` 앞마다 세 repo sync |
| 충돌 해소 | `tc/pr-<N>`만 merge | `cubrid-pr-sync` P11, `cubrid-pr-merge` P20: 세 repo sync 뒤 `/run all` |
| squash 본문 | 표시 사이에 씀 | tc-author, pr-merge, ci-test-result-handle, pr-sync에 규칙 없음 |
| 커밋 제목 | `Add testcase for ...` | tc-author: `Add sql/shell testcase for ...` |
| TEMP 커밋 | 예외 없음 (여섯 낱말) | `[TEMP, revert before merge] exclude ...` |
| reopen | TC 변경까지 되살아남 | tc-author P6: TC 커밋 없이 다시 생김 (2026-12-09 #8598 이전 동작) |
