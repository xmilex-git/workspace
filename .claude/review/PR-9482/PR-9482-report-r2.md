# PR #9482 코드 리뷰 보고서 (2차)

**PR:** [CUBRID/cubrid#9482](https://github.com/CUBRID/cubrid/pull/9482)
**제목:** [CBRD-29335] Reuse the unpacked partition expression of a partitioned table
**작성자:** soheejung-cs
**HEAD SHA:** `412505acbe` (1차 리뷰는 `819db0fec9`, develop merge-base `6249fbd06d`)
**JIRA:** CBRD-29335 (Sub-task, Open) / 연관: CBRD-29298 (상위)
**TC PR:** CUBRID/cubrid-testcases#5386 (빈 draft) / CUBRID/cubrid-testcases-private-ex#6147 (`ca02103d44`, 새 케이스 1개)
**리뷰 일시:** 2026-12-24
**리뷰 결정:** 엔진 PR Approve / #6147 Approve / #5386 은 변경이 없어 리뷰하지 않음

> **TL;DR** (Non-blocking): 새 커밋 두 개가 지난 지적 둘을 모두 고쳤다. 잠금이 없으면 식을 빌리지 않고, 보관 개수는 2,000개에서 멈춘다. 남은 것은 잠기지 않는 문장이 주석에 하나 빠진 것이다.

## Summary

- **`b51967bba2`**: 서버 전체에서 푼 분할 식을 2,000개까지만 보관한다
- **`412505acbe`**: 식을 꺼내기 전에 분할 테이블의 잠금을 확인하고, 없으면 develop 처럼 직접 푼다
- **주요 이슈**: 없음
- **확인 필요 사항**: 객체 경로 식(`SELECT h.r.x`)도 같은 경우임을 주석과 TC 에 넣을지

---

## Findings

### Non-blocking (should consider)

1. `src/query/partition.c:4377` - 주석은 잠기지 않는 테이블을 `ON DUPLICATE KEY UPDATE` 와 `MERGE` 의 `INSERT` 부질의로만 적었다. 객체 경로 식이 읽는 테이블도 잠기지 않는다.
   ```c
   /* a plan does not lock what a subquery of ON DUPLICATE KEY UPDATE or of the INSERT of a MERGE reads (it is not in
    * class_oid_list), and such a class gets its lock only when its scan is opened */
   ```
   `b51967bba` debug 서버는 `select h.r.x from h where h.id = ?` 를 되풀이하면 같은 assert 로 멈춘다. 새 head 는 정상이다. 동작 결함은 없고, 주석과 TC 범위의 문제다.

## 문제 판정

**실제 문제** (비용). 1차 리뷰와 같다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 1행 SELECT, UPDATE 비용이 준다 | 잠금 확인을 더한 뒤에도 SELECT 명령어 수가 66,939~70,555 -> 61,179~63,838. UPDATE 는 커밋 대기 때문에 값이 흔들려 판단하지 않음 | 충족 |
| 분할 정의를 바꾼 뒤 새 식을 쓴다 | 실행 사이에 ADD, COALESCE PARTITION 을 넣은 41개 문장의 결과가 develop 과 같음 | 충족 |
| 상수가 든 식도 되풀이해 맞다 | 1차 리뷰에서 확인, 그 코드는 바뀌지 않음 | 충족 |

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 푼 식의 보관 | 없음 | 서버 전체 2,000개까지 | 필요 |
| 잠금이 없는 문장 | 직접 푼다 | 같음 | - |
| 상한이 찬 뒤 자리가 빈 문장 | 직접 푼다 | 같음 | - |
| 결과, 오류 | - | 다른 줄 0 | - |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| ON DUPLICATE KEY UPDATE 부질의, JDBC 4회 | #6147 `cbrd_29335`: `b51967bba` debug 에서 `cub_server` SIGABRT, 새 head debug 에서 OK | 통과 |
| MERGE 의 INSERT 부질의, JDBC 4회 | 위와 같음 | 통과 |
| 객체 경로 식 | 없음 (Findings 1) | 제안 |

## TLA+ Verification

```
TLA+ 검증: 통과 - .claude/review/PR-9482/tla/pred-slots
- 속성: C1 한 번에 한 곳만 사용, C2 해제된 항목의 자리에 닿지 않음, C3 새 정의 사용, C4 앞 문장의 값이 없음, C5 누수 없음, C6 혼자 도는 문장은 다시 풀지 않음, C7 보관 개수가 실제와 같음
  모두 safety, TLC 통과, IndInv 귀납성 Apalache 통과, TLAPS 요청 없음 (출처: PR 설명, JIRA, 코드 주석)
- 결함: 없음. 1차 모델은 잠금을 당연한 것으로 두었다. 이번에는 잠금 없이 시작하는 문맥을 넣었다.
  잠금 확인을 빼면(mutant-no-lock, 이전 head 의 코드) C2 가 깨지고, 넣으면 모든 속성이 성립한다.
- mutant: 10개 모두 위반 검출 / 살아남은 mutant: 없음
- 경계: 문맥 3, DDL 1, 상한 3; scale DDL 3; 귀납성은 DDL 횟수와 상한 제한 없음(문맥 3, 식 5 고정)
- trace validation: 수용 2건(59, 230 사건, 잠금 없는 문맥 포함), 거부 3건. CI debug 빌드에 uprobe
- 반례: 없음
- 모델 밖: 잠금 없는 문맥이 항목의 partitions 를 읽거나 캐시를 채우는 창. develop 에도 같은 창이 있다.
RESULT: OK
```

## Runtime Verification

- 빌드: gha-ci tarball. head 는 `c82a0b588f` (`412505acb` 를 develop 에 머지), 이전 head 는 `a70cc90bc1` (`b51967bba`), base 는 develop `6249fbd06d`. 모두 debug(optdebug)와 release.
- JDBC, autocommit, 준비문 하나로 4회(`evidence/r2/L9482.java`). 새 head 는 41개 문장 모두 debug 와 release 에서 서버가 살아 있고, develop 과 다른 줄 0. 실행 사이에 다른 세션이 파티션 DDL 을 해도 다른 줄 0.
- 이전 head debug 는 38개 가운데 15개에서 멈췄다: ON DUPLICATE KEY UPDATE 10개(뷰, CTE, UNION, EXISTS, 집계, 조인, 경로 식 포함), MERGE 의 INSERT 3개, 객체 경로 SELECT 2개. UPDATE SET, DELETE, REPLACE, INSERT VALUES, 트리거, PL 함수, 중첩 INSERT, 뷰, CTE 의 SELECT 는 멈추지 않았다.
- 부하 40초(release, ON DUPLICATE KEY UPDATE 8개 세션, SELECT 4개, DDL 1개): head 565,259문장, DDL 224번, 틀린 결과 0, 오류 0.
- 보관 개수(release, 파티션 2개인 테이블 320개, 세션 1개로 한 번, 16개로 네 번 UPDATE): 서버 변수 `partition_Num_kept_preds` 가 2,000 에서 멈추고, 테이블을 모두 지우면 0.
- develop 결함(이 PR 과 무관): 플랜의 잠금 목록에 없는 테이블은 DDL 뒤에도 플랜이 남는다. `max(k)` 를 인덱스로 읽는 ON DUPLICATE KEY UPDATE 부질의가 COALESCE PARTITION 뒤 4 대신 NULL 을 준다. 작성자가 따로 다루겠다고 했다.

## Existing Comments

- 우리 질문(상한 없음): 해결. hornetmj 의 잠금 지적과 TC 요청: 해결. greptile 의 첫 지적은 철회됐지만 hornetmj 의 경우로는 맞는 지적이었다.
