# PR #8855 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8855](https://github.com/CUBRID/cubrid/pull/8855)
**제목:** [CBRD-28449] Treat INT and short NUMERIC compared with FLOAT constants as inexact in equality reduction
**작성자:** HyunukLee
**HEAD SHA:** `ec6a16d5fc` (develop merge-base `b1c018bbcf`)
**JIRA:** CBRD-28449 (Correct Error, Confirmed, 첨부 없음) / 연관: CBRD-26353 (회귀 원인), CBRD-27778 (같은 판정 함수의 BIGINT/NUMERIC = DOUBLE 경우)
**TC PR:** CUBRID/cubrid-testcases#4594 (`tc/pr-8855` `89a547462a`) / cubrid-testcases-private-ex#5302 (빈 draft, develop 대비 변경 파일 0)
**리뷰 일시:** 2026-12-02
**리뷰 결정:** 엔진 PR #8855 Request changes / TC PR cubrid-testcases#4594 Comment / private-ex#5302 리뷰 없음 (변경 없음)

> **TL;DR** (Blocking): JIRA Q1~Q5 는 head 에서 맞습니다(merge-base 오답, head 정답, CS optdebug). 그러나 같은 함수가 FLOAT/DOUBLE 컬럼을 무조건 "정확" 으로 판정해, `f = 16777217 and f <> 16777216` 에서 컬럼이 상수 16777217 로 치환되고 틀린 행이 나옵니다. 같은 자릿수 규칙을 반대쪽 피연산자에도 적용해 이 PR 에서 고쳐야 합니다.

## Summary

- **변경 요약**: 등호 비교가 식 값을 상수 하나로 고정하는지 판정하는 함수가 INT, NUMERIC(p > 6) = FLOAT 상수(리터럴, CAST, FLOAT 바인딩)와 타입 없는 호스트 변수를 "부정확"으로 판정합니다. ORDER BY 생략(`qo_is_constant_order_expr ()`)과 컬럼 상수 치환(`qo_reduce_equality_terms ()`)이 그 판정을 따릅니다.
- **주요 이슈**: FLOAT/DOUBLE 식 = 그 타입에 다 들어가지 않는 정수 상수에서 컬럼 상수 치환으로 틀린 행 (develop 에도 있지만, 이 PR 이 판정 규칙을 일반화한 함수의 남은 절반이라 여기서 처리)
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)
- `src/optimizer/rewriter/query_rewrite_term.c:1884-1885` — 식이 FLOAT/DOUBLE 이면 `default: return true;` 로 상수를 보지 않고 "정확" 으로 판정함. FLOAT 컬럼 `f` 와 INT 상수 16777217 의 비교는 FLOAT 로 이뤄져 `f = 16777216.0` 행이 맞고, `qo_reduce_equality_terms ()` 는 다른 조건의 `f` 를 그 행의 값이 아닌 상수 16777217 로 바꿈 -> `f <> 16777216` 이 `16777217<>16777216` (참) 이 되어 이 조건을 어기는 행이 나옴. head optdebug, release 빌드 모두 1행.
  ```sql
  create table tf (id int primary key, f float); insert into tf values (1, 16777216);
  select f, id from tf where f = 16777217 and f <> 16777216;  -- 기대 0행, head 1행
  -- rewritten: where 16777217<>16777216 and tf.f= ?:0
  ```
  DOUBLE 컬럼 = 9007199254740993 (2^53+1) 도 같음. PR 이 세운 규칙("값을 구분하는 데 필요한 자릿수 <= 비교 타입이 지키는 자릿수")을 상수 쪽에도 적용해, FLOAT/DOUBLE 식은 정수, NUMERIC 상수가 FLT_DIG/DBL_DIG 안에 들어갈 때만 정확으로 판정해야 함. merge-base 도 같은 결과지만 이 PR 에서 처리하기로 함(리뷰 결정).

