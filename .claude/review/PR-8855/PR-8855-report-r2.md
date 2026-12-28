# PR #8855 코드 리뷰 보고서 (라운드 2)

**PR:** [CUBRID/cubrid#8855](https://github.com/CUBRID/cubrid/pull/8855)
**제목:** [CBRD-28449] Treat INT and short NUMERIC compared with FLOAT constants as inexact in equality reduction
**작성자:** HyunukLee
**HEAD SHA:** `ae6d98d4d9` (develop merge-base `9f39f237da`) / 라운드 1 `ec6a16d5fc`
**JIRA:** CBRD-28449 (Correct Error, Confirmed, 첨부 없음, 본문 12-03 갱신: Q6~Q8 추가) / 연관: CBRD-26353 (회귀 원인), CBRD-27778
**TC PR:** CUBRID/cubrid-testcases#4594 (`tc/pr-8855` `78fd24a190`) / cubrid-testcases-private-ex#5302 (빈 draft `f6b454b9f7`, develop 대비 변경 파일 0)
**리뷰 일시:** 2026-12-05
**리뷰 결정:** 엔진 PR #8855 Request changes (review 6201575950, 인라인 4809934084, jongmin-won 스레드 답글 4809934710) / TC #4594 Comment (review 6201577813) / private-ex#5302 리뷰 없음 — 2026-12-05 게시

> **TL;DR** (Blocking): 라운드 1 Blocking(FLOAT/DOUBLE 열 치환)은 고쳐졌습니다: JIRA Q6~Q8과 IN, 파생 테이블, 뷰, 조인 전파, UPDATE/DELETE가 merge-base 오답, head 정답입니다. 그런데 새 CAST 치환이 develop 최적화 둘을 끕니다. 다른 타입 상수의 FK 조인 제거(`p.a = 7.0`, `p.a = cast(7 as numeric(1,0))`)와 바인드/CAST 상수의 열 ORDER BY 생략이 빠지고, CI sql·sql_by_cci가 `cbrd_24843_2`, `cbrd_26353` 에서 NOK입니다.

## Summary

- **변경 요약**: r1의 판정 규칙(`qo_is_exact_compare_const ()`)에 더해, `qo_reduce_equality_terms ()` 가 다른 타입 리터럴을 `cast(리터럴 as 열 타입)` 으로 치환하고(접지 않고 CAST 안 리터럴을 auto-parameterize), 리터럴이 아닌 다른 타입 상수와 바인드는 치환하지 않습니다.
- **주요 이슈**: FK 조인 제거 소실(질의당 instructions:u 약 10배), 열 ORDER BY 생략 소실(jongmin-won 스레드). 둘 다 CI NOK로 드러남
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)
- `src/optimizer/rewriter/query_rewrite_term.c:2598-2614` — 부모 PK 열을 다른 타입 상수와 비교하면 FK 조인 제거가 빠짐. `qo_check_fk_ref_pk_in_child_spec ()` (FK 조인 제거에서 부모 상수와 자식 상수를 출력 문자열로 맞춤)가 부모 `7.0` 과 head가 자식 쪽에 넣은 `cast(?:0 as integer)` 를 다르게 봄. 리터럴이 아닌 `cast(7 as numeric(1,0))` 은 `qo_can_substitute_compare_const ()` 가 치환을 막아 자식 조건이 아예 안 생김 -> 부모 테이블을 읽는 조인이 남음. 결과 행은 같음.
  ```sql
  select c.* from t_child c, t_parent p where c.p_a = p.a and c.p_b = p.b and p.a = 7.0;
  -- develop: INDEX SCAN (c.fk_t_child_p_a_p_b) 하나 / head: NESTED LOOPS (t_parent, t_child)
  ```
  release SA, 부모 1천 행/자식 10만 행(일치 1만), 10회 합 instructions:u(기준 `select 1` 1.311G): `7.0` develop 1.338G vs head 1.597G, CAST develop 1.340G vs head 1.577G. CI run 47051797108 `cbrd_24843_2` (case 7, TC 머리말에 [o]) NOK. 단, CAST를 벗겨 맞추면 `p.a = 7.5` 가 틀려지므로(자식이 `cast(7.5 as int)` = 8), 값이 보존되는 경우(7.0 -> 7)에만 유지해야 함. PR 본문 "치환·ORDER BY 생략·조인 조건 전파가 그대로 유지" 와도 다름.
