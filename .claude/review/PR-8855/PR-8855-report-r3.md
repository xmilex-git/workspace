# PR #8855 코드 리뷰 보고서 (라운드 3)

**PR:** [CUBRID/cubrid#8855](https://github.com/CUBRID/cubrid/pull/8855)
**제목:** [CBRD-28449] Keep the comparison type when an equality with a constant fixes a numeric column or expression
**작성자:** HyunukLee
**HEAD SHA:** `1508a43ba2` (develop merge-base `03d0e4e6f7`) / 라운드 2 `ae6d98d4d9`, 이번 증분 `87caaff20e`, `1508a43ba2` (`query_rewrite_term.c` +337/-10)
**JIRA:** CBRD-28449 (Correct Error, Confirmed, 첨부 없음, 본문 12-07 갱신) / 연관: CBRD-26353 (회귀 원인), CBRD-27778
**TC PR:** CUBRID/cubrid-testcases#4594 (`tc/pr-8855` `558b313319`) / cubrid-testcases-private-ex#5302 (draft `0677d5fcfa`, develop 대비 변경 파일 0)
**리뷰 일시:** 2026-12-07
**리뷰 결정:** 엔진 PR #8855 Approve (Non-blocking 1 인라인 @ `query_rewrite_term.c:2218`) / TC #4594 Approve / private-ex#5302 리뷰 없음 — 2026-12-07 게시, CI는 리뷰 항목이 아니라 기다리지 않음 (grill 12-07: Q1 = Non-blocking 게시, Q2 MONETARY·S7d 보고서만, Q3 TLA+ 해당 없음, Q6 스레드 답글 없음)

> **TL;DR** (Non-blocking): 라운드 2 Blocking 둘이 고쳐졌습니다. 다른 타입 부모 상수의 FK 조인 제거와, 다른 타입 바인드·CAST 상수와 비교한 열의 ORDER BY 생략이 develop과 같은 plan으로 돌아왔습니다. 남은 것은 동작 변경 하나입니다. 정수 열을 다른 타입 리터럴과 비교하고 그 열의 산술이 열 타입에서 넘치면, develop은 행을 돌려주고 이 PR은 overflow 에러를 냅니다.

## Summary

- **변경 요약**: 다른 항에 넣을 수 없는 다른 타입 상수라도 비교가 정확하면 등호를 남겨 select list 열에 상수 표시를 하고(ORDER BY 생략 유지), 같은 타입 열과의 등호에는 원래 상수를 넣고(FK 조인 제거, 조인 전파 유지), 치환 뒤 상수만 남은 비교는 치환 CAST를 접게 함
- **주요 이슈**: 없음 (Non-blocking 1)
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)
- `src/optimizer/rewriter/query_rewrite_term.c:2216-2222` (`qo_let_const_cast_pred_fold ()`) — 산술·함수 안의 치환 CAST는 접지 않음 -> 정수 열을 다른 타입 리터럴과 비교하면 `i * i` 가 실행 시 열 타입(INT)으로 계산됨. develop은 NUMERIC 리터럴을 그대로 넣어 NUMERIC으로 계산했기 때문에, develop에서 행을 돌려주던 문장이 이 PR에서는 에러를 냄. PR 본문 동작 변경 표에 이 경우가 없음.
  ```sql
  -- ta.i INT, 행 (3, 2000000000)
  select id from ta where i = 2000000000.0 and i * i > 0;
  -- develop: 1행 (id 3) / 이 PR: ERROR: Overflow occurred in multiplication context
  -- i + 0 = 2000000000.0 (치환 없음): 두 빌드 모두 같은 에러 / i = 2000000000 (INT 리터럴): 두 빌드 모두 1행
  ```
  SMALLINT `s = 30000.0 and s + s > 0`, BIGINT `b = 5000000000000000000.0 and b + b > 0` 도 같음. 이 PR의 결과는 문장을 쓴 그대로의 의미(치환하지 않은 twin, `id = 3 and i * i > 0`)와 같고, develop의 1행은 이 PR이 고친 정수 나눗셈 오답(`i = 5.0 and i / 2 = 2` develop 0행)과 같은 메커니즘에서 나옴. 본문 표에 기록을 요청하고, INT 리터럴 경로(`i = 2000000000`, `i = 5`)가 두 빌드 모두 1행·정답이므로 정수 열에는 정수 값 리터럴을 넣는 안을 미측정 제안으로 붙임.

