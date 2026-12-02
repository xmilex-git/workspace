# PR #8630 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8630](https://github.com/CUBRID/cubrid/pull/8630)
**제목:** [CBRD-28184] Move EXPR_COMPILE to the trace's plan section, show the page batch per expression and in the default trace, and the hash merge's decision instead of its group estimate
**작성자:** soheejung-cs
**HEAD SHA:** `36546d0562` (develop merge-base `de4bb116e5`)
**JIRA:** CBRD-28184 (Improve Function/Performance, Confirmed, 첨부 없음) / 연관: CBRD-27215, CBRD-27361
**TC PR:** CUBRID/cubrid-testcases#4323 (`tc/pr-8630` `4d97f635a`, 답안 198개) / cubrid-testcases-private-ex#5012 (`825da2ee3`, 89개 + 새 `cbrd_28184`)
**리뷰 일시:** 2026-11-24
**리뷰 결정:** 세 PR 모두 게시 보류. HyunukLee 4672875270(기본 trace 의 사유 문구)에 작성자가 답한 뒤 다시 보고, NIT(`xasl.h:1171`)은 그때 함께 올림

> **TL;DR** (작성자 확인 필요): 코드 결함은 찾지 못했다. plan 블록을 통계가 워커 storage 를 풀기 전에 쓰고, 페이지 받은 워커의 식 목록이 자리를 가져가며, 세션 블록은 문장마다 갱신된다. 남은 것은 HyunukLee 가 연 설계 질문(기본 trace 에 batch 사유를 넣으면 답안 2,006줄이 batch 적용 범위에 묶임)에 작성자 답이 없다는 점이다.

## Summary

- **변경 요약**: `EXPR_COMPILE` 을 trace 의 Query Plan 절 `expression programs:` 로 옮기고, 식 줄에 batch 판단을 붙이며, 기본 trace 에도 batch 수치·사유를 찍고, GROUP BY 의 추정치 대신 hash merge 결정을 찍는다(+1270 줄 변경, 16 파일).
- **주요 이슈**: HyunukLee 코멘트 4672875270 (기본 trace 의 사유 문구) 미답
- **확인 필요 사항**: 위 설계 질문의 결론

---

## Findings

### Non-blocking (should consider)

1. `src/query/xasl.h:1171` — `groupby_stat` 의 `batch_rows` 주석 첫 줄이 두 줄을 이어 붙여 190자가 됐다. NIT 수준이고, 앞 줄에서 끊으면 된다.

## JIRA -> Engine PR

기준: JIRA Acceptance Criteria(첨부 `design.md`·`test.md` 없음).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| `;plan detail` 의 Query Plan 절에 노드별 `EXPR_COMPILE`, Trace Statistics 에는 없음 | `qdump_print_plan_detail_text ()`, TC `cbrd_28184` `_01_plan_detail_text` | 충족 |
| 식 줄에 batch 여부(직렬 batch 스캔, 인덱스·잠그는 스캔) | `qdump_print_expr_batch_text ()`, TC `_01_plan_detail_text` (heap kernel, 인덱스 스캔, FOR UPDATE) | 충족 |
| 기본 `;trace on` 에 `batch pages` / `batch skipped` (직렬·병렬) | `scan_print_stats_text ()`, `dump_batch_text ()`, TC `_02_plain_trace_text`, `_03_parallel_scan`, `_08_parallel_rowpath_last` | 충족 |
| hash GROUP BY 에 추정치 대신 고른 작업(merge, 남은 행 없음, 접힘 적음; 텍스트·JSON) | `groupby_hash_merge_skip`, TC `_04_hash_merge_decision`, `_05_trace_json` | 충족 |
| 결과는 develop 과 같음, 바뀐 답안은 trace 줄만 | HyunukLee: 결과 값 변화 없음, 재기준선은 trace·plan 문자열만 | 충족 |
| 기본 trace 의 사유 문구가 답안을 batch 적용 범위에 묶는지 | HyunukLee 4672875270, 작성자 답 없음 | 부분(설계 질문 열림) |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| plan 블록(heap kernel, 인덱스 스캔, FOR UPDATE), 기본 trace, 병렬 스캔, merge 결정 셋, JSON 키, 분할 표, 조인 식 목록 한 번, 병렬 `last:` | private-ex #5012 `shell/_40_guava/cbrd_28184` sql 8개(`_01`~`_08`) | 통과 |
| fail-before | merge-base `de4bb116e5` optdebug 에서 `cbrd_28184.sh` NOK(로컬) | 통과 |
| 바뀐 기존 답안 198 + 89 파일 | CI sql·medium·sql_by_cci·shell 통과(`cbrd_27780` 제외, 알려진 flake) | 통과 |

파일 검토: #4323 은 답안만 바꾼다(GitHub 목록은 100 파일에서 잘림). 답안의 바뀐 줄이 trace 조각뿐인지는 작성자와 HyunukLee 가 전수로 확인했고, 여기서는 다시 세지 않았다.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8630/tla/plan-detail/`
- 속성: C1 safety(plan 블록이 storage 해제 전에 읽음, PR Implementation) TLC 통과 / C2 safety(페이지 받은 워커가 있으면 그 워커의 목록, PR Remarks) TLC 통과 / C3 safety(세션 블록이 그 문장의 것, NULL 포함) TLC 통과 / C4 safety(`;plan detail` 없는 문장엔 워커 목록 없음) TLC 통과. IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: 없음
- mutant: 4개 모두 위반 검출(merge-base 첫 워커 고정, stats-first, keep-session, flag-kept) / 살아남은 mutant: 없음
- 경계: 문장 2, 워커 3; scale 3, 4. 출력 문구·JSON 키는 모델 밖(TC 답안이 본다).
- trace validation: 수용 2건(`PARALLEL(4)` detail/simple/detail + 직렬 GROUP BY 20 사건, `PARALLEL(16)` 세 번 54 사건: 페이지 없는 워커가 먼저 자리를 잡고 페이지 받은 워커가 가져감), 거부 3건. `36546d0562` + TLATRACE, optdebug, CS 서버(포트 1707, 반납).
- 반례: 없음
- `RESULT: OK` (13 cfgs, run `.git_ignored_dir/scratch/tla/plan-detail-20261124-141203-1822929`)

## Runtime Verification

- CI run 44731625929 (`36546d0562`; sql·medium·sql_by_cci `tc/pr-8630` `4d97f635a`, shell `825da2ee3`): build·sql·medium·sql_by_cci 통과, shell 실패 1건 `cbrd_27780` (알려진 간헐 실패).
- 로컬 fail-before: `just ctp shell _40_guava/cbrd_28184` (`PR=8630`), merge-base CI optdebug 타볼 NOK.
- 계측 빌드 CS 실행(30만 행): `PARALLEL(16)` 의 워커 요약 `batch pages: 0..64 (row path: 0..0)`, plan 블록 `expression programs:` 아래 `SCAN (table: dba.t)`.

## Existing Comments

| # | 코멘트 | 상태 |
|---|---|---|
| 1 | HyunukLee 4672875270 (`scan_manager.c:9928`): 기본 trace 에 사유를 넣으면 답안이 batch 적용 범위에 묶임(public 2,006줄), 사유는 plan detail 에만 두자 | 작성자 답 없음 |
| 2 | HyunukLee 4672875281 (`query_executor.c:8370`): `no rows left` 문구가 "결과 행 없음"으로 읽힘 | 작성자 답 없음 |
| 3 | HyunukLee 4672875288 (`query_dump.c:4792`): `free_and_init` | 작성자 답 없음 |