- `src/optimizer/rewriter/query_rewrite_term.c:1959` (jongmin-won 스레드, 새 인라인 없음) — 다른 타입 바인드와 리터럴 아닌 상수는 치환을 막는데, 열 ORDER BY 생략이 치환이 붙이는 `PT_NAME_INFO_CONSTANT` 에만 기대서 함께 빠짐. `qo_is_exact_compare_const ()` 가 참이면 열 값은 하나라 생략해도 결과가 같음. head CS optdebug: `f = ? order by f` 에 7e0, '7' 바인드, `i = ? order by i` 에 7e0 바인드에서 `SORT (order by)` (develop은 생략). `n = cast(999999999999998 as double) order by n` (NUMERIC(15,0)) 도 같고 CI `cbrd_26353` NOK. release SA 10만 행 10회: develop 12.29G vs head 13.77G. NUMERIC(10,2) 열 = INT 바인드도 치환이 빠짐(계측 trace).

## JIRA -> Engine PR

JIRA Expected Result가 Repro 조건에서 성립하는지, 3절 "수정"의 규칙이 구현됐는지를 봄(`design.md`/`test.md` 첨부 없음).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Q1, Q2, Q4 (Sort, 16777217 먼저) | head Sort, 정답 순서 / merge-base skip ORDER BY | 충족 |
| Q3 (2행), Q5 (1행) | head 2행, 1행 / merge-base 0행, 0행 | 충족 |
| Q6, Q7, Q8 (0행) | head 0행 / merge-base 1행 (optdebug CS, release SA) | 충족 |
| 판정 규칙(식 자릿수, FLT_DIG, 상수 타입, 무타입 호스트 변수) | r1과 같은 함수, `DB_*_PRECISION` 반영, TLA+ C1~C3 통과 | 충족 |
| 다른 타입 리터럴 `cast(.. as 열 타입)` 치환, 변환 안 되는 리터럴(3e10)과 리터럴 아닌 다른 타입 상수 미치환 | smoke S2, S6, TLA+ C5', C8 | 충족 |
| "치환·ORDER BY 생략·조인 조건 전파는 그대로 유지(`f = 1000`, `d = 0.1` 포함)" | 리터럴은 유지(C12). FK 조인 제거(`p.a = 7.0`)와 바인드/CAST의 열 ORDER BY 생략은 빠짐 | 부분 (Blocking 1, 2) |
| 치환 CAST auto-parameterize, 리터럴만 다른 질의의 캐시 | 16777217 -> 16777219 -> 16777217 연속 실행 ids 1, 5, 1 (S6h), TLA+ C9 | 충족 |

연관 이슈: CBRD-26353은 Q1·Q2 회귀를 들인 커밋, CBRD-27778은 BIGINT/NUMERIC = DOUBLE 경우로 head에서 유지됨. 같은 결함을 다루는 다른 미해결 이슈 없음.

## TC PRs

시나리오는 JIRA Repro Q1~Q8, PR 본문 Remarks와 표의 경우.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| Q1~Q5 | #4594 Case 1~5 | 통과 |
| Q6, Q7 (FLOAT/DOUBLE 열 = 반올림되는 정수) | #4594 Case 11, 12 | 통과 |
| Q8, 비교 타입 유지 | #4594 Case 14 | 통과 |
| 호스트 변수(recompile 있음/없음), UPDATE/DELETE | #4594 Case 8, 9, 10, 16 | 통과 |
| 리터럴만 다른 질의의 캐시 | #4594 Case 15 | 통과 |
| 최적화 유지 가드 | #4594 Case 6, 7, 13 | 통과 (Case 7은 리터럴 아닌 상수에서 ORDER BY 유지를 답안에 굳힘 — Blocking 2가 고쳐지면 바뀜) |
| FK 조인 제거 + 다른 타입 부모 상수 | 없음. `cbrd_24843_2` 가 CI NOK | 미포함 |

