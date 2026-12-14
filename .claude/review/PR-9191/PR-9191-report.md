# PR #9191 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9191](https://github.com/CUBRID/cubrid/pull/9191)
**제목:** [CBRD-28839] Evaluate the correlated subqueries of the SELECT list after ORDER BY ... LIMIT
**작성자:** shparkcubrid
**HEAD SHA:** `f29cb75024` (develop merge-base `d0cfb4d37e`)
**JIRA:** CBRD-28839 (Improve Function/Performance, Analysis, 담당 park se hun) / 연관: CBRD-24046(부질의 결과 캐시), CBRD-28847(윈도 함수 필터 형태, 분리)
**TC PR:** CUBRID/cubrid-testcases#5015 (`tc/pr-9191` `bef81d7b32`) / CUBRID/cubrid-testcases-private-ex#5765 (draft, 변경 파일 0)
**리뷰 일시:** 2026-12-14
**리뷰 결정:** 엔진 #9191 APPROVE 6328423749 (NIT inline 4911275473), TC #5015 APPROVE 6328424064, TC-EX #5765 리뷰 없음(변경 없음). 리뷰 세션 판단(P41)

> **TL;DR** (Non-blocking): ORDER BY ... LIMIT 블록의 SELECT 목록 상관 부질의를 정렬 뒤 남은 행에서만 평가한다. head/base optdebug 비교 SELECT 28 개(조인 3종, 외부 조인, 중첩, 결과 캐시, 22,400 바이트 튜플)에서 결과가 같고, JIRA Q1·Q2 의 s5b 읽기가 500,000 행(부질의 10 회)으로 줄었다. 남는 것은 prototype 위치 NIT 하나다.

## Summary

- **변경 요약**: `pt_set_ordby_post_output ()` 이 출력 목록을 스캔용(`outptr_list`, 미룬 자리 NULL + 참조 열 덧붙임)과 정렬 뒤용(`ordby_post_outptr_list`)으로 나누고, `qexec_orderby_post_output ()` 이 정렬된 행을 스캔 슬롯에 다시 읽어 부질의를 평가한다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. `src/query/query_executor.c:578` - `qexec_orderby_post_output ()` 의 prototype 이 정의 순서(`qexec_precompute_output_subqueries ()` 와 `qexec_execute_mainblock_internal ()` 사이, 971-972 행 prototype) 대신 1203 행에 정의된 `qexec_add_composite_lock ()` 뒤에 있다 (Step 3b prototype order).

## JIRA -> Engine PR

기준: Expected Result 가 JIRA 재현 조건에서 성립, `design.md` 변경 구현, 미정 항목 해소.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected: Q1 부질의 10 회, s5b 50 만 행 | head optdebug CS trace: s5b `readrows: 500000`, 첫 행 1041/10006/5 | 충족 |
| Expected: Q2(CTE) 부질의 10 회 | 같은 trace `readrows: 500000` | 충족 |
| design 5.2 필드 2 개 + 직렬화 | `xasl.h`, `xts_`/`stx_` 반영 | 충족 |
| design 5.2 부질의 표시 플래그 `XASL_ORDBY_POST_EVAL` | 두지 않음. 스캔 목록에서 항목을 NULL 로 바꿔 부질의가 읽히지 않게 하고, 정렬 뒤 단계가 블록과 `scan_ptr` 들의 `dptr_list` 를 행마다 비움 | 충족(설계 대체, PR 본문에 서술) |
| design 5.3 블록·항목 조건 | 블록 조건, 정렬 키 제외, 행 번호·`pt_is_result_reuse_safe ()` 거부, 비일반 열·경로식 거부 | 충족 |
| design 5.4 정렬 뒤 단계, 정렬 생략 경로 포함 | `qexec_execute_mainblock_internal ()` 에서 ORDER BY 처리 뒤 호출, TC Case 16(skip ORDER BY) | 충족 |
| design 8 확인 항목(값 수명, 반복 실행, 결과 캐시, prepare, ORDERBY_NUM, offset) | TC Case 3/6/10/11, truncate 재사용 제외(f29cb75024), 아래 probe P11/P22 | 충족 |

