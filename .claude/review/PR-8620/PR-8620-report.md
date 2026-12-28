# PR #8620 코드 리뷰 보고서 (3차)

**PR:** [CUBRID/cubrid#8620](https://github.com/CUBRID/cubrid/pull/8620)
**제목:** [CBRD-28183] Group the aggregated tables below the joins when statistics show it pays (group-by placement)
**작성자:** shparkcubrid
**HEAD SHA:** `3cfeb1c1b3` (develop merge-base `3a15f089f9`)에서 리뷰. 게시 직전 작성자가 develop `f2a8d64a5f`에 리베이스해 `cd3a036535`가 됨(`git range-diff`: 12커밋 모두 `#include` 줄 문맥만 다름). 2차 리뷰는 `7db2e6901f` (`PR-8620-report-r2.md`)
**JIRA:** CBRD-28183 (Development Subject, Develop) / 연관: CBRD-28181 (#8663 머지), CBRD-28193 (NDV 곱 overflow, 별건)
**TC PR:** CUBRID/cubrid-testcases#4310 (`tc/pr-8620` `cd14273f7f`, 게시 시 develop 병합 `91fa46918d`, `cbrd_28183` 파일 변경 없음) / CUBRID/cubrid-testcases-private-ex#5000 (빈 draft `1d542333bb`, 변경 0건)
**리뷰 일시:** 2026-12-03
**리뷰 결정:** 엔진 PR #8620 Comment (리뷰 6163453820 + youngjinj의 7353 스레드 4779589674에 답글 4779714181, 1차의 Request changes 상태 유지) / 이어서 사용자 지시로 엔진 PR Approve (리뷰 6163469662, Blocking 1은 youngjinj 스레드에 열린 채) / TC PR #4310 Approve (리뷰 6163454179) / #5000 리뷰 없음. 2026-12-03 게시

> **TL;DR** (Blocking): 2차 이후 4커밋이 `reached` 스레드, 집계 뒤 conjunct를 건너뛰던 walker, 선언 순서, TC의 `sql_by_cci` 실패를 모두 고쳤고, 프로브 59개 질의의 결과가 base와 같다. 남은 것은 하나다. C와 직접 조인하지 않는 작은 테이블은 `reached`를 줄이지 못해, `dim10 -> bridge -> fact` 체인에서 fact 100만 행을 통째로 묶고 develop보다 약 180배 느리다.

## Summary

- **변경 요약**: `99f1f294cf`가 C와 등호로 조인하는 테이블마다 두 조인 컬럼의 NDV(고유값 수) 비율을 `reached`에 곱하고(`qo_gbp_join_coverage ()`), `1cdcd142f2`가 어느 쪽이든 통계가 없으면 0을 돌려주게 했다. `ac0a06f051`은 walker 세 개가 집계에서 세운 `PT_LIST_WALK`를 진입 때 되돌린다(youngjinj 보고). `3cfeb1c1b3`은 선언 순서만 바꾼다.
- **주요 이슈**: 2단 조인 체인의 성능 회귀(Blocking 1).
- **확인 필요 사항**: PR 본문과 design.md v2가 새 `reached` 규칙을 적지 않았다(Non-blocking 2). Blocking 1은 youngjinj도 같은 날 7353에 올렸다(스레드 4779589674).

---

## Findings

### Blocking (must fix)

1. **C와 직접 조인하지 않는 작은 테이블은 `reached`를 줄이지 못한다** (`src/optimizer/rewriter/query_rewrite_select.c:7353`, `:7409`). `qo_gbp_join_coverage ()`는 테이블 k와 C를 잇는 등호만 본다. C 밖 두 테이블을 잇는 등호는 건너뛴다.
   ```c
   if (ia != k || ib < 0 || !(cmask & QO_GBP_BIT (ib)))
     continue;
   ```
   `dim10`(10행)이 `bridge`(10만 행, `d_id` NDV 1만)를 거쳐 `fact`(100만 행)와 조인하면, `bridge`의 비율은 `b.id` 10만 / `f.dim_id` 10만 = 1이고, `dim10`은 C와 닿는 등호가 없어 1이다. 그래서 `reached` = 1이 되어 fact 전체를 `gbp_1`로 먼저 묶는다. 결과 행 10개는 같다.
   ```
   select d.id, sum (f.x) from dim10 d, bridge b, fact f where d.id = b.d_id and b.id = f.dim_id group by d.id order by 1;
   head 기본             Hash join(b.id=gbp_1.gbp_a_1)  4.32 / 4.32 / 4.33 s   instructions:u 63.1G (3회 합)
   head NO_PUSH_GROUP_BY Index scan(fact, i_fact_dim)   0.025 / 0.023 / 0.025 s  0.246G
   base 3a15f089f9                                       0.025 / 0.024 / 0.022 s  0.241G
   ```
   (optdebug, CS 모드) C 밖 테이블끼리의 등호에도 같은 NDV 비율(적은 쪽 / 많은 쪽)을 `reached`에 곱하면 `dim10`-`bridge`는 10 / 10000이 되어 변환하지 않는다. TPC-H Q10의 `nation`-`customer`는 25 / 25라 그대로다.

### Non-blocking (should consider)

2. **PR 본문과 design.md v2가 새 `reached` 규칙을 적지 않았다**. PR 본문 "3. 판단"과 design.md 41줄은 여전히 "C 밖 테이블들의 자기 조건 선택도 곱"이다. `99f1f294cf`의 조인 컬럼 NDV 비율, 외부 조인의 NULL 쪽 테이블 제외, `1cdcd142f2`의 "통계가 없으면 변환 안 함"이 빠져 있다.

## JIRA -> Engine PR

PR이 JIRA를 충족하려면 Acceptance Criteria가 성립하고, design.md(v2)의 변경이 모두 구현되거나 PR이 달라진 이유를 적어야 한다. design.md v2에 미정 항목은 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1: TPC-H Q13, Q10(SF1)이 힌트 없이 변환되고 결과가 같음 | PR 본문 성능 표(`7db2e6901f`), 작성자 답글: `99f1f294cf` 뒤에도 Q10, Q13 변환. TC Case 1, 5 | 충족 (TPC-H는 이 리뷰에서 다시 돌리지 않음) |
| AC2: `c_custkey = 5` 블록과 `NO_PUSH_GROUP_BY` 블록은 원래 플랜 | TC Case 3, 9 (head CTP OK) | 충족 |
| AC3: 대상, 제외 대상 모두 결과가 변환 전과 같음 | head CTP OK, 프로브 59개 질의 head/힌트/base 차이 0줄 | 충족 |
| design 1절: LIMIT, `groupby_num ()`, `ORDERBY_NUM ()` 제외, image-equal | `320ea81569`, 2차에서 확인 | 충족 |
| design 3절: `reached` 0.5 규칙 | 직접 조인은 NDV 비율로 막음. 2단 체인은 못 막음. 문서는 옛 규칙 | 부분 (Blocking 1, Non-blocking 2) |
| design 4절: location 재배치, `GBY_ORDER_FREE` | `qo_gbp_relocate_pre`, `7db2e6901f` | 충족 |

연관 이슈: CBRD-28181은 #8663으로 머지됐고 이 PR이 그 플래그를 쓴다. CBRD-28193은 develop에도 있는 추정 결함으로, 이 PR이 고치지 않는다.

판정: 부분. Blocking 1이 남아 있다.

## TC PRs

시나리오는 JIRA test.md의 T1~T8과 엔진 PR 리뷰에서 나온 회귀 케이스다. TC 파일은 Case 1~16으로 번호를 다시 매겼다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| T1~T8 (test.md) | test.md, #4310 Case 1~9 | 통과 |
| RIGHT OUTER JOIN, HAVING / C 둘 뒤의 LEFT OUTER JOIN | #4310 Case 10, 11 | 통과 |
| CAST 자리올림, MONETARY/DOUBLE/NUMERIC의 MIN/MAX / FLOAT = INTEGER | #4310 Case 12, 13 | 통과 |
| `ORDERBY_NUM ()`, 그룹 키 순 LIMIT | #4310 Case 14 | 통과 |
| null-strict가 아닌 집계 인자(`sum(1)`, jihyekim-0 요청) | #4310 Case 15 | 통과 |
| 집계 뒤 conjunct와 피연산자(youngjinj 보고) | #4310 Case 16 | 통과 |

TC 파일 검토: `cbrd_28183.sql`(198줄)과 `.answer`가 짝이 맞고, 머리 블록과 주석 줄에 `;`가 없다. 2차의 `sql_by_cci` 지적은 실수 출력을 `numeric(12,4)`, `bigint`로 CAST해 풀렸다. 지금 답지에는 DOUBLE, FLOAT 형식의 값이 없다. "develop 빌드는 플랜 줄만 달라 NOK"라는 본문 주장은 merge-base 실행에서 확인했다(다른 줄 285개 모두 플랜 줄).

판정: 승인. soheejung-cs도 `38a59e8359`에서 승인했다.

## TLA+ Verification

면제: 사용자 요청("tla 없이 리뷰")으로 Step 3d를 돌리지 않았다.

## Runtime Verification

- **CI (gha-ci run 46386397986, 엔진 `1cdcd142f2`, TC `17e77993bb`)**: `test_medium`, `test_shell` 통과. `test_sql`, `test_sql_by_cci` NOK는 둘 다 `cbrd_28215`, `cbrd_28371`뿐이고 `cbrd_28183`은 OK. 두 NOK는 2차와 같은 엔진/TC develop 시점 차이다. `ac0a06f051`, `3cfeb1c1b3`에는 CI가 돌지 않았다.
- **빌드**: head `3cfeb1c1b3` 로컬 optdebug (`just build optdebug`, libcubrid `b0c869e616f2`), base `3a15f089f9` CI optdebug tarball (libcubrid `69dd9bd08dde`, 2차와 같음).
- **CTP (TC `cd14273f7f`, `_36_guava/cbrd_28183` + `_34_fig/cbrd_24252`)**: head 35/35 OK, core 0. base 33/35, NOK `cbrd_28183`, `cbrd_24252_31`, core 0.
- **3차 프로브 17개 질의 (CS 모드)**: walker 변형 10개(youngjinj의 세 질의, HAVING의 OR, 같은 항목의 DISTINCT 집계, ORDER BY와 SELECT의 집계 뒤 C 컬럼, WHERE 서브쿼리 뒤 조건, HAVING 서브쿼리), 조인 coverage 5개(`dim10`, `dimall`, 통계 없는 `dim10ns`, 2단 체인, LEFT OUTER), 식과 BIGINT 키 조인 2개. head 기본 대 `NO_PUSH_GROUP_BY` 0줄, head 대 base 0줄. youngjinj의 세 질의는 base와 같은 0행, 1행, 10행이다. `gbp_`로 변환된 것은 `dimall`, 2단 체인, `max(t2.c4) >= 0` HAVING 3개다.
- **2차 프로브 42개 질의 재실행**: head 대 힌트 0줄, head 대 base 0줄, 변환 25개(2차와 같음).
- **메모리 점검**: head 설치 사본에 `use_system_malloc=yes`, 서버와 csql에 `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`. 3차, 2차 프로브 5개 파일과 `cbrd_28183.sql`이 모두 exit 0, 결과 차이 0줄, 서버 로그 assert/abort 0건, core 0개.
- **리베이스**: 리뷰 중 `git merge-tree origin/develop`의 충돌은 `#include` 줄 하나였고, 작성자가 `cd3a036535`로 리베이스한 뒤 `/run all`을 걸었다(결과 미확인). develop의 `b1c018bbcf`(CBRD-28205, RIGHT OUTER JOIN ON location)가 같은 파일을 고쳤다. PR은 RIGHT OUTER를 두 번째 테이블에서만 받는다. 리베이스한 트리는 이 리뷰에서 빌드하지 않았다(youngjinj이 develop `198cf45073`과 병합한 빌드에서 집계 뒤 conjunct 재현 6개를 확인).

## Existing Comments

| # | 작성자 | 위치 | 내용 | 상태 |
|---|---|---|---|---|
| 1 | jihyekim-0 | 엔진 `query_rewrite_select.c:7320` | 조건 없는 작은 테이블과 통계 없는 테이블의 `reached` | `99f1f294cf`, `1cdcd142f2`로 해결, jihyekim-0 확인. 2단 체인은 Blocking 1 |
| 2 | youngjinj | 엔진 `query_rewrite_select.c:5630` | 집계 뒤 conjunct의 하위 트리를 보지 않음 | `ac0a06f051`로 해결(3차 프로브 W1~W3 base와 같음), youngjinj 확인 |
| 5 | youngjinj | 엔진 `query_rewrite_select.c:7353` | C 밖 테이블을 거쳐 닿는 작은 테이블(Blocking 1과 같은 건) | 답변 없음. 이 리뷰의 측정과 수정 제안을 답글로 붙임 |
| 3 | xmilex-git | 엔진 `query_rewrite_select.c:5570` | 선언 순서 NIT | `3cfeb1c1b3`로 해결 |
| 4 | xmilex-git | TC `cbrd_28183.sql:63` | `sql_by_cci` 실패 | `17e77993bb` CAST로 해결 |