- 파일 검토: `cbrd_28449` 에 `.answer`, `.answer_cci` 가 있고, r1 NIT(머리 주석 `;`)는 `/** */` 블록으로 옮기며 빠짐. `1002` 답안 6곳 중 4곳(`cast(2 as double)` 3곳, DOUBLE 열 `cast(2 as float)`)은 리터럴 아닌 상수의 ORDER BY 생략 소실을 굳힘.
- fail-before / pass-after: merge-base optdebug `cbrd_28449` NOK(답안과 204줄 다름), `1002` NOK / head CI(run 47051797108, TC `78fd24a190`) 둘 다 OK.
- private-ex#5302는 변경 없음.

판정: 시나리오는 충족하나, 같은 TC 브랜치로 CI `cbrd_26353`, `cbrd_24843_2` NOK. 엔진이 Blocking 1·2를 고치면 `cbrd_28449` Case 7과 `1002` 4곳 답안이 바뀌고, 두 NOK 케이스는 그대로 통과해야 함.

## TLA+ Verification

TLA+ 검증: 실패 — `.claude/review/PR-8855/tla/exact-compare/` (ExactCompare: 판정 함수 / ReduceSubst: 치환 결정과 그 소비자)
- 속성: C1~C3 safety (판정 함수, JIRA 수정 절, CBRD-27778, PR 표) TLC 통과, IndInv 귀납성 Apalache. C4 liveness TLC 통과. C5' safety (치환값을 열 타입·값으로 읽음; r1 C5를 치환 기준으로 다시 적음, r1 grill 결정) TLC 통과, Apalache(held). C6a safety (ORDER BY 생략은 정확할 때만) 통과. C6b safety (정확하면 열 ORDER BY 생략; PR 본문, jongmin-won, grill Q2) TLC 실패. C7 safety (develop이 지우던 FK 조인은 값이 보존되면 유지, 값이 바뀌는 cast로는 안 지움; PR 본문, cbrd_24843_2, grill Q1) TC 유지 쪽 TLC 실패, 안 지움 쪽 통과. C8 (런타임에 실패하는 cast를 넣지 않음; PR 본문) 통과. C9 (리터럴만 다른 문장의 plan 공유; PR 본문 2·3절) 통과. C11, C12 (같은 타입·정수 계열은 그대로, 다른 타입 리터럴은 치환 유지; PR 본문) 통과. TLAPS 요청 없음.
- 결함: H2 — claim-c6b 실패(`attr = smallint, vnode = param(numeric), exact, form = none, orderskip = FALSE`), 런타임 재현(바인드 7e0/'7' Sort, S5a, CI cbrd_26353). H3 — main, claim-c7, scale 실패(`attr = smallint, value numeric, vval = exact, form = cast, fkmatch = FALSE`, develop은 copy·match), 런타임 재현(S5b, S5d, CI cbrd_24843_2, instructions:u). 후보 수정 cfg `fix-keep-skip-fk` (정확하면 ORDER BY 생략, CAST over 리터럴을 리터럴처럼 치환, 값이 보존되는 cast는 값으로 FK 매칭) 통과, Apalache(fix) 통과
- mutant: 23개 모두 위반 검출 (ReduceSubst 13: merge-base, cast 없음, 정확성 검사 없음, overflow cast, 비리터럴 cast, 정수 계열 분리, rule_cast 무시, 다른 타입 리터럴 거부, CAST 접기, auto-param 표식 없음, ORDER BY 항상 생략, FK에서 cast 벗김, 정지 / ExactCompare r1의 10개) / 살아남은 mutant: 없음
- 경계: FLT_DIG 6, DBL_DIG 15, INT 10, BIGINT 19, NUMERIC 38, precision {0,1,5,6,7,10,15,16,38}, scale 0..38. IndInv 귀납성은 Apalache로 FltDig < IntDig <= DblDig < BigDig < MaxNum 전 범위. 값은 클래스(exact/rounds/overflow)로만, FK 출력 문자열은 "copy는 같고 cast는 다름"으로 모델링
- trace validation: 수용 6건(ReduceSubst lits 46, binds 20, dt 12 이벤트 / ExactCompare literals 25, binds 11, dt 3), 거부 7건(필드 하나씩 뒤집은 run). 계측 빌드 `ae6d98d4d9` optdebug CS, libcubridcs sha256 `61792e94...`. 세션 변수(`param`)는 EVALUATE_VARIABLE 식으로 와서 이벤트 없음, OOM은 주입 안 함
- 반례: C6b 첫 반례(열이 담을 수 없는 리터럴, 0행)는 가정 A5로 제외. 후보 수정 첫 판의 반례는 모델 오류(NUMERIC 열의 CAST over 리터럴 누락). trace 첫 녹화의 거부는 계측 오류(값 클래스를 NUMERIC 기본 도메인으로 계산) -> 로거 수정 후 재녹화
- `RESULT: FAILED (5)` — 실패는 H2·H3의 코드 cfg 5개뿐(ReduceSubst, claim-c6b, claim-c7, scale-allprec, apalache-indinv), 63개 통과 (run `exact-compare-20261205-165949-3769545`)

