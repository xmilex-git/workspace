# PR #9044 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9044](https://github.com/CUBRID/cubrid/pull/9044)
**제목:** [CBRD-28435] Run the object fetches of an NL anti join for the surviving outer row
**작성자:** HyunukLee
**HEAD SHA:** `63c882ad6e` (develop merge-base `4026122271`; 수정 커밋 `a0a19672dc` + develop merge)
**JIRA:** CBRD-28435 (Correct Error, Confirmed, assignee hulee) / 연관: CBRD-26872 (회귀 원인), CBRD-28450 (Relates)
**TC PR:** CUBRID/cubrid-testcases#4845 (`tc/pr-9044` `976a0f96f4`) / cubrid-testcases-private-ex#5574 (빈 draft, `a1f3bf6687`, 변경 파일 0)
**리뷰 일시:** 2026-12-10
**리뷰 결정:** 엔진 PR #9044 Approve (inline 없음) / TC #4845 Approve / private-ex #5574 리뷰 없음 (빈 draft)

> **TL;DR** (Non-blocking): 막을 결함이 없습니다. NL ANTI JOIN(바깥 행마다 inner를 다시 읽는 중첩 루프 방식의 ANTI JOIN)에서 살아남은 바깥 행에 `fptr_list`(조인 위에 붙은 경로식 Object fetch 목록)를 실행합니다. 이 변경으로 JIRA Q1~Q3와 리뷰용 probe가 모두 정답이 됩니다. 매치된 행에서 fetch를 건너뛰는 두 번째 변경도 결과를 바꾸지 않습니다.

## Summary

- **변경 요약**: `qexec_execute_sa_anti_survive ()` 가 filter 뒤 `scan_ptr` 하강 앞에서 `fptr_list` 를 실행하고, `qexec_execute_scan_row_body ()` 는 `XASL_NL_ANTIJOIN` 매치 행에서 `fptr_list` 를 건너뜀
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

JIRA에 `design.md` / `test.md` 첨부가 없어, 본문의 Expected Result와 "4. 수정" 항목을 기준으로 삼았습니다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Q1/Q2 = (1,1),(5,2) | JIRA 재현 SQL 그대로 head debug CS에서 (1,1),(5,2), base는 (1,NULL),(5,NULL) | 충족 |
| Expected Q3 = 0행 | head 0행, base 2행 | 충족 |
| 대조 질의(LEFT JOIN + IS NULL, NO_UNNEST) 불변 | base/head 모두 (1,1),(5,2) | 충족 |
| 수정 1: survive에서 `fptr_list` 실행, `fetch_res` 거짓이면 `S_END`, `S_SELECT` | `query_executor.c` 13403-13417 | 충족 |
| 수정 2: ANTI 매치 행에서 `fptr_list` 건너뜀 | `query_executor.c` 15212 | 충족 |
| 미정 항목 | 없음 | - |

- CBRD-26872는 ANTI JOIN과 NOT EXISTS unnest를 들여온 회귀 원인입니다.
- CBRD-28450은 RIGHT OUTER JOIN의 null-reject 판정 결함이라 이 PR과 다른 결함입니다. 그쪽 TC Case 27은 이 결함을 피해 select list에 `pw.a` 만 두었고, 이 PR은 그 TC를 바꾸지 않습니다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| JIRA Q1 (NOT EXISTS unnest) | #4845 Case 2 | 통과 |
| JIRA Q2 (명시 ANTI JOIN) | #4845 Case 3 | 통과 |
| JIRA Q3 (WHERE 경로 조건) | #4845 Case 4 | 통과 |
| 두 객체 컬럼, 2단 경로 | #4845 Case 5 | 통과 |
| 인덱스/파티션/클래스 계층 inner | #4845 Case 7 | 통과 |
| LEFT JOIN 뒤 ANTI, 조인 체인의 마지막 ANTI | #4845 Case 8 | 통과 |
| hash ANTI, SEMI/EXISTS 불변 | #4845 Case 9, 13 | 통과 |
| 삭제된 참조 객체 | #4845 Case 11 | 통과 |
| DELETE/UPDATE, prepare/XASL 캐시 재실행 | #4845 Case 12, 14 | 통과 |
| NL batch(6000행 인덱스 inner), memoize, 병렬 스캔 제외 | PR 본문 Remarks, 리뷰 probe B1/B3 | 통과 (TC에는 없음, 리뷰 실행으로 확인) |

