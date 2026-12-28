# PR #9477 코드 리뷰 보고서 (2차, 새 커밋만)

**PR:** [CUBRID/cubrid#9477](https://github.com/CUBRID/cubrid/pull/9477)
**제목:** [CBRD-29334] Look for a foreign key before preparing its check for every row
**작성자:** soheejung-cs
**HEAD SHA:** `b37b4ebeb3f7403fd3835eafeb4f9ad965968583` (1차 `7911b25884`, merge-base `6249fbd06d`)
**JIRA:** CBRD-29334 / 연관: CBRD-29298 (parent)
**TC PR:** CUBRID/cubrid-testcases#5381 (빈 draft) / CUBRID/cubrid-testcases-private-ex#6142 (빈 draft)
**리뷰 일시:** 2026-12-24
**리뷰 결정:** 엔진 PR Approve / TC PR 2개는 바뀐 파일이 없어 리뷰 없음

> **TL;DR** (Non-blocking): 1차에서 올린 두 의견이 모두 맞게 반영됐습니다. 새 조기 반환은 아래 반복문의 건너뛰기 조건과 같아서 검사 결과가 develop 과 같습니다. 검사 준비가 실패하면 이제 문장이 오류로 끝나고 행이 남지 않습니다.

## Summary

- **변경 요약**: 기본 키와 외래 키 열을 하나도 고치지 않는 `UPDATE` 는 바로 돌아가고, `heap_attrinfo_start_with_index ()` 실패는 오류로 돌려줍니다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## 문제 판정

**실제 문제.** 1차 판정과 같습니다(외래 키가 없는 테이블의 비용). 새로 고친 실패 경로도 실제 문제입니다. develop 에서 메모리 할당 실패를 주입하면 부모가 없는 행이 커밋됩니다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 외래 키가 없는 테이블의 행당 `UPDATE` 비용이 줄어든다 | 인덱스 1개 -3.2%, 5개 -6.5% | 충족 |
| 외래 키가 없는 테이블의 행당 `INSERT` 비용이 줄어든다 | 같은 함수를 같은 조건으로 지난다. 재지 않음 | 충족 (코드 근거) |
| 외래 키가 있는 테이블의 검사 결과는 그대로다 | 네 출력 602줄 중 다른 줄 0 (debug, release 각각) | 충족 |

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 외래 키가 있고 다른 열만 고치는 `UPDATE` | 행당 28,600 | 27,514 (-3.8%) | 1차 의견 반영 |
| 외래 키 열을 고치는 `UPDATE` | 행당 84,103 | 84,388 (+0.3%) | 필요 (클래스 표현을 한 번 더 얻음) |
| 검사 준비가 메모리 부족으로 실패 | 검사 없이 커밋 | 오류, 행 없음 | 맞는 방향 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 외래 키 검사 결과 유지 | 아래 비교 | 통과 |
| 준비 실패는 오류로 끝난다 | 아래 주입 실행. SQL 로는 만들 수 없음 | 통과 |

두 TC PR 에는 바뀐 파일이 없습니다. 실패를 SQL 로 만들 수 없어 TC 를 더하지 않은 판단이 맞습니다.

## TLA+ Verification

해당 없음. 새 커밋은 자기 스레드가 얻은 클래스 표현을 읽는 조건과 오류 반환만 바꿉니다. 공유 상태나 잠금 순서는 그대로입니다.

## Runtime Verification

- **빌드**: CI tarball. base develop `8f58b3a6ed`, head `c4b36c87f7`(head 를 그 develop 에 합친 것). debug 와 release. 두 빌드의 차이는 이 PR 뿐입니다.
- **조건의 동등성** (코드): 반복문은 "외래 키 열이 SET 에 없고 `pk_root_oid` 가 NULL" 이면 건너뜁니다. `pk_root_oid` 는 기본 키 열이 SET 에 있을 때만 채워집니다. 조기 반환의 조건은 이 둘의 합입니다. `att_id` 가 NULL 이면 `locator_index_has_attr ()` 가 참이라 전처럼 모두 검사합니다.
- **결과 비교** (CS): 1차의 `s.sql`, `s2.sql` 에 `evidence/r2/s3.sql` 을 더했습니다. 여러 열 중 하나만 SET, NULL 키, 기본 키 없는 자식, 외래 키 열의 `ON UPDATE CURRENT_DATETIME`, 키를 바꾸는 트리거, `MERGE`, `ON DUPLICATE KEY UPDATE`, 파티션 이동, 자기 참조, 여러 테이블 `UPDATE`.
- **JDBC** (`Two.java`): autocommit 에서 PreparedStatement 하나를 3~4번씩 실행. `ON DUPLICATE KEY UPDATE` 와 `MERGE` 의 서브쿼리가 파티션 테이블을 읽습니다. 다른 줄 0.
- **실패 주입** (`failm.c`): 137열 테이블에서 `heap_attrinfo_start_with_index ()` 의 N번째 할당을 실패시킵니다. `INSERT` 의 2번째와 `UPDATE` 의 3번째가 외래 키 검사입니다. develop 은 둘 다 `999` 를 커밋하고, head 는 둘 다 메모리 부족 오류로 끝납니다. debug 와 release 가 같고, assert 는 없습니다.
- **명령어 수** (release, SA, 50,000행, 3회 중앙값, 빈 질의 값을 뺌, 빌드마다 DB 하나): 인덱스 1개 27,987 -> 27,081, 5개 30,286 -> 28,329, 외래 키와 무관한 열 28,600 -> 27,514, 외래 키 열 84,103 -> 84,388.
- **보지 않은 것**: CTP 는 로컬에서 돌리지 않았습니다. run 51547524404 는 리뷰 시점에 끝나지 않았습니다.

## Existing Comments

| 작성자 | 위치 | 내용 | 상태 |
|---|---|---|---|
| hornetmj | `locator_sr.c:4697` | 준비가 실패하면 검사 없이 성공으로 끝난다 | 반영됨. 주입 실행으로 확인 |
| xmilex-git | `locator_sr.c:4691` | 키를 고치지 않는 `UPDATE` 도 바로 돌아가기 | 반영됨. 명령어 수로 확인 |