### Non-blocking (should consider)
- `src/optimizer/rewriter/query_rewrite_term.c:1876,1879` — 식 쪽 자릿수 `digits = 10;`, `digits = 19;` 가 숫자 그대로 들어가 있음. 같은 값이 `dbtype_def.h` 에 `DB_INTEGER_PRECISION (10)`, `DB_BIGINT_PRECISION (19)` 로 있고 `query_rewrite_select.c` 도 이 상수를 씀. 바로 아래 NUMERIC 줄은 `DB_MAX_NUMERIC_PRECISION` 을 쓰므로 세 줄을 같은 형태로 맞추면 의미가 코드에 드러남.

## JIRA -> Engine PR

JIRA Expected Result 가 JIRA Repro 조건에서 성립하고, JIRA 3절 "수정" 의 규칙이 모두 구현되었는지를 봄. JIRA 에 `design.md`/`test.md` 첨부는 없어 본문의 수정, 검증 절을 기준으로 삼음.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Q1, Q2 식 ORDER BY (기대: Sort, 16777217 먼저) | head: Sort(order by), 16777217/2, 16777217/3, 16777216/1. merge-base: skip ORDER BY, 16777216 먼저 | 충족 |
| Q3 INT 컬럼 치환 (기대 2행) | head 2행, merge-base 0행 | 충족 |
| Q4 컬럼 ORDER BY | head Sort, 정답 순서. merge-base skip ORDER BY | 충족 |
| Q5 NUMERIC(10,2) 컬럼 (기대 1행) | head 16777217.00/2, merge-base 0행 | 충족 |
| 수정 규칙: 식 자릿수 INT 10, BIGINT 19, NUMERIC precision (없으면 38) | `qo_is_exact_compare_const ()` switch | 충족 |
| 수정 규칙: FLT_DIG 이하 정확, FLOAT 부정확, DOUBLE, MONETARY, CHAR, VARCHAR 는 DBL_DIG 이하만 정확, 타입 없는 호스트 변수 부정확 | 같은 함수, TLA+ C1, C2 통과 | 충족 |
| 최적화 유지 (정수, DOUBLE, 문자열 상수, SMALLINT, NUMERIC(6,2) = FLOAT) | head, merge-base 모두 skip ORDER BY (G1 4건, U2) | 충족 |
| 같은 함수의 FLOAT/DOUBLE 식 (JIRA 밖, 리뷰 결정으로 범위 포함) | `default: return true` 그대로 | 미충족 (Blocking 1) |

연관 이슈: CBRD-26353 은 이 결함을 들여온 커밋(be0a9ab1fd)이고, CBRD-27778 은 같은 함수가 처음 다룬 BIGINT/NUMERIC = DOUBLE 경우로 head 에서도 부정확 판정이 유지됨(TLA+ mutant-bigint-15 로 확인). 같은 결함을 다루는 다른 미해결 이슈는 없음.

## TC PRs

시나리오는 JIRA Repro Q1~Q5 와 PR 본문 Remarks 의 검증 항목(FLOAT 리터럴, 상수 왼쪽, IN, GROUP BY, 파생 테이블, 뷰, 조인, 호스트 변수, UPDATE/DELETE, 최적화 유지 가드).

| 시나리오 | 근거 | 판정 |
|---|---|---|
| Q1~Q5 | #4594 `cbrd_28449.sql` (CBRD-28449 Q1~Q5 라벨) | 통과 |
| FLOAT 리터럴, 상수 왼쪽, IN, GROUP BY, 파생 테이블, 뷰, NUMERIC(10,2) 식 | #4594 같은 파일 | 통과 |
| 호스트 변수 FLOAT/정수/DOUBLE/문자열 바인딩, 바인딩 타입 바꿔 재실행 | #4594 `st`, `st2` | 통과 |
| UPDATE, DELETE | #4594 마지막 블록 | 통과 |
| 최적화 유지 가드 | #4594 "dropped" 블록 7질의 | 통과 |
| 조인 | PR 본문에만 있음, #4594 에 조인 질의 없음 | 미포함 (로컬 배터리에만 있음) |

