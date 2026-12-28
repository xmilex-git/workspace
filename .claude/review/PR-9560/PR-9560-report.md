# PR #9560 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9560](https://github.com/CUBRID/cubrid/pull/9560)
**제목:** [CBRD-29413] Give a plan every class that its separately generated parts and path expressions use
**작성자:** soheejung-cs
**HEAD SHA:** `4c5fca3e3c` (develop merge-base `4dbae440b4`)
**JIRA:** CBRD-29413 (Correct Error, Open) / 연관: 없음
**TC PR:** CUBRID/cubrid-testcases#5472 (`tc/pr-9560` `2ee498e286`) / CUBRID/cubrid-testcases-private-ex#6242 (`tc/pr-9560` `20b8ef79a9`)
**리뷰 일시:** 2026-12-28
**리뷰 결정:** 엔진 PR Approve (제안 1건) / #5472 Approve / #6242 Approve

> **TL;DR** (Non-blocking): 이슈가 적은 네 자리는 모두 고쳐졌다. `ON DUPLICATE KEY UPDATE` 에 시리얼을 직접 쓴 문장은 아직 옛 플랜을 쓴다. develop 과 같은 오류라 머지를 막지 않는다.

## Summary

- **변경 요약**: 따로 만든 XASL 과 경로 식이 쓰는 테이블을 플랜의 테이블 목록(`class_oid_list`)에 합친다
- **주요 이슈**: `on duplicate key update v = sr.next_value` 는 시리얼을 다시 만든 뒤 계속 오류 -776
- **확인 필요 사항**: 위 시리얼을 이 PR 에서 함께 다룰지

---

## Findings

### Non-blocking (should consider)
1. `src/parser/xasl_generation.c:28223` — 값이 질의일 때만 그 목록을 합치므로, 직접 쓴 시리얼은 목록에 들어가지 않는다. `insert into t values (1,1) on duplicate key update v = sr.next_value` 를 준비하고 `sr` 을 지웠다가 다시 만들면 세 번 모두 오류 -776 이고, 새 세션의 같은 문장도 -776 이다. `(select sr.next_value from db_root)`, `REPLACE`, `UPDATE`, `MERGE` 는 9000 부터 값을 받는다. develop 도 같은 오류다.

## 문제 판정

**실제 문제.** develop `6a31cab206` release 에서 이슈의 재현이 36909056 을 저장했다. debug 는 서버와 연결이 끊겼다(-111). 오류 없이 틀린 값이 저장된다.

## JIRA -> Engine PR

기준: 이슈의 자리마다 결과가 새로 컴파일한 문장과 같고, 다른 문장 꼴의 결과는 그대로다. 첨부 문서는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| `ON DUPLICATE KEY UPDATE` 의 부질의 | 10꼴(CTE, UNION, 뷰, 경로, EXISTS 포함)이 새 컴파일과 같음 | 충족 |
| `MERGE` 의 `INSERT` 쪽 부질의 | `WHERE`, 양쪽 부질의, 경로까지 같음 | 충족 |
| 값 자리의 안쪽 `INSERT` | 세 겹, 여러 행, `REPLACE` 까지 같음 | 충족 |
| 경로 식 | `SELECT` 13꼴, `UPDATE`, `DELETE`, `INSERT` 가 같음 | 충족 |
| 그 밖의 문장 꼴은 그대로 | gha-ci 전체 통과, 대조군 `UPDATE` 같음 | 충족 |

판정: 충족. 시리얼은 이슈의 "테이블"에 들지 않으므로 표 밖의 제안으로 둔다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 다른 세션이 `p` 를 `ALTER` 하는 중에, 중복이 아닌 키로 ODKU 실행 | 바로 성공 | `p` 의 잠금을 기다림(1초 제한에서 -73) | 필요. `UPDATE` 의 부질의는 develop 도 -73. PR 설명에 있음 |
| `select /*+ QUERY_CACHE */ max (r.x) from o`, `p` 를 `UPDATE` 한 뒤 | 옛 값 30 | 새 값 31 | 덤으로 고쳐짐 |
| 경로 식의 테이블을 `ALTER` 하거나 인덱스를 만듦 | 옛 플랜 유지 | 다시 컴파일 | 필요 |
| 뷰에만 권한이 있는 사용자, 일반 사용자의 `db_class` | 성공 | 같음 | 달라지지 않음 |

