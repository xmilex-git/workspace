# PR #9477 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9477](https://github.com/CUBRID/cubrid/pull/9477)
**제목:** [CBRD-29334] Look for a foreign key before preparing its check for every row
**작성자:** soheejung-cs
**HEAD SHA:** `7911b2588490bd5f2ca7a4cb327e936a528dafc8` (develop merge-base `6249fbd06d`)
**JIRA:** CBRD-29334 (Sub-task, Open) / 연관: CBRD-29298 (parent)
**TC PR:** CUBRID/cubrid-testcases#5381 (빈 draft) / CUBRID/cubrid-testcases-private-ex#6142 (빈 draft)
**리뷰 일시:** 2026-12-24
**리뷰 결정:** 엔진 PR Comment / TC PR 2개는 바뀐 파일이 없어 리뷰 없음

> **TL;DR** (Non-blocking): 외래 키가 없는 테이블의 `UPDATE` 명령어 수가 행마다 1,000~2,100개 줄고, 외래 키 검사 결과는 develop 과 같습니다. 외래 키가 있는 테이블은 행마다 약 350개 늘어나는데, 같은 자리의 조건을 조금 넓히면 오히려 약 1,400개가 줄어듭니다.

## Summary

- **변경 요약**: `locator_check_foreign_key ()` 가 클래스 표현(테이블 구조의 캐시본)에서 외래 키 인덱스를 먼저 찾고, 없으면 바로 돌아갑니다.
- **주요 이슈**: 외래 키가 있는 테이블의 비용 증가 (Non-blocking 1)
- **확인 필요 사항**: 없음 (오류 경로는 hornetmj 님이 이미 올렸습니다)

---

## Findings

### Non-blocking (should consider)

1. `src/transaction/locator_sr.c:4691` - 외래 키가 하나라도 있으면 클래스 표현을 두 번 얻으므로 행마다 약 350 명령어가 늘어납니다.
   외래 키와 기본 키를 건드리지 않는 `UPDATE` 는 뒤의 루프가 모든 외래 키를 건너뜁니다. 그래서 이 자리에서 돌아가도 결과가 같습니다.
   ```c
   if (!locator_index_has_attr (index, att_id, n_att_id) && (OID_ISNULL (&pk_root_oid) || ...))
     continue;   /* pk_root_oid 는 기본 키 열을 SET 할 때만 채워진다 */
   ```

## 문제 판정

**실제 문제.** develop `6249fbd` release 에서 외래 키가 없는 21열 테이블을 고칠 때, 버리는 준비에 행마다 1,032개(인덱스 1개), 2,139개(인덱스 5개) 명령어를 씁니다. 결과가 틀리는 문제는 아니고 비용 문제입니다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 외래 키가 없는 테이블의 행당 `UPDATE` 비용이 줄어든다 | 인덱스 1개 -3.7%, 5개 -7.0% (아래 측정) | 충족 |
| 외래 키가 없는 테이블의 행당 `INSERT` 비용이 줄어든다 | 같은 함수를 같은 조건으로 지난다. PR 표는 -0.6% 이고 흔들림 안이라고 적었다. 따로 재지 않음 | 충족 (코드 근거) |
| 외래 키가 있는 테이블(자기 참조, 분할 포함)의 검사 결과는 그대로다 | 두 debug 빌드의 출력 298줄이 같다 | 충족 |

design.md 와 test.md 첨부는 없습니다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 외래 키가 없는 테이블 | 행마다 속성 정보를 만들고 버림 | 바로 돌아감 | 필요 |
| 외래 키가 있고 다른 열만 고치는 `UPDATE` | 행당 28,615 | 28,963 (+1.2%) | 피할 수 있음 (Non-blocking 1) |
| 외래 키 열을 고치는 `UPDATE` | 행당 82,111 | 82,452 (+0.4%) | 필요 |
| 클래스 표현을 얻지 못함 | 오류를 세운 채 `NO_ERROR` | 오류 반환 | 맞는 방향 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 외래 키 검사 결과 유지 | 기존 sql 스위트 통과, 아래 debug 비교 | 통과 |
| 비용 감소 | PR 의 표, 아래 측정 | 통과 |

두 TC PR 에는 바뀐 파일이 없습니다. 동작이 바뀌지 않아 TC 를 더하지 않은 판단이 맞습니다.

## TLA+ Verification

해당 없음. 이 diff 는 자기 스레드가 얻은 클래스 표현을 읽고 놓기만 합니다. 공유 상태나 잠금 순서를 바꾸지 않습니다. DML 이 클래스 잠금을 쥔 동안 외래 키를 더하거나 지우는 DDL 은 `SCH_M_LOCK` 에서 기다립니다(두 세션 실행으로 확인).

## Runtime Verification

- **빌드**: CI tarball. base `6249fbd`, head `22e4441`(head 를 `6249fbd` 에 합친 것). debug 와 release.
- **결과 비교** (debug, CS): 단일/다중 열, 자기 참조, 분할된 부모와 자식, 행의 파티션 이동, `MERGE`, `ON DUPLICATE KEY UPDATE`, `REPLACE`, 트리거, `ON DELETE SET NULL`, 외래 키 추가와 삭제, prepared statement. 출력 298줄 중 다른 줄 0개, assert 0개.
- **DDL 경합과 CS `loaddb`** (debug): 열린 `INSERT` 앞에서 외래 키 추가와 삭제가 모두 잠금 대기로 끝납니다. 추가가 커밋된 뒤의 `INSERT` 는 검사를 받습니다. CS `loaddb` 는 이 함수를 부르지 않습니다(`LC_FORCE_FLAG_DONT_CHECK_FK`). 두 빌드가 같습니다.
- **명령어 수** (release, SA, 50,000행, 3회 교대, 중앙값, 빈 질의 값을 뺌): 인덱스 1개 28,127 -> 27,095, 5개 30,436 -> 28,297.
- **제안한 조건**: `locator_sr.c` 만 다시 컴파일해 SA 에서 돌렸습니다. 28,840 -> 27,448, 고치지 않은 대조본과 출력 344줄이 같습니다. 서버 모드로는 돌리지 않았습니다.
- **CI** (run 51344581721): build, sql, medium, sql_by_cci 통과. shell 은 `cbrd_28270` 하나가 NOK 입니다. 접속 분배를 보는 케이스이고, 관계없는 PR 9460 의 run 51302651653 도 같은 6번 항목에서 실패했습니다.

## Existing Comments

| 작성자 | 위치 | 내용 | 상태 |
|---|---|---|---|
| hornetmj | `locator_sr.c:4697` | `heap_attrinfo_start_with_index ()` 가 실패하면 검사 없이 성공으로 끝난다 | 답변 없음. 코드로 보아 맞는 지적. 다시 올리지 않음 |
