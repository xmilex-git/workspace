# TC PR #4316 리뷰 보고서 (2차, 엔진 PR #8625)

**PR:** [CUBRID/cubrid-testcases#4316](https://github.com/CUBRID/cubrid-testcases/pull/4316)
**제목:** [CBRD-28066] Add a testcase: collections over a bound value load and keep the types
**작성자:** soheejung-cs (bot 브랜치 `tc/pr-8625`)
**HEAD SHA:** `821d30f66a` (1차 리뷰 `681b263fc`) / 엔진 #8625 `94f01c938a` (merge-base `051a19c358`, 1차 Approve 는 `da38099a7`)
**JIRA:** CBRD-28066
**리뷰 일시:** 2026-11-24
**리뷰 결정:** testcases #4316 Approve (본문 없음). 엔진 #8625 의 `5d4d00006` 은 승인 뒤 변경, 재리뷰 안 함(사용자 결정)

> **TL;DR** (Non-blocking): 1차 코멘트 두 건이 반영됐다. Case 13 에 WHERE 절 값 비교를 더했고, 머리 주석의 `;` 를 쉼표로 바꿨다. 작성자 설명대로 선택 목록 꼴은 회귀를 잡고 WHERE 꼴은 값을 확인해서 둘 다 둔 판단이 맞다. 엔진 PR 은 우리 Approve 뒤에 `5d4d00006` (type_checking.c 8줄)이 들어왔다.

## Summary

- **변경 요약**: Case 13 에 `list (...) = {…}` WHERE 비교 세 꼴, Case 14 (`{1, nvl (?, 'x')} = {1, 'zz'}` 의 결과 열이 논리값)를 더했다(`bc100d89d`). 나머지는 develop merge.
- **주요 이슈**: 없음
- **확인 필요 사항**: 엔진 #8625 의 `5d4d00006` 은 우리 Approve(`da38099a7`) 뒤의 변경이다(Runtime Verification).

---

## Findings

없음

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| JIRA 재현, 운반 자리, 캐시가 찬 뒤 | Case 1~9 (1차와 같음) | 통과 |
| 다열 표 집합의 값 | Case 13 WHERE 비교(`'zz'` 1행, `'yy'` 0행) | 통과 |
| 선택 목록 꼴이 회귀를 잡음 | 작성자: 고치기 전 head `cc1a69380` release 에서 41581056 을 찍어 NOK | 통과 |
| 집합 비교의 결과 열 도메인 | Case 14 (엔진 `5d4d00006`) | 통과 |

파일 검토: 머리 주석에 `;` 가 없다. 답안은 CI 에서 통과했다.

## TLA+ Verification

면제: TC 만 바뀐 PR 이다. 엔진 PR 은 1차 리뷰 `.claude/review/PR-8625/tla/collection-domain`.

## Runtime Verification

- CI run 45114113019 (엔진 `e7920871c0`, `tc/pr-8625` `e58038715`, `bc100d89d` 포함): sql 통과. sql_by_cci 실패 2건(`cbrd_28202`, `cbrd_27752`)은 #8587 실행에서도 실패해 이 PR 과 무관하다.
- 엔진 head `94f01c938a` 의 CI 는 아직 돌고 있다(develop sync). `5d4d00006` 은 `pt_coerce_expr_arguments ()` 가 결과가 논리값인 비교에는 원소 타입을 올리지 않게 한다(+8 -3). 이 변경은 이번 요청 목록(TC PR)의 범위 밖이라 다시 리뷰하지 않았다.