## JIRA -> Engine PR

JIRA Expected Result가 Repro 조건에서 성립하는지, 3절 "수정"의 규칙이 구현됐는지를 봄(`design.md`/`test.md` 첨부 없음).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Q1, Q2, Q4 (Sort, 16777217 먼저) | head Sort, 정답 순서 / merge-base skip ORDER BY | 충족 |
| Q3 (2행), Q5 (1행), Q6~Q8 (0행) | head 정답 / merge-base 오답 (smoke S1, CS optdebug) | 충족 |
| 판정 규칙 (`qo_is_exact_compare_const ()`) | r2와 같은 함수, 증분에서 안 바뀜 | 충족 |
| 다른 타입 리터럴 `cast(.. as 열 타입)` 치환, auto-parameterize | r2와 같음, 리터럴만 다른 문장 연속 실행 S6h, K4 정답 | 충족 |
| 다른 항에 넣을 수 없는 정확한 상수: 등호 유지, 상수 표시로 ORDER BY 생략 | 바인드 7e0·'7'·INT->NUMERIC(10,2), `cast(.. as double)`, NUMERIC(15,0) 모두 develop과 같은 plan (S4, S5a, S7i, 1002) | 충족 |
| 같은 타입 열 등호에 원래 상수: FK 조인 제거, 조인 전파 | `p.a = 7.0`, `cast(7 as numeric(1,0))`, 바인드 7.0/7e0/'7' 모두 develop과 같은 plan (S5b, S5d, S7a), `p.a = 7.5` 0행 | 충족 |
| 상수만 남은 비교 접기 (MONETARY 제외) | `x = 5e0 and x = 6e0` 스캔 없음, `x = 1000 and x > 3` 참 항 (S3a, S3b). MONETARY는 스캔 (S7t, 본문에 적힘) | 충족 |
| 본문 동작 변경 표 | 정수 열 산술 overflow 경우가 표에 없음 | 부분 (Non-blocking 1) |

연관 이슈: CBRD-26353은 Q1·Q2 회귀를 들인 커밋, CBRD-27778은 BIGINT/NUMERIC = DOUBLE 경우로 head에서 유지됨. 같은 결함을 다루는 다른 미해결 이슈 없음.

## TC PRs

시나리오는 JIRA Repro Q1~Q8, PR 본문 표와 Remarks, 라운드 2의 두 Blocking.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| Q1~Q8, 호스트 변수, UPDATE/DELETE, 캐시 | #4594 Case 1~16 (r2에서 확인, 이번 증분 Case 7 머리말만 바뀜) | 통과 |
| FK 조인 제거 + 다른 타입 부모 상수, `p.a = 7.5` | #4594 Case 17 (r2 TC 리뷰 요청 반영) | 통과 |
| 상수만 남은 비교 접기 | #4594 Case 18 | 통과 |
| 다른 타입 바인드·CAST 상수의 ORDER BY 생략 | #4594 Case 19, Case 7, `1002` 4곳 develop 답안으로 되돌림 | 통과 |
| `cbrd_24843_2`, `cbrd_26353` 답안 변경 없이 통과 | 로컬 head CTP OK | 통과 |