- 파일 검토: 바뀐 케이스 1개에 `.answer`, `.answer_cci` 가 모두 있고, `1002.answer`/`.answer_cci` 는 INT 컬럼 `= cast(? as float)` 두 곳에 `temp(order by)` 가 생긴 것뿐이라 엔진 변경으로 설명됨.
- `cbrd_28449.sql:16,18` 머리 주석에 `;` 가 있음(`... expression; the ORDER BY stays`, `... stays; NUMERIC(10,2) ...`). CTP 는 `;` 로 문장을 나누므로 주석에서 빼야 함. 현재 답안은 주석 조각을 별도 결과로 찍지 않아 CI 는 통과.
- private-ex#5302 는 변경이 없어 별도 리뷰 대상 아님.

판정: 시나리오 충족. 기존 리뷰(soheejung-cs: `_13_issues/_26_2h` 이동, `/** */` 머리 블록, `evaluate 'Case N'` 라벨, 본문에 1002 변경 이유)와 Greptile(`st2` 뒤 `show trace`)이 미반영 상태.

## TLA+ Verification

TLA+ 검증: 실패 — `.claude/review/PR-8855/tla/exact-compare/` (판정 표 모델: 식 타입 × NUMERIC precision × 상수 노드 × 상수 타입 × 호스트 변수 도메인, 한 단계 `Decide`)
- 속성: C1 safety (INT/BIGINT/NUMERIC 식에 TRUE 를 주는 건 비교 타입이 식의 자릿수를 모두 지킬 때뿐; JIRA 본문, CBRD-27778, 함수 주석) TLC 통과, IndInv 귀납성 Apalache. C2 safety (PR 본문이 "기존처럼 유지" 라고 한 경우는 TRUE) TLC 통과, Apalache. C3 equivalence (merge-base 와 답이 다른 건 PR 표의 두 경우뿐) TLC 통과, Apalache. C4 liveness (판정이 끝남) TLC 통과. C5 safety (FLOAT/DOUBLE 식에 TRUE 를 주는 건 정수, NUMERIC 상수가 그 타입 자릿수 안에 들 때뿐; 리뷰 결정) TLC 실패, Apalache 실패. TLAPS 요청 없음.
- 결함: H1 — main, scale, Apalache cfg 가 C5 로 실패(`expr = float, 상수 integer`). 런타임 재현: head, merge-base optdebug SA 에서 위 SQL 1행(기대 0행). 후보 수정 cfg `fix-float-expr` 는 C1, C2(수정 반영), C5 통과
- mutant: 11개 모두 위반 검출 (head 자체가 C5 위반 포함) (merge-base 함수가 C1 위반 = JIRA 결함, FLOAT 를 DOUBLE 처럼, `FLT_DIG` 가드 제거, 도메인 조회 제거, 무타입 호스트 변수 정확, BIGINT 15자리, data_type 없는 NUMERIC 0자리, 문자열 부정확, default 부정확, 판정 정지) / 살아남은 mutant: 없음
- 경계: FLT_DIG 6, DBL_DIG 15, INT 10, BIGINT 19, NUMERIC 최대 38, precision {0,1,5,6,7,10,15,16,38}; scale precision 0..38 전부. IndInv 귀납성은 Apalache 로 FltDig < IntDig <= DblDig < BigDig < MaxNum 인 모든 정수 값. liveness 는 TLC 경계 안에서만
- trace validation: 수용 3건(SA 리터럴 14 이벤트, 바인딩 9 이벤트: 무타입 PREPARE, INTEGER, FLOAT, DOUBLE, CHAR, DATE 도메인, FLOAT/DOUBLE 식 3 이벤트: `expr=float vtype=integer res=1`), 거부 3건(답 하나씩 뒤집은 run, 뒤집은 이벤트에서 멈춤). 계측 빌드 `ec6a16d5fc` optdebug, libcubridsa sha256 `3a955587...`. NULL 바인딩은 이 함수에 오지 않아 `null` 도메인은 모델에서만 검사
- 반례: C3 가 첫 모델에서 INT 식 = DATE 도메인 호스트 변수로 위반됨. 코드대로의 동작이고(head 는 default 에서 호스트 변수를 부정확 판정, merge-base 는 INT 를 무조건 정확), 런타임에서 두 빌드 모두 `Cannot coerce` 에러로 끝나 결과 차이가 없음 -> 가정 A2(DATE 는 에러, NULL 은 0행)로 C3 에서 제외. 나머지 둘은 모델 오류(합법 입력 제약 누락, 무타입 호스트 변수 기준 자릿수)로 고침
- `RESULT: FAILED (3)` — 실패는 H1 의 코드 cfg 3개뿐, 나머지 27개 통과 (run `exact-compare-20261202-172421-945786`). C5 추가 전에는 `RESULT: OK` (27/27, run `exact-compare-20261202-171857-916254`)

