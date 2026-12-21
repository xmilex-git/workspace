# PR #5258 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#5258](https://github.com/CUBRID/cubrid-testcases/pull/5258)
**제목:** [CBRD-27596] Extend testcase for undeclared stored functions in subqueries of a parallel heap scan: a Java function and more places in the subquery
**작성자:** ssihil
**HEAD SHA:** `de868dd04b31dcfa3fef1245b9192a47cb343f9b` (develop merge-base `2b41428ea`)
**JIRA:** CBRD-27596 (Correct Error, Resolved) / 연관: 엔진 PR CUBRID/cubrid#8136 (develop `4b7108f25`), 기존 TC PR CUBRID/cubrid-testcases#3696, #3772
**TC PR:** 이 PR 자체 (TC 단독 PR, `sql/_13_issues/_26_2h`) / CUBRID/cubrid-testcases-private-ex: 해당 없음
**리뷰 일시:** 2026-12-21
**리뷰 결정:** TC PR #5258 Approve (review 6436964260, de868dd04), 인라인 1건 Non-blocking (Case 15 라벨/주석, comment 4998625546), 본문에 Case 18 표 정정과 수정 빌드 사실

> **TL;DR** (Non-blocking): 새 Case 14~18은 수정 전 b394c89 release에서 멈추거나(Java, Case 14) 병렬로 돌고(`f_pn` 10문장), 수정 4b7108f와 최신 develop에서는 직렬이나 row by row이고 짝과 결과가 같다. 그래서 #8136이 고친 경로를 지킨다. 다만 Case 15는 CBRD-28426 뒤로 함수가 key filter에서 부질의 블록 조건(`if_pred`)으로 옮겨 갔다. 그래서 develop에서는 #8136이 더한 key filter 검사를 지나지 않는데, 라벨과 주석은 아직 key filter처럼 적는다.

## Summary

- **변경 요약**: Java 함수 `f_jq`(Case 14)와 #8136이 새로 검사하는 부질의 안 자리(Case 15~18)를 더한다. 각 `f_pn` 질의 뒤에 같은 자리의 `f_pp`(PARALLEL_ENABLE) 질의를 둔다. 기존 헤더의 `?`, Case 3/12/13 주석도 고친다. 답지 numstat `769 1`(삭제 1줄은 Case 12 라벨).
- **문제 판정**: 엔진 PR #8136의 판정을 따른다. 실제 문제다. 수정 전 b394c89 release에서 Case 14 첫 질의가 반환하지 않고, 병렬 스캔 워커가 `xs_receive_data_from_client` (timeout -1)에서 클라이언트 응답을 기다린다.
- **주요 이슈**: Case 15 라벨/주석이 develop 계획과 다르다 (Non-blocking).
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. `sql/_13_issues/_26_2h/cases/cbrd_27596.sql:240-241` (Case 15): 라벨 "function in the filter of a covering index scan"과 주석 "the function is evaluated on the keys of i_key_ab"는 함수를 커버링 인덱스 스캔의 key filter로 그린다. develop에서는 CBRD-28426(`2c48c513d8`, 2026-12-02)이 저장 함수가 든 조건(`QO_TERM_MAY_WAIT`, 평가 중 기다릴 수 있는 조건)을 key filter에서 빼고, 커버링 스캔이면 부질의 블록의 `if_pred`로 보낸다(`plan_generation.c` `is_covered_access_term`, `is_covered_if_term`).
   - 수정 전/수정 빌드의 계획: `key filter: [dba.f_pn](k.b)>?, covered: true`
   - develop 답지: `key filter: k.b is not null , covered: true`
   - 수정 전 checker의 `sibling_check (XASL_NODE *)`도 `if_pred`의 미선언 SP에 `CANNOT_PARALLEL_SCAN`을 세웠다. 수정 전 b394c89에서 같은 커버링 부질의에 블록 조건으로 가는 `f_pn (mod (t_big.a, 3)) > 0`을 두면 직렬이고, 같은 자리의 `abs (...)`는 병렬이었다. 그래서 develop에서 이 케이스는 #8136이 더한 `where_key` 검사가 빠져도 직렬로 남는다. PR 본문이 `if_pred`를 "2671과 3586 모두 직렬"이라 뺀 것과 같은 이유다.
   - CBRD-28426 뒤로 저장 함수를 key filter에 두는 SQL이 없다. 그러니 모양을 바꿀 것이 아니라, 라벨/주석/Coverage 줄을 계획대로 고치고 PR 본문의 "3586에서도 27596 검사에 닿는다"에서 Case 15를 빼면 된다.