## TC PRs

기준: PR 검증 항목마다 TC 가 있거나 직접 실행한 근거가 있다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| ODKU 의 부질의(타입, 분할, 이름 변경, 식 안) | #6242 `odku_*` | 통과 |
| `MERGE` 의 부질의와 경로 식 | #6242 `merge_partition`, `merge_path` | 통과 |
| 안쪽 `INSERT` | #6242 `nested_insert` | 통과 |
| `joins10`, `joins12` 의 행 순서 | #5472 | 통과 |

- **#6242**: 같은 프로그램이 develop release 에서 `update_type` 만 맞고 7건이 틀린다. develop debug 는 첫 케이스에서 연결이 끊긴다. PR 빌드는 debug, release 모두 8건이 답안과 같다. 답안 18개는 `OID_LIST` 수만 하나씩 늘었고, 두 파일에서 플랜의 `Object fetch` 대상이 원래 목록에 없던 테이블임을 확인했다.
- **#5472**: 원래 질의에 `ORDER BY` 가 없어 순서를 약속하지 않는다. 새 `ORDER BY` 는 출력 열 네 개를 모두 써서 순서가 하나로 정해진다.
- **#5472 의 플랜 비용**: 플랜은 실제로 바뀐다. 옛 플랜은 객체를 하나씩 읽고 새 플랜은 해시 조인을 쓴다. 읽는 페이지는 23 에서 35 로 늘지만, 300회 실행의 중앙값은 2.58ms 와 2.68ms 로 흩어짐(p90 3.26, 3.81ms) 안이다. develop 에서 `RECOMPILE` 을 주면 같은 플랜, 같은 35페이지, 같은 순서가 나온다. 이 PR 이 플랜 선택을 바꾼 것이 아니다.

판정: 두 PR 모두 승인.

## TLA+ Verification

해당 없음. diff 는 클라이언트에서 XASL 을 만드는 `xasl_generation.c` 한 파일이다. 서버가 목록을 잠그고 플랜을 버리는 코드(`xasl_cache.c`)는 바뀌지 않는다. 새로 들어가는 잠금은 다른 문장이 쓰던 것과 같은 IS, IX 이다.

## Runtime Verification

- **CI 재사용**: gha-ci run 51613697115 (`5158c26fa0`, head 에 develop `6a31cab206` 을 합친 커밋). sql, sql_by_cci, medium, shell 모두 통과.
- **직접 비교**: 같은 CI 빌드의 debug 와 release, develop `6a31cab206` 의 release. 문장 꼴 53가지(시리얼 6가지 포함)를 준비해 두 번 실행하고, 다른 세션이 바꾼 뒤 `RECOMPILE` 결과와 비교했다. 시리얼을 뺀 결과는 PR 두 빌드가 182건 모두 같고 develop release 는 78건만 같다. 시리얼 18건은 값이 매번 커져 눈으로 판정했다. 8꼴은 두 빌드 모두 컴파일되지 않는다.
- **한계**: develop debug 는 서버가 죽어 비교를 마치지 못했다. PR debug 는 `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 로 돌렸고 서버 로그에 assert 가 없었다.
- **medium**: `mdb` 를 올리고 `_01_fixed`, `_02_xtests` 를 `joins10` 까지 차례로 실행해 플랜과 순서를 봤다.
- **PR 밖의 develop 결함**: `insert into t select ... on duplicate key update v = (select ...)` 는 debug csql 을 `pt_to_odku_info ()` 의 assert 로 죽인다. develop 과 head 가 같고 release 는 -494 다. 작성자가 컴파일되지 않는다고 적은 꼴이라 코멘트하지 않는다.