## Runtime Verification

- CI: gha-ci run 46574661342 (엔진 `ec6a16d5fc` optdebug, TC `52f996ba61`): sql 17975 통과, medium 975 통과, sql_by_cci `cbrd_28181` 1건 NOK, shell `bug_xdbms_sus1468` 1건 NOK. rerun 46582789856 (TC `89a547462a`): sql 1건(`cbrd_28449` ok), sql_by_cci 369건, shell 1건 모두 통과. `1002.sql` ok (run 46574661342).
- 로컬 (CI tarball, 둘 다 optdebug, CS 모드, 포트 1708/1709, `data_buffer_size=512M`): head `ec6a16d5fc` (libcubrid sha256 `a957a0b8...`), merge-base `b1c018bbcf` (`1b13852a...`).
  - JIRA Q1~Q5: merge-base 5개 모두 오답, head 5개 모두 Expected Result. diff 47줄 전부 Q1~Q5 결과, plan.
  - plan cache: 같은 모양의 INT 리터럴 질의 뒤 FLOAT 리터럴 질의(hint 없음), 그 역순, PREPARE 한 문장에 INT -> FLOAT, FLOAT -> INT -> FLOAT 바인딩: head 모두 정답, merge-base 는 FLOAT 쪽이 오답.
  - 최적화 유지: INT = 정수, DOUBLE, 문자열 상수, NUMERIC(10,2) = DOUBLE, SMALLINT = FLOAT, PREPARE 후 INT 바인딩의 조인 치환: 두 빌드 plan, 결과 동일 (diff 0줄).
  - DATE 바인딩(`i+0 = ?`): 두 빌드 모두 `Cannot coerce value of domain "integer" to domain "date"`. NULL 바인딩: 두 빌드 plan 동일, 0행.
  - Blocking 1: `f = 16777217 and f <> 16777216`, `d = 9007199254740993 and d <> 9007199254740992` 가 head, merge-base 모두 1행(기대 0행), 치환 없는 `f <> 16777216` 은 0행. 두 빌드 출력 diff 0줄.
  - Blocking 1 release: head release tarball (libcubrid sha256 `30a69449...`, SA) 에서도 두 질의 모두 1행.
- 참고: 인덱스가 있는 컬럼의 `= cast(.. as float)` 는 head 에서 index scan 위에 Sort 가 남는데(1002 답안과 같은 모양), BIGINT = DOUBLE 도 merge-base 에서 같은 plan 이라 planner 쪽 기존 동작임.

## Existing Comments

| 위치 | 작성자 | 내용 | 상태 |
|---|---|---|---|
| testcases#4594 review | soheejung-cs | TC 위치, 머리 블록, Case 라벨, 1002 설명 | 답변 없음 |
| testcases#4594 `cbrd_28449.sql:116` | greptile | `st2` 각 EXECUTE 뒤 `show trace` | 답변 없음 |