2. PR 본문 시나리오 표 `outptr_list, during_join_pred | ... 외부 조인 ON(추정) | 1, 18`: Case 18의 `f_pn (y.b) > 2`는 안쪽 테이블 하나만 읽는 ON 조건이다. 그래서 `qo_analyze_term`이 sarg로 두고, `qo_classify_outerjoin_terms`는 LEFT OUTER의 ON sarg를 그대로 둔다.
   - develop SA `;plan detail`에서 Case 18은 `inner: iscan ... sargs: term[2]`로, Case 3 NL 질의는 `sargs: term[1]`로 찍힌다. 둘 다 `during:` 항이 없다.
   - `during_join_pred`는 `make_mergelist_proc`와 `ptqo_to_hash_probe_proc`만 채운다. 그래서 Case 18은 Case 3 NL 질의와 같은 `scan_ptr` 안 spec 조건을 지난다. 케이스 자체는 SQL 모양이 달라 남겨도 된다. 표의 그 줄만 바로잡으면 된다.

## develop 대비 달라지는 것

없음. 엔진 코드는 바뀌지 않고 TC 한 쌍(`cbrd_27596.sql`, `.answer`)만 바뀐다 (`gh pr view 5258 --json files`: 2 files).

## TC PRs

시나리오는 JIRA 본문(Repro, Additional, 수정 후 동작), 첨부 `test.md` T1~T7, #8136이 새로 검사하는 목록이다. Case 1~13은 이미 develop에 있는 TC이고, 이 PR이 더한 행만 실행으로 다시 본다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| JIRA Repro, T1~T5, T7 (부질의 select 목록/집계 인자/바깥 select 목록/두 번째 테이블/첫 테이블 WHERE) | 기존 Case 1, 2, 3, 5, 10, 13 (develop 답지 그대로, 이번 develop 실행 OK) | 충족 |
| JIRA Additional: Java 함수(`jdbc:default:connection`) | Case 14: 수정 전 첫 질의 무응답(워커 `callback_prepare` 대기, 283.7초), 수정/develop 직렬 + row by row, 결과 `8 52`, `(1,3) (2,4) (3,2)` | 충족 |
| T6 / design.md: 선언 함수는 병렬 유지 | Case 8 + Case 15~18의 `f_pp` 10문장: 수정 전/수정/develop 모두 `gather: buildvalue` | 충족 |
| #8136 `instnum_pred`, `ordbynum_pred` | Case 16: 수정 전 병렬, 수정/develop 직렬 | 충족 |
| #8136 BUILDLIST `g_agg_list`, `g_having_pred`, `g_grbynum_pred`, `g_outptr_list`, BUILDVALUE `outarith_list`, 분석 함수 인자 | Case 17 여섯 문장: 수정 전 병렬, 수정/develop 직렬 (HAVING, GROUPBY_NUM 포함) | 충족 |
| #8136 spec `where_key` | Case 15: 수정 전 병렬, 수정 직렬(둘 다 key filter에 `f_pn`). develop은 `if_pred` 경로 (Finding 1) | 부분 |
| #8136 `scan_ptr` (외부 조인 ON) | Case 18: 수정 전 병렬, 수정/develop 직렬. 목록은 Case 3과 같음 (Finding 2) | 충족 |

