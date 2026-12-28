# PR #5391 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#5391](https://github.com/CUBRID/cubrid-testcases/pull/5391)
**제목:** [CBRD-27580] Add testcase for a multi-column index range scan whose bounds have different types
**작성자:** junsklee
**HEAD SHA:** `eeef590706f30dd30cddade48e6553ce236bd6fe`
**JIRA:** CBRD-27580 (Correct Error, Resolved) / 연관: CBRD-27510 (수정, CUBRID/cubrid#8022), CBRD-26396 (원인)
**TC PR:** 이 PR 자체 (엔진 변경 없음)
**리뷰 일시:** 2026-12-24
**리뷰 결정:** TC PR Approve

> **TL;DR** (Non-blocking): 수정 직전 빌드에서 열 케이스가 모두 실패하고 develop 에서는 모두 통과합니다. 머지를 막을 문제는 없습니다. test.md 의 Case 8 대조군이 빠져 제안으로 남깁니다.

## Summary

- **변경 요약**: 하한 키와 상한 키의 타입이 다른 다중 컬럼 인덱스 range scan 의 TC 1개와 답지 추가
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)
- `cbrd_27580.sql:139` - test.md 의 Case 8(조인, 하한과 상한의 타입 구성이 같음)이 없습니다. `t.a between o.i and 40` 한 쌍을 제안합니다. 수정 전 release 에서도 맞는 대조군입니다.
- `cbrd_27580.sql:140`, `:21` - NIT. 조인 컬럼 값의 타입이 행마다 달라진다는 설명은 수정 전 동작입니다. develop 의 `domain_key_rule` 은 타입만 보므로 DOUBLE 은 모든 행에서 DOUBLE 로 남습니다.
- `cbrd_27580.sql:16` - NIT. "other types of the same values" 라고 적었지만 `10` 과 `10.5` 는 다른 값입니다.

## develop 대비 달라지는 것
없음. 케이스 파일과 답지만 추가합니다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| T1 리터럴, 상한만 소수 | Case 1 | 통과 |
| T2, T3 바인드, 상한만 / 하한만 소수 | Case 3 | 통과 |
| T4 하한과 상한의 타입이 같음 | Case 1 의 `10 and 40` (리터럴) | 통과 |
| T5 타입이 섞인 IN + BETWEEN | Case 4 | 통과 |
| T6 `>=`, `<=` 형태 | Case 3 의 두 번째 prepare | 통과 |
| T7 조인 안쪽 범위, 상한만 소수 | Case 8 | 통과 |
| T8 조인 안쪽 범위, 타입이 같음 | 없음 | 제안 |

- 문장 102개와 답지 블록 102개가 맞고, 인덱스를 쓴 질의와 쓰지 않은 질의의 결과가 모두 같습니다. `Error:` 블록은 없습니다.
- 헤더에 `;` 로 끝나는 줄, `'`, `?` 가 없습니다. 위치는 Correct Error 규칙에 맞습니다.
- PR 본문의 수정 전 release 블록 수는 재실행 결과와 같습니다.

## TLA+ Verification
해당 없음. 엔진 코드를 바꾸지 않습니다.

## Runtime Verification

| 빌드 | 실행 | 결과 |
|---|---|---|
| 수정 전 `a9940d67a` release (직접 빌드) | sql 3회 | 3회 NOK. 다른 블록 Case 1~10 = 2, 2, 5, 2, 3, 1, 2, 3, 1, 1 |
| 수정 전 `a9940d67a` optdebug (직접 빌드) | sql 1회 | NOK, 코어 1개. Case 1 에서 `db_get_int`(dbtype_function.i:162), `db_get_numeric_precision`(:978) assert |
| develop `2c4a5ae7e9` optdebug (CI 보관본) | sql 3회, sql_by_cci 1회 | 모두 OK |
| develop `2c4a5ae7e9` release (CI 보관본) | sql 1회, sql_by_cci 1회 | 모두 OK |
| develop `2c4a5ae7e9` release | `_13_issues/_26_2h` 전체 | 364개 OK |

- testcases ref: `pull/5391/head` (`eeef590706f3`).
- 제안한 Case 8 한 쌍은 수정 전 release, develop optdebug 와 release 에서 돌렸습니다. 짝 질의와 결과가 같고 다른 블록은 바뀌지 않습니다.
- 수정 커밋 `be683e04c` 자체는 돌리지 않았습니다. 수정 후 판정은 develop 기준입니다.
