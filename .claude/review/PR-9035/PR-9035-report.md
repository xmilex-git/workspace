# PR #9035 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9035](https://github.com/CUBRID/cubrid/pull/9035)
**제목:** [CBRD-28685] A SEMI JOIN with a correlated derived table as its inner side fails an assertion in qmgr_get_page_type ()
**작성자:** Hamkua
**HEAD SHA:** `48196ccc559aceeec705eb8378c27c2639da8c22` (develop merge-base `e0cedd82439bd5b3306e6258112fc742dbe5fd8c`)
**JIRA:** CBRD-28685 (Correct Error, Develop) / 연관: CBRD-27967 (힙 스캔), CBRD-28627 (인덱스 스캔) - 같은 자리의 다른 스캔 종류, 이 PR 범위 밖
**TC PR:** CUBRID/cubrid-testcases#4835 (`tc/pr-9035` `405fff2cd8`) / CUBRID/cubrid-testcases-private-ex#5565 (빈 draft, 변경 파일 0개)
**리뷰 일시:** 2026-12-14
**리뷰 결정:** 엔진 #9035 Approve, TC #4835 Approve, private-ex #5565 리뷰 없음 (변경 없음). 오케스트레이션 작업 세션의 판단으로 게시 (P41)

> **TL;DR** (Non-blocking): `scan_handle_single_scan ()` 이 S_END 를 돌려줄 때 리스트 스캔이 쥔 페이지도 놓게 한 한 분기 변경이다. 수정 전 optdebug 빌드에서 TC 네 케이스와 JIRA Repro 가 각각 assert 로 죽고, head 빌드에서는 모두 기대값이 나온다. 발견 사항 없음.

## Summary

- **변경 요약**: SEMI/ANTI JOIN 안쪽(`QPROC_SINGLE_INNER`, 짝 하나만 읽는 스캔)이 상관 파생 테이블의 리스트 스캔일 때, S_END 에서 `qfile_end_scan_fix ()` 로 현재 페이지를 놓는다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: JIRA Repro SEMI JOIN `COUNT(*)` = 100, assert 없음 | head optdebug CTP 에서 100 (ANTI 로 바꾼 질의는 0), core 없음. merge-base 는 `qmgr_get_page_type` assert | 충족 |
| 원인 분석: S_END 에서 리스트 스캔이 페이지를 놓지 않음 | `scan_manager.c` `scan_handle_single_scan ()` S_END 분기에 `S_LIST_SCAN` + `curr_pgptr != NULL` 일 때 `qfile_end_scan_fix ()` 추가 | 충족 |
| design.md / test.md | 첨부 없음 (JIRA 첨부 0개). 다른 팀 PR 이라 게시하지 않음 (P19) | 해당 없음 |

검토한 경로: 자연 종료한 리스트 스캔은 `qfile_scan_next ()` / `qfile_scan_prev ()` 가 끝에서 페이지를 이미 놓으므로(`keep_page_on_finish` 는 SCAN_ID 가 아닌 `interm_scan_id` 에만 켜짐) 새 분기는 `lsid.position == S_ON` 인 `QPROC_SINGLE_INNER`, `QPROC_SINGLE_OUTER`, `scan_immediately_stop` 에서만 페이지를 놓는다. 세 경우 모두 S_END 뒤 `single_fetched` / `scan_immediately_stop` 이 다음 호출을 막고, `scan_reset_scan_block ()` 이 리스트 스캔을 닫고 다시 열어 `S_BEFORE` 로 되돌린다. `scan_prev_scan ()` 은 호출자가 없어 backward 리스트 스캔은 이 분기에 오지 않는다. `qexec_intprt_fnc ()` 가 `qexec_clear_all_lists ()` 를 부르는 곳은 안쪽 루프가 S_END 로 끝난 뒤이고, LIMIT/`XASL_NEED_SINGLE_TUPLE_SCAN`/group by skip 의 조기 return 은 그 해제를 건너뛰므로 PR 설명과 맞다.

판정: 충족

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| SEMI JOIN, dt 결과가 membuf 안 | #4835 Case 1. merge-base 에서 `qmgr_get_page_type` assert | 통과 |
| ANTI JOIN, dt 결과가 membuf 안 | #4835 Case 2. merge-base 단독 실행에서 `qmgr_get_page_type` assert | 통과 |
| SEMI JOIN, 짝이 디스크 임시 페이지 | #4835 Case 3. merge-base 단독 실행에서 `pgbuf_dealloc_temp_page` assert | 통과 |
| ANTI JOIN, 짝이 디스크 임시 페이지 | #4835 Case 4. merge-base 단독 실행에서 `pgbuf_dealloc_temp_page` assert | 통과 |

파일 검토: case 와 answer 가 짝이 맞고(7개 준비 문장 + 4 케이스 + DROP), `/** */` 헤더에 `;` 없음. `--` 줄 주석의 `;` 는 answer 의 준비 문장 블록 수가 맞아 CTP 분리에 영향 없음. 출력에 DOUBLE/FLOAT 이 없어 `.answer_cci` 불필요(gha-ci sql_by_cci 실패 목록에 없음). PR 본문의 NOK/OK 주장이 아래 실행과 일치. private-ex #5565 는 변경 0개라 리뷰 없음.

판정: 통과

## TLA+ Verification

해당 없음. diff 는 한 스레드가 자기 질의의 임시 리스트 파일 페이지를 언제 unfix 하는지만 바꾼다. 상관 파생 테이블의 리스트 파일은 그 질의를 실행하는 스레드만 만들고 읽고 지우며(px 워커는 자기 XASL clone 의 리스트를 따로 가짐), 래치/락/공유 상태의 순서는 바뀌지 않는다 (P39).

## Runtime Verification

- CI 재사용: gha-ci run 49208998201, 엔진 `48196ccc5` debug(optdebug), `tc/pr-9035` `405fff2cd8`. sql `cbrd_28685.sql: ok`. sql 실패 4개(`_36_guava/cbrd_26006_float_numeric`)와 sql_by_cci 실패 61개는 develop run 49127598463 실패 목록과 비교해 이 PR 고유 실패 없음(차집합 4개 = float_numeric, 이후 TC #5037 로 답 수정). shell 2개는 다른 PR 에서도 실패.
- 로컬 `just ctp sql` (cubridci 컨테이너, 각 실행 새 서버), 빌드: merge-base `e0cedd824` optdebug CI tarball (libcubrid sha256 `c5e56df4...`), head `48196ccc5` optdebug CI tarball (`e5888407...`):
  - `_13_issues/_26_2h/cases/cbrd_28685.sql` (`PR=9035`, `405fff2cd8`): merge-base core, `query_manager.c:225 qmgr_get_page_type` assert / head PASSED, core 0.
  - Case 3 만 (adhoc): merge-base `page_buffer.c:2832 pgbuf_dealloc_temp_page` assert / head 기대 행 `1 1`, `3 3`, core 0.
  - Case 2 만, Case 4 만 (adhoc, merge-base): 각각 `qmgr_get_page_type`, `pgbuf_dealloc_temp_page` assert.
  - JIRA Repro (100/1000/1000 행, SEMI + ANTI, adhoc): merge-base core / head `100`, `0`, core 0.
