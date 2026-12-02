# cubrid-testcases-private-ex #4901 TC 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#4901](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/4901)
**제목:** [CBRD-27406] Add shell testcase for the leaks and the query entries of a QUERY_CACHE subquery
**작성자:** youngjinj
**HEAD SHA:** `f0ab0b743` (base develop)
**JIRA:** CBRD-27406 / 엔진 PR #7914, #7998 (머지됨) / 연관: CBRD-27583 (untyped `?` 문장의 컴파일을 첫 EXECUTE 로 미룸)
**리뷰 일시:** 2026-11-17
**리뷰 결정:** 게시 보류 — jihyekim-0 지적에 작성자가 답한 뒤 다시 본다. CI-only 엔진 PR 은 만들지 않음(사용자 결정)

> **TL;DR** (작성자 확인 필요): 새 결함은 찾지 못했지만, jihyekim-0 의 11-17 지적(판정 3, 7, 9, 10, 12 의 `PREPARE ... ?` 가 develop 에서 `do_execute_prepared_subquery ()` 를 지나지 않음)에 작성자 답변이 없다. 최신 develop optdebug 에서 12/12 OK 인 것은 그 지적과 모순되지 않는다(지적은 "고쳐진 경로를 안 지나므로 깨져도 OK" 라는 것).

## Summary

- **변경 요약**: `QUERY_CACHE` 서브쿼리의 query entry 한도와 누수를 CS·SA, valgrind 로 보는 shell TC 1개 추가(판정 12개).
- **주요 이슈**: 기존 지적(prepared 경로 미통과)이 열려 있음
- **확인 필요 사항**: 없음 (기존 스레드 답변 대기)

---

## Findings

없음 (열린 지적은 Existing Comments)

## TC PRs

기준: JIRA 첨부 `cbrd-27406_test_scenarios_20260922_0047.md` 의 시나리오와 PR 본문의 판정이 TC 에 있고, 판정이 엔진 수정 경로를 지나는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 첨부 1 (100회 누수) | 판정 5 | 통과 |
| 첨부 3 (CS, plandump -d) | 판정 4 | 통과 |
| 첨부 4 (300회 한 트랜잭션) | 판정 6 | 통과 |
| 첨부 5 (UPDATE, INSERT SELECT, CTE, 스칼라, prepared CTE) | 판정 7 | 부분 (prepared CTE 는 jihyekim-0 지적) |
| 첨부 6 (서로 다른 50문장) | 판정 8 | 통과 |
| 첨부 7, 8 (EXECUTE 값 개수 오류, prepared 30회) | 판정 9, 10 | 부분 (jihyekim-0 지적) |
| MERGE INTO | 판정 11 | 통과 |
| 첨부 2 (RSS 5만 회) | 뺌: shell_perf 대상(룰북) | 해당 없음 |

헤더 주석(DESCRIPTION heredoc)에 `;` 없음.
판정: 작성자가 열린 지적을 처리한 뒤 다시 판단.

## TLA+ Verification

면제 — TC 파일만 추가되고 엔진 diff 가 없다.

## Runtime Verification

- 로컬 `just ctp shell _06_issues/_26_2h/cbrd_27406`, PR head `f0ab0b743` 트리, develop `3421d763b` CI optdebug 타볼(`libcubrid.so` `e9312ed1`): 12/12 OK, 74초.
- fail-before 는 작성자 표(`6497720` 11 NOK, `29ae67b` 일부 NOK)를 근거로 쓰고 다시 돌리지 않았다. jihyekim-0 의 호출 횟수 표(fa6664e 200회 -> 52193efa9 이후 0회)는 다시 재지 않았다.
- gha-ci 증거 없음: TC 전용 PR 이라 CI-only 엔진 PR 이 있어야 한다(P2, grill 질문).

## Existing Comments

| 작성자 | 내용 | 상태 |
|---|---|---|
| jihyekim-0 (11-17 04:16Z) | 판정 3, 7(prepared CTE), 9, 10, 12 가 CBRD-27583 이후 prepared 경로를 지나지 않음, `?` 없이 prepare 하자는 제안 | 작성자 답변 없음 |
