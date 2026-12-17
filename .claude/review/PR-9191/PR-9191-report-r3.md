# PR #9191 코드 리뷰 보고서 (3차, TC 증분)

**PR:** [CUBRID/cubrid#9191](https://github.com/CUBRID/cubrid/pull/9191)
**제목:** [CBRD-28839] Evaluate the correlated subqueries of the SELECT list after ORDER BY ... LIMIT
**작성자:** shparkcubrid
**HEAD SHA:** `7f6e99a405` (2차와 같음, 엔진 새 커밋 없음)
**JIRA:** CBRD-28839 (Improve Function/Performance, Develop, 담당 shpark) / 연관: CBRD-24046, CBRD-28847
**TC PR:** CUBRID/cubrid-testcases#5015 (`tc/pr-9191` `7598099b40`, 2차 `4d6d48581` 위 1 커밋) / CUBRID/cubrid-testcases-private-ex#5765 (draft, 변경 파일 0)
**리뷰 일시:** 2026-12-17
**리뷰 결정:** TC #5015 APPROVE 6385975238 (7598099b40). 엔진 #9191 은 2차 APPROVE 6385477969 유지, TC-EX #5765 리뷰 없음. 리뷰 세션 판단(P41)

> **TL;DR** (Non-blocking): 7598099b40 은 2차에서 요청한 수정과 같다. Case 17 앞에서 Case 16 의 인덱스를 지우고 답지에 `0` 블록 하나를 더했다. 그 결과 Case 17 은 결함이 있는 f29cb75024 에서 실패하고 엔진 head 에서 통과한다.

## Summary

- **변경 요약**: `cases/cbrd_28839.sql` 에 주석 1 줄 + `drop index i28839_a_v on t28839_a;` + 빈 줄, 답지에 `0` 블록 1 개.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## develop 대비 달라지는 것

없음. 이번 라운드는 TC 파일만 바꾸고 엔진 head 는 `7f6e99a405` 그대로다(2차 표 유지).

## TC PRs

기준: 2차 Blocking 1 이 요청한 수정과 같은지, 고친 결함을 다시 잡는지.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| Case 1-16 | head 병합 빌드 CTP PASS(7598099b40) | 충족 |
| 블록이 상관 부질의이고 미룬 항목만 바깥 컬럼을 읽음(결과 캐시) | Case 17 첫 문장. f29cb75024 FAIL(id 2, 3, 5 = 197, 197, 195, 답지 297, 297, null), head PASS | 충족 |
| 같은 형태에서 부질의가 블록을 읽어 항목을 미룸 | Case 17 셋째 문장. 인덱스가 없어 정렬 뒤 평가(2차 probe: head 6 회, develop 60 회) | 충족 |

파일 검토: 2차 제안(4d6d48581 218 행 앞 `drop index` + 답지 477 행 뒤 `0` 블록)을 적용한 파일과 비교하면 주석과 빈 줄을 뺀 sql 문장 차이 0 줄, 답지 바이트 차이 0. 작성자는 `drop index` 를 Case 17 주석 블록 앞에 두고 주석 1 줄을 달았다. 새 주석에 `;` 없음. 답지는 정수만 출력해 `.answer_cci` 가 필요 없다. 판정: #5015 Approve, #5765 변경 없음.

## TLA+ Verification

해당 없음. 이번 라운드는 TC 파일만 바꾼다(2차와 같이 엔진 변경도 여러 스레드가 함께 쓰는 상태를 바꾸지 않는다).

## Runtime Verification

- 빌드(gha-ci optdebug "debug" tarball, 2차와 같은 지문): head 병합 `b067b26d38` = 7f6e99a405 + develop c05ce4c (run 49977345011, libcubrid `532dd8adf1b85ed2`), `f29cb75024` (run 49202785138, `52601610aed8f2a9`).
- 게시 근거: 2차 adhoc 트리(같은 문장 순서, 같은 답지)로 돌린 CTP. head PASS, f29cb75024 FAIL(차이 6 줄). 7598099b40 과의 동일성은 `r3-evidence/r2fix-vs-7598099.sql.diff`(주석과 `drop index` 위치만 다름).
- 게시 뒤 CTP: `TC_REF=pull/5015/head just ctp sql _36_guava/cbrd_28839`, provenance `testcases=cubrid-testcases@pull/5015/head(7598099b4083)`. head PASSED 1/1, f29cb75024 FAILED 1/1. f29 의 `.result` 와 답지 차이 6 줄은 Case 17 첫 문장 id 2, 3, 5 행뿐이다(`r3-evidence/ctp-f29.result.diff`). 두 실행 모두 core 0.
