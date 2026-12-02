# TC-ex PR #4901 리뷰 보고서 (2차)

**PR:** [CUBRID/cubrid-testcases-private-ex#4901](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/4901)
**제목:** [CBRD-27406] Add shell testcase for the leaks and the query entries of a QUERY_CACHE subquery
**작성자:** youngjinj
**HEAD SHA:** `7c362507a` (1차 리뷰 `f0ab0b743`, base develop)
**JIRA:** CBRD-27406 / 엔진 PR #7914, #7998 (머지됨)
**리뷰 일시:** 2026-11-24
**리뷰 결정:** private-ex #4901 Approve (본문 없음)

> **TL;DR** (Non-blocking): 1차 때 보류한 이유(jihyekim-0 지적: 판정 3, 7, 9, 10, 12 가 CBRD-27583 이후 `do_execute_prepared_subquery ()` 를 지나지 않음)를 작성자가 `cast(? as int)` 로 고쳤다. jihyekim-0 이 고친 head 에서 경로와 fail-before 를 확인하고 Approve 했고, 로컬 develop debug 실행도 OK 다.

## Summary

- **변경 요약**: prepared 문장 두 곳의 마커를 `cast(? as int)` 로 바꿔 PREPARE 때 plan 을 만들게 했다(`50e3cfb95`). `7c362507a` 는 주석만 바꿨다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| prepared 경로 판정 3, 7, 9, 10, 12 가 `do_execute_prepared_subquery ()` 를 지남 | jihyekim-0 리뷰(6015745453): develop `8e6c51784` 에서 호출 200, 3, 1, 30, 200회 | 통과 |
| #7998 수정이 다시 깨지면 잡음(fail-before) | jihyekim-0: 수정을 뺀 빌드에서 판정 3, 7, 9, 10, 12 NOK, 수정 전 `6497720` 11 NOK | 통과 |
| 판정 9 의 "마커 하나에 값 두 개" 절차 유지 | `cbrd_27406.sh` 의 cast 판, 기대 건수 그대로 | 통과 |

파일 검토: 바뀐 두 커밋은 마커 두 곳과 주석 두 줄이다. 판정 번호와 기대 건수는 그대로다.

## TLA+ Verification

면제: TC 만 바뀐 PR 이다(엔진 diff 없음).

## Runtime Verification

- 로컬 `just ctp shell _06_issues/_26_2h/cbrd_27406` (`TC_REF=7c362507a2`), develop `de4bb116e5` CI optdebug 타볼: PASSED 1/1.
- fail-before 와 경로 확인은 jihyekim-0 의 결과(50e3cfb95, optdebug, gdb 호출 횟수)를 인용한다. `7c362507a` 는 주석만 바뀌었다.