- 파일 검토: `cbrd_28449` 의 `.answer`, `.answer_cci` 모두 Case 17~19 포함, 머리 주석 `/** */` 블록에 `;` 없음. `1002` 는 develop 대비 INT·NUMERIC(10,4) = `cast(2 as float)` 두 문장만 다름(PR 본문과 같음).
- fail-before / pass-after (TC `558b313319`, 252 케이스): merge-base optdebug NOK `cbrd_28449` (214줄), `1002` (22줄), `cbrd_28239` / head optdebug NOK `cbrd_28239` 만. `cbrd_28239` 는 두 빌드 모두 같은 hash join plan 차이로 NOK이고 TC #4755 전까지 다른 PR에서도 나는 flake.
- private-ex#5302는 변경 없음.

판정: 시나리오 충족. `.answer_cci` 는 Case 17~19를 담고 있으나 CCI 인터페이스로는 돌리지 않음.

## TLA+ Verification

해당 없음 — 이번 증분은 `src/optimizer/rewriter/query_rewrite_term.c` 의 컴파일 단계 PT_NODE 재작성만 바꾸고, 스레드·트랜잭션이 함께 쓰는 상태(latch, lock, MVCC, px worker, 페이지 버퍼, WAL)를 건드리지 않음 (P39). 라운드 2 모델 `.claude/review/PR-8855/tla/exact-compare/` 는 다시 돌리지 않음.

## Runtime Verification

- CI: 남의 PR의 CI 통과 여부는 리뷰 항목이 아님(사용자 지시 12-07). 아래 로컬 실행만 근거.
- 로컬 (CI tarball, CS 모드, 포트 1713/1714, `data_buffer_size=512M`): head `1508a43ba2` optdebug (libcubrid sha256 `42265b66...`), merge-base `03d0e4e6f7` optdebug (`d314aeb9...`).
  - 라운드 2 smoke 41개: 결과가 다른 것은 모두 merge-base 오답, head 정답 (Q1~Q8, FLOAT/DOUBLE/MONETARY 열, 파생 테이블, 조인 전파, UPDATE/DELETE, 정수 나눗셈). FK(S5b, S5d), ORDER BY(S5a, S4 바인드 trace), 접기(S3a, S3b)는 merge-base와 plan까지 같음.
  - 새 모양 22개(S7): 18개 merge-base와 같음 (FK 바인드 7.0/7e0/'7', `p.a = 7.5`, 같은 타입 조인 전파, 파생 테이블·외부 조인·ON 절, 뷰, GROUP BY/DISTINCT 바인드, NUMERIC 같은 타입 등호, UPDATE). 다른 4개: S7r `f = 16777217 and f in (16777216, 1)` merge-base 0행 오답 / head 1행 정답, S7d BIGINT 열 = INT 열은 상수 대신 `b.j = a.i` 인덱스 조인(결과 같음, 본문의 "같은 타입 등호에만"), S7t MONETARY 모순 조건 스캔(본문에 적힘), S7k overflow (Non-blocking 1).
  - 캐시 키: 리터럴만 다른 문장을 순서를 바꿔 연속 실행(K1~K7: 세션 변수, BETWEEN, IN 목록, `<>`, OR, `unix_timestamp ()` 식). head 모두 정답. 상수만이 아닌 비교에서는 CAST가 접히지 않고 리터럴로 출력됨(K7 Query stmt).
  - release: 돌리지 않음, 실행은 optdebug만. plan이 merge-base와 같아져 성능 측정은 하지 않음.

## Existing Comments

| 위치 | 작성자 | 내용 | 상태 |
|---|---|---|---|
| `query_rewrite_term.c:2052` | jongmin-won | 상수만 남은 비교를 접지 않음 | 작성자 답변(87caaff20, 1508a43ba), head에서 develop과 같은 plan |
| `query_rewrite_term.c:1959` | jongmin-won (+ 라운드 2 답글) | 다른 타입 바인드에서 ORDER BY 생략 소실 | 작성자 답변, head에서 develop과 같은 plan |
| `query_rewrite_term.c:2598` | xmilex-git (라운드 2) | FK 조인 제거 소실 | 작성자 답변, head에서 develop과 같은 plan |