linked: CBRD-24046 은 다른 기능(결과 캐시), CBRD-28847 은 분리된 윈도 함수 형태로, 이 PR 이 해결 대상으로 삼지 않는다. 판정: 충족.

## TC PRs

기준: PR 검증 목록과 JIRA `test.md`(첨부 없음)의 시나리오가 TC PR 에 있는지.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 기본, offset, CTE·파생 테이블, 숨은 정렬 열, FOR ORDERBY_NUM | #5015 Case 1, 3, 4, 5, 6 | 충족 |
| 타입별 열, NL·해시·머지 조인, 외부 조인 | Case 7, 8, 9 | 충족 |
| 파생 테이블·상관 부질의·INSERT SELECT 로 쓰이는 블록, prepare 재실행 | Case 10, 11 | 충족 |
| LIMIT 0·빈 결과, 미루지 않는 블록, 술어·중첩 부질의, GROUP BY 재작성, 정렬 생략 | Case 12, 13, 14, 15, 16 | 충족 |
| 뷰, 집합 연산, CTAS·UPDATE, 결과 캐시, PARALLEL | TC 에 없음. 리뷰 probe P15(UNION ALL), P22(QUERY_CACHE 2 회), beyondykk9 리뷰(parallel 4, 상관 부질의 5 회) | 부분(동작 같음 확인, 게시하지 않음 P19) |

파일 검토: 케이스 1 개와 답지 1 개, 헤더 주석에 `;` 없음, `evaluate` 라벨 16 개. 본문 주장 "수정 전 22 문장 실패"는 merge-base 실행에서 `Error:-459` 29 건(답지 7 건)으로 맞다. `sql_by_cci` 실패 목록(58 건, 54 건이 shard 06)에 cbrd_28839 없음. 판정: #5015 Approve, #5765 변경 없음.

## TLA+ Verification

해당 없음. diff 는 한 쿼리 스레드 안의 출력 목록 분리와 정렬 뒤 평가이고, 여러 스레드가 함께 쓰는 상태를 바꾸지 않는다. 병렬 판단(`px_scan_checker.cpp`, `px_query_checker.cpp`)은 새 목록도 검사 대상에 넣을 뿐이며, 정렬 뒤 단계는 스캔(병렬 포함)이 끝난 뒤 리더 스레드에서 리더의 값 슬롯만 읽는다.

## Runtime Verification

- 빌드: gha-ci 49202785138 optdebug tarball, head `f29cb75024` (libcubrid sha256 `52601610…`), merge-base `d0cfb4d37e` (`64bda9e3…`).
- TC: `just ctp sql _36_guava/cbrd_28839`, `PR=9191`(tc `bef81d7b32`). head PASSED 1/1, base FAILED 1/1(`-459` 29 건).
- Probe SA(head vs base, 같은 데이터): q/q2/q3/q4 의 SELECT 28 개와 오류 문장 1 개(단일 행 위반)의 결과가 같다. 차이는 실행 시간 줄뿐(예: 중첩 P10 5.44 초 -> 0.027 초, 문자열 P5 23.3 초 -> 0.11 초). NL 조인 안쪽 열에 상관된 형태는 부질의 readkeys 667 -> 6.
- head CS optdebug 서버(port 1710)에서 같은 파일 + TC: SA 결과와 차이 0 줄, `-459` 7 건, 서버 로그 assert·leak 없음.
- 메모리 점검: install 복사본에 `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 로 SA 와 CS 모두 실행, abort·SIGSEGV·결과 차이 없음.
- CI: test_sql·test_medium·build 2 종 pass. test_shell(1 건)·test_sql_by_cci(shard 06 몰림) 실패는 판정 근거로 쓰지 않음(P40).
