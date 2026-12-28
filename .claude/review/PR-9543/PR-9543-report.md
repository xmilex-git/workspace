# PR #9543 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9543](https://github.com/CUBRID/cubrid/pull/9543)
**제목:** [CBRD-29405] Keep the loose index scan off when an aggregate query becomes a derived table
**작성자:** soheejung-cs
**HEAD SHA:** `9fb40ad10a` (develop merge-base `b33e73b3a1`)
**JIRA:** CBRD-29405 (Correct Error, Open) / 연관: 없음
**TC PR:** CUBRID/cubrid-testcases#5455 (`tc/pr-9543` `b6ccb0cab6`) / CUBRID/cubrid-testcases-private-ex#6225 (변경 없음)
**리뷰 일시:** 2026-12-28
**리뷰 결정:** 엔진 PR Approve (review 6525026685) / TC PR #5455 Approve (review 6525026769)

> **TL;DR** (Non-blocking): 티켓의 세 질의가 맞게 나오고, 힌트 없는 질의의 결과는 develop 과 같습니다. 같은 증상이 남는 질의가 두 가지 있습니다. 세션 변수 대입에 `LIMIT` 이 붙은 집계와 `SUM(1)` 입니다. 둘 다 develop 에서도 틀립니다.

## Summary

- **변경 요약**: 집계를 파생 테이블로 옮길 때 루스 인덱스 스캔 금지 표시(`PT_SELECT_INFO_DISABLE_LOOSE_SCAN`)도 옮깁니다.
- **주요 이슈**: 막을 문제 없음. 표시가 서지 않아 여전히 틀리는 질의 두 가지.
- **확인 필요 사항**: 그 두 가지를 이 PR 에 넣을지, 별도 이슈로 할지.

---

## Findings

### Non-blocking (should consider)
1. `src/parser/view_transform.c:8861`: 세션 변수 대입이 있는 집계에 `LIMIT` 이 붙으면 옮길 표시가 아직 없습니다. `pt_semantic_check_local ()` 은 `pt_check_order_by ()` 를 먼저 부르고, 이 함수가 집계를 파생 테이블로 옮깁니다. 세션 변수를 보고 표시를 세우는 블록은 그 뒤에 있습니다. `select /*+ INDEX_LS */ max (@x := @x + 1 + 0 * a) from t where a in (1, 2) limit 1` 은 develop 과 head 모두 2 입니다(힌트나 `LIMIT` 이 없으면 2002). 그 블록을 `pt_check_order_by ()` 앞으로 옮긴 시험 빌드에서는 2002 입니다.
2. `src/parser/parser_support.c`, `pt_find_aggregate_functions_pre ()`: 인자에 컬럼이 없는 집계(`name_info.name_count == 0`)는 `base_count` 만 올리고 `disable_loose_scan` 을 세우지 않습니다. `SUM (1)` 은 힌트가 있으면 1, 없으면 1001 입니다. 부질의가 없어도 같고, develop 도 같습니다. 바로 위 갈래와 같은 조건을 넣은 시험 빌드에서는 1001 입니다.
3. TC `cbrd_29405.sql` Case 6: `COUNT(*)` 만 있는 `LIMIT` 질의가 없습니다. 이 꼴은 develop debug 빌드에서 `btree_select_visible_object_for_range_scan ()` 의 assert 로 죽습니다. `SUM` 이 함께 있으면 죽지 않으므로 Case 6 은 이 자리를 지나지 않습니다.

## 문제 판정

**실제 문제.** develop `73d88e9c26` release 빌드에서 티켓의 꼴이 틀린 값을 냅니다(`COUNT(*)` 1000 대신 11 또는 1). 힌트는 결과를 바꾸면 안 됩니다. 티켓에는 오류가 없다고 적혀 있지만, 3번의 꼴은 debug 서버를 죽입니다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 상관 부질의와 `COUNT(*)`, `SUM` | TC Case 1 을 csql 로 실행, 1000/4998, 1000/4997 | 충족 |
| `ROW_NUMBER` 와 `COUNT(*)` | TC Case 2, 1000 | 충족 |
| `GROUP BY` 없는 집계와 `LIMIT` | TC Case 6, 2000/9995 | 충족 |
| `MIN`, `MAX`, `COUNT(DISTINCT)` 는 루스 인덱스 스캔 유지 | 다섯 꼴의 트레이스가 두 빌드 모두 `loose: true`. 안쪽 부질의에 `COUNT(*)` 가 있어도 유지 | 충족 |

`design.md`, `test.md` 는 없습니다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 모든 행이 필요한 집계가 파생 테이블로 옮겨진 `INDEX_LS` 질의 | 키 4개 읽음, 틀린 값 | 키 2004개 읽음, 맞는 값 | 예 |
| 같은 꼴의 `MIN`, `MAX`, `COUNT(DISTINCT)` | 루스 인덱스 스캔 | 루스 인덱스 스캔 | 달라지지 않음 |
| 힌트 없는 질의 883개 | - | 결과가 모두 같음 | 달라지지 않음 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 상관 부질의, 분석 함수, 같은 테이블의 상관 집계, `HAVING` | #5455 Case 1~4 | 통과 |
| 루스 인덱스 스캔 유지 | #5455 Case 5, 답안의 `loose index scan on prefix` | 통과 |
| `GROUP BY` 없는 집계와 `LIMIT` | #5455 Case 6 | 통과 |

develop release 에서 Case 1~4, 6 의 힌트 쪽만 틀리고 head 에서 답안과 같습니다. TC PR 본문의 주장과 일치합니다. 헤더 주석에 `;` 가 없습니다. 판정: 통과.

## TLA+ Verification

해당 없음. 바뀐 곳은 클라이언트에서 파스 트리의 표시 하나를 새 노드에 세우는 6줄이고, 스레드나 트랜잭션이 함께 쓰는 상태가 없습니다.

## Runtime Verification

- 빌드: CI run 51919466233 의 `b1008f7aa9`(PR head 와 develop `73d88e9c26` 을 합친 것)와 develop `73d88e9c26`.
- 힌트가 있는 질의와 없는 질의 883쌍(집계 12종, 선택 목록 4종, 조건 4종, 일반/내림차순/파티션 테이블, 그 밖의 19쌍). 3쌍은 두 빌드 모두 양쪽이 오류라 비교에서 뜻이 없습니다. develop release 는 383쌍이 다르고, head optdebug 는 72쌍이 다릅니다. 72쌍은 모두 `SUM (1)` 입니다. 서버-클라이언트 방식으로 돌렸고 head 에서 assert 는 없었습니다.
- 준비문(`a in (?, ?)`, `limit ?`), `CREATE TABLE ... AS SELECT`, `UPDATE` 의 부질의도 head 에서 맞습니다.
- 시험 수정: 1번과 2번을 고친 두 파일을 release `cubridsa` 에 덧대어 단독 모드로 실행. 883쌍 중 다른 쌍이 72 -> 0, 힌트 없는 결과는 대조군과 같음, 루스 플랜은 5개로 같음.
- CI: 위 run 에서 sql, sql_by_cci, medium, shell 통과. 케이스별 파일은 보관소에 없어 보지 못했습니다. CTP 는 따로 돌리지 않았습니다.