## Runtime Verification

- CI: gha-ci run 47051797108 (엔진 `ae6d98d4d9` optdebug/release 빌드 통과, TC `78fd24a190`, private-ex `f6b454b9f7`): sql 17966 중 NOK `cbrd_24843_2`, `cbrd_26353` (sql_by_cci도 같은 2건), medium 975 통과, shell 3769 중 NOK `cbrd_28270`, `cbrd_27494`. sql 2건은 최근 다른 run 40개(develop 포함)에 없음 -> 이 PR. 답안 diff: `cbrd_26353` 5줄(SORT 추가), `cbrd_24843_2` 18줄(조인 제거 소실), 결과 행 같음. shell 2건은 develop run 2개 포함 다른 run 7개(`cbrd_28270`, worker 분배 검사)·2개(`cbrd_27494`, hold_stop)에서도 실패 -> flake.
- 로컬 (CI tarball, CS 모드, 포트 1708/1709, `data_buffer_size=512M`): head `ae6d98d4d9` optdebug (libcubrid sha256 `97d6346f...`), merge-base `9f39f237da` optdebug (`83ed91cc...`).
  - JIRA Q1~Q8: merge-base 8개 모두 오답, head 8개 모두 Expected Result.
  - r1 Blocking 형태: FLOAT 열 IN, 상수 왼쪽, 파생 테이블, 뷰, 상관 부질의, 조인 전파, MONETARY 열, UPDATE/DELETE(FLOAT, DOUBLE): merge-base 오답, head 정답. FLOAT/DOUBLE 식(`f+0`)은 두 빌드 정답.
  - 리터럴 아닌 상수: `i = cast(5 as double) and i/2 = 2`, `i = cast(7 as numeric(1,0)) and i/2 = 3` merge-base 0행(오답), head 1행.
  - jongmin-won 스레드 1: `x = 5e0 and x = 6e0` merge-base는 plan 없음(상수 거짓), head는 Sequential scan. 결과 0행 같음.
  - release (SA, head `699a504c...`, merge-base `94833578...`): Q6~Q8, S2, S6 같은 판정. 측정은 Findings의 instructions:u.
  - TC: merge-base optdebug `just ctp sql` (TC `78fd24a190`, 240 케이스) NOK 2 = `cbrd_28449`, `1002`, `cbrd_26353`·`cbrd_24843_2` OK.
- 기존 결함(게시 안 함, grill Q4): NUMERIC(10,2) 열 `n = 1e20` 은 두 빌드 모두 "Cannot coerce 1e20 to type numeric" 컴파일 에러.

## Existing Comments

| 위치 | 작성자 | 내용 | 상태 |
|---|---|---|---|
| `query_rewrite_term.c:2052` | jongmin-won | 치환 CAST를 접지 않아 `x = 5e0 and x = 6e0` 전체 스캔, `x = 1000 and x > 3` 선택도 | 답변 없음, 재현됨 |
| `query_rewrite_term.c:1959` | jongmin-won | 다른 타입 바인드에서 ORDER BY 생략 소실 | 답변 없음, 재현됨(Blocking 2) |