TC 파일 검토:
- 답지: develop optdebug `sql`, `sql_by_cci` 모두 답지와 0줄 차이. `.answer_cci` 불필요. 기존 줄 삭제는 Case 12 라벨 1줄뿐이고 PR 본문이 이유를 적었다.
- 헤더 블록에 `;`로 끝나는 줄, `--`, `'`, `?`, 제어어가 없다. Case 번호는 1~18로 이어지고, `set trace` on/off가 3/3이며 마지막은 off다. 테이블 4개와 함수 4개를 끝에서 지운다.
- Case 14 준비 호출의 주석이 맞는지 확인했다. 준비 호출을 뺀 사본에서는 Case 14 첫 `show trace`가 `TABLE SCAN (dba.t_one)`(f_jq 안쪽 질의)을 찍었다. CTP `max_plan_cache_entries=1000`에서 그 사이 컴파일은 140개 남짓이라, 준비 호출로 만든 캐시 항목이 Case 14 전에 밀려날 일도 없다.
- `SpTest8.SP3`는 `SQLException`을 잡고 0을 돌려준다. 그래서 워커에서 -1380으로 거부되면 `f_jq`가 1 대신 0이 되어 결과가 짝과 달라진다. 결과만으로도 판별력이 있다.
- PR 본문 주장과 이번 실행은 다음과 같다.
  - 수정 전 NOK(Case 15~18 병렬, Case 14 멈춤)는 이번 b394c89 release 실행과 같다.
  - 수정 직후 빌드(2677)에 대해 본문은 "HAVING/GROUPBY_NUM을 뺀 7개 직렬"이라 적었다. 이번 4b7108f 실행에서는 `f_pn` 10문장이 모두 직렬이다.
  - "3586에서도 27596 검사에 닿는다"는 Case 15에는 맞지 않는다 (Finding 1). Case 18의 `during_join_pred` 추정은 틀렸다 (Finding 2).

판정: 통과. 행마다 수정 전/수정/develop 실행 근거가 있다. 남은 지적은 라벨/주석과 PR 본문의 정확성뿐이다.

## TLA+ Verification

해당 없음. TC 단독 PR로 엔진 diff가 없다 (변경 파일 2개 모두 `sql/_13_issues/_26_2h/`).

## Runtime Verification

모든 CTP 실행은 `just ctp` 컨테이너로 돌렸다. testcases는 PR head `de868dd04` 파일을 담은 adhoc 트리(`--testcases-as-is`)이고, 고정 파라미터는 `data_buffer_size=512M parallelism=4 max_parallel_workers=100`이다.

| 빌드 | 종류 | 실행 | 결과 |
|---|---|---|---|
| develop `a06e9f5af5` (11.5.0.3621, gha-ci tarball, `libcubrid.so` sha256 `ce4843e7...`) | optdebug | `sql` head 파일 | OK 1/1, 답지 차이 0줄, core 0 |
| 같음 | optdebug | `sql_by_cci` head 파일 | OK 1/1, 답지 차이 0줄 |
| 같음 | optdebug | 준비 호출을 뺀 사본 | Case 14 첫 trace가 `TABLE SCAN (dba.t_one)`, 답지 차이 13줄 |
| 같음 (SA csql) | optdebug | Case 18 / Case 3 NL 부질의 `;plan detail` | 둘 다 안쪽 iscan `sargs:`, `during:` 없음 |
| 수정 전 `b394c89f3e` (11.5.0.2676, 로컬 release, sha256 `37e757b7...`) | release | Case 15~18만 담은 파일 | `f_pn` 10문장, `f_pp` 10문장 모두 병렬. 결과는 답지 값과 같음 |
| 같음 | release | Case 15 부질의에 블록 조건 `f_pn (mod (t_big.a, 3)) > 0` / `abs (...)` | `f_pn` 직렬, `abs` 병렬(`buildvalue`). 두 계획 모두 key filter 없음 |
| 같음 | release | Case 14만 담은 파일 | 첫 질의 무응답. hang watchdog(240초)이 워커 스택 `parallel_scan::task` -> `cubpl::executor::callback_prepare` -> `xs_receive_data_from_client` (timeout -1) 저장 |
| 수정 `4b7108f25` (11.5.0.2677, 로컬 release 증분, sha256 `7137da8c...`) | release | 위 두 파일 | `f_pn` 10문장 직렬, `f_pp` 10문장 병렬, Case 14 직렬 + row by row, 오류 0 |

- 수정 전/수정 빌드는 release라 assert는 돌지 않았다. assert는 develop optdebug 실행이 본다. 수정 전 optdebug의 assert 중단은 PR 본문(2671 debug, `-21019` + core)이 적었다.
- 실행 산출물(`.result`, 로그, 스택)은 리뷰 뒤 지웠고, 판정은 위 표에 남긴다. 이 PR에는 CI 실행이 없다 (TC 단독 PR, Greptile check만).