- #4845: 경로식 질의마다 경로 값을 컬럼으로 펼친 `pwx` 쌍둥이 질의를 붙였습니다. 이렇게 하면 answer를 손으로 검산하지 않아도 행 단위로 맞는지 볼 수 있습니다. 모든 case에 answer가 있습니다. 헤더 주석과 `--` 주석에 `;` 가 없습니다. `--@queryplan` 결과에 `follow` 가 `nl-join (anti join)` 위에 있습니다. PR 본문의 실패 Case 목록(2~8, 10, 11, 14)은 base 재실행 결과와 같습니다.
- private-ex #5574: 변경이 없는 빈 draft입니다. 시나리오가 모두 #4845에 있으므로 따로 리뷰하지 않습니다. 머지할 때 TC Merge Gate 안내대로 닫으면 됩니다.
- 판정: #4845 Approve.

## TLA+ Verification

해당 없음. diff는 한 스레드가 행마다 도는 실행기 제어 흐름 두 곳(`qexec_execute_sa_anti_survive ()`, `qexec_execute_scan_row_body ()`)만 바꿉니다. 스레드, 트랜잭션, 워커가 함께 쓰는 상태는 건드리지 않습니다. `fptr_list` 가 있는 scan은 병렬 스캔에서 빠집니다(`px_scan_checker.cpp` 720, 1087). probe B3의 trace에서도 경로식 질의에는 `parallel workers` 줄이 없고, 쌍둥이 질의에만 있습니다.

## Runtime Verification

- 빌드: gha-ci tarball, head `63c882ad6e` debug(optdebug, libcubrid sha256 `6826bb2f...`), merge-base `4026122271` debug(`1d4f841e...`). 모든 실행은 `just ctp` 컨테이너(CS 모드, JDBC)에서 했습니다.
- TC fail-before / pass-after: head에서 `_13_issues/_26_2h` 전체(`PR=9044`, tc `976a0f96f4`)가 239/239 통과했습니다. base에서는 `cbrd_28435` 만 따로 돌렸고, Case 2~8, 10, 11, 14가 answer와 다릅니다. base에서 디렉터리 전체를 돌린 run은 다른 case에서 merge-base 빌드의 core로 중단되었습니다. 이 PR과 무관합니다.
- JIRA 재현 SQL(본문 그대로): base Q1/Q2 (1,NULL),(5,NULL), Q3 2행 / head Q1/Q2 (1,1),(5,2), Q3 0행.
- 리뷰 probe P1~P9(경로 상관 select-list 부질의, 경로 IN 부질의, 외부 경로 상관 NOT EXISTS, inner 경로 NOT EXISTS, ANTI 뒤 inner join, ANTI 두 번, NOT IN, LIMIT, CASE + OR EXISTS): head는 모두 쌍둥이와 같습니다. base는 P1, P2, P6, P8, P9가 틀립니다(diff 33줄). P3, P4, P7은 unnest되지 않아(`follow` 아래 `subqs`) base/head가 같습니다. 이것은 PR 본문의 전제와 맞습니다.
- 리뷰 probe B1~B3(바깥 200000행):
  - B1, 인덱스 inner NL ANTI: base `sum(r.b)` 293342 / 쌍둥이 293329, head 293329.
  - B2, heap inner: fetch가 조인 아래에 놓여 base/head가 같습니다.
  - B3, `parallel(4)`: head는 경로식 질의를 직렬로 돌립니다. NL batch가 실제로 켜졌는지는 trace에 나오지 않아 확인하지 못했습니다.
- CI(run 48021810905, head `63c882ad6e`, tc `976a0f96f4`): `cbrd_28435.sql` 이 sql shard 03에서 ok, sql_by_cci failed.list에는 없습니다.
- 미실행: release 빌드 실행(CI release 빌드 성공만 확인), `use_system_malloc` 메모리 체크.

## Existing Comments

| PR | 작성자 | 내용 | 처리 |
|---|---|---|---|
| #4845 `cbrd_28435.sql` | greptile-apps[bot] (P2, 비차단) | NL 경로 질의에 `use_nl` 힌트가 없어, 옵티마이저가 hash로 바꾸면 plan 줄이 달라질 수 있음 | 이미 제기된 항목이라 다시 달지 않음. head/base 모두 NL plan, CI와 로컬 239/239 통과 |
