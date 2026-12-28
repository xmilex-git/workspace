# PR #8962 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8962](https://github.com/CUBRID/cubrid/pull/8962)
**제목:** [CBRD-28639] End the scans below a parallel scan that the leader started before marking them ended
**작성자:** soheejung-cs
**HEAD SHA:** `eb17bc1560` (develop merge-base `a8998548a1`; head = merge-base + PR patch 3 files +19/-4)
**JIRA:** CBRD-28639 (Correct Error, Confirmed, 담당 soheejung, 첨부 없음) / 연관: 링크 없음 (본문이 SQLancer 캠페인 CBRD-27932 를 언급)
**TC PR:** CUBRID/cubrid-testcases#4740 (`tc/pr-8962` `02b0863df4`, 빈 draft, 변경 파일 0) / CUBRID/cubrid-testcases-private-ex#5469 (`a56ba7c559`, 빈 draft, 변경 파일 0)
**리뷰 일시:** 2026-12-08
**리뷰 결정:** 엔진 PR Approve (inline 없음, top-level 코멘트) / TC PR #4740, private-ex#5469 리뷰 없음 (빈 draft) — 오케스트레이터 확인 12-08

> **TL;DR** (Non-blocking): 리더가 병렬 스캔 전에 시작해 둔 안쪽 스캔을 표시 전에 끝내 힙 스캔 캐시 영역 누수를 막는 변경이 맞게 동작한다. develop(`a8998548a1`) optdebug 에서 파티션 표 자기 조인 한 문장으로 누수 abort 를 매번 재현했고, PR head 에서는 같은 문장과 병렬 조인 모양 16개가 결과 차이 0줄, abort 0건이다.

## Summary

- **변경 요약**: `apply_pre_execution_info ()` 가 사슬의 머리가 아닌 `S_STARTED` 비병렬 스캔을 `scan_end_scan ()` 으로 끝낸 뒤 `S_ENDED`/`S_AFTER` 로 표시하고, 힙 스캔 방향은 끝내기 전 값으로 되돌린다
- **주요 이슈**: 없음. JIRA 가 함께 건 `mr_setval_string ()` 자리는 PR 이 별도로 남긴다고 적었고 JIRA 본문에는 아직 그대로다
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

기준: JIRA Expected Result 가 Repro 조건에서 성립하는가. `design.md` / `test.md` 첨부가 없어 설계 변경·미정 행은 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: `heap_scancache_block_allocate ()` 자리 할당을 요청 끝까지 놓고 서버가 죽지 않음 | develop optdebug 에서 누수 abort 재현(서버 기동 5번 중 5번), head 에서 0건(Runtime Verification). 작성자 캠페인 70분 557,568 질의 0건(`596af2793`, 방향 복원 커밋 전) | 충족 |
| Expected Result: `mr_setval_string ()` 자리 | PR Remarks "이번 코어에 나오지 않았다 — 별도로 남깁니다". 재현 없음 | 부분 (이 PR 범위 밖. JIRA 본문 정리를 top-level 에서 요청할지 grill) |
| Repro 조건 "오류·중단으로 끝난 질의 뒤" | PR Remarks 가 오류와 관계없음을 밝힘. 리뷰 재현도 오류 없는 SELECT 한 문장 | 정보 (JIRA 본문이 원인 서술과 다름) |

연관 이슈: JIRA 에 링크된 이슈 없음. 같은 결함을 서술한 다른 이슈는 찾지 못했다.

## TC PRs

기준: PR 검증 항목과 JIRA `test.md` 의 시나리오가 `test.md` 또는 TC PR 에 있는가. `test.md` 없음, TC PR 두 개 모두 변경 파일 0.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 병렬 스캔 아래 안쪽 스캔 누수 abort (캠페인 / 파티션 표 자기 조인) | TC PR 에 없음, `test.md` 없음 | 미충족 (회귀 TC 없음. P19: 게시 기본값 안 함) |
| CI 에서 멈춘 질의 (`bug_bts_13148`, `_02_group_basic`, `cbrd_25447`) | develop 기존 TC. run 47843901115 에서 `bug_bts_13148` ok 2809ms, `cbrd_25447` ok 7473ms | 충족 (기존 TC) |

TC 파일 검토: 변경 파일이 없어 해당 없음. 판정: 회귀 TC 없음, 빈 TC PR 은 리뷰하지 않는다.

## TLA+ Verification

판정: 해당 없음 (동시성에 닿는 변경이 아님, P39).
- 새 `scan_end_scan ()` (`px_scan_pre_execution_info.cpp:643-650`) 은 리더 스레드가 리더 자신의 XASL 스펙 `s_id` 만 끝낸다. 워커는 자기 XASL 트리(`xcache_find_xasl_id_for_execute ()` clone 또는 `stx_map_stream_to_xasl ()` unpack, `px_scan_task.cpp:603-669`)를 돌고 리더 `s_id` 를 만지지 않는다.
- 호출 시점: MERGEABLE_LIST 는 `read ()` 가 `active_results == 0` 까지 기다린 뒤(오류면 `release_workers ()` 뒤), BUILDVALUE_OPT 는 `read ()` 가 `m_result_completed == m_parallelism` 까지 기다린 뒤.
- 끝내는 자원(힙 스캔 캐시 영역, 리더의 page fix, 인덱스 키)은 리더 것이다. 공유 자료 `m_scan_infos` 의 `m_mutex` 접근 순서는 그대로다.

## Runtime Verification

CI 재사용 (P40: 진행 중인 run 은 기다리지 않음)
- run 47843901115 (`369112c943`, PR patch 가 head 와 0줄 차이, optdebug, `tc/pr-8962` sql `bb90685191` / shell `06fc0f9836`): sql 18010 중 NOK 1 `cbrd_28239` (TC 답지, testcases#4755 로 알려진 실패), sql_by_cci 같은 1건, shell 3805 중 NOK 1 `bug_bts_14565` (CBRD-28653), medium 975 pass.
- run 48007551737 (head `eb17bc1560`): build debug/release pass, medium pass, sql/sql_by_cci/shell 진행 중.

로컬 실행 (CI tarball optdebug, CS 서버, `parallelism=4`, `parallel_scan_page_threshold=2`, `parallel_index_scan_page_threshold=2`, `data_buffer_size=512M`)
- head `eb17bc1560` libcubrid sha256 `10a22e744bc0...`, base `a8998548a1` libcubrid sha256 `783763fabfa9...`.
- fail-before / pass-after: `select /*+ ordered use_nl */ count(*), sum(x.b + y.b) from pt x, pt y where x.a = y.a` (`pt` RANGE 3 파티션 9/9990/10001행, `i_pt_a(a)`). base: 첫 실행이 `20000, 5960400` 을 돌려준 뒤 요청 끝에서 abort, `tracked res_ptr ... first_caller=heap_file.c:34478` (`heap_scancache_block_allocate ()`). 이 문장으로 서버 기동 4번 중 4번, 목록 결과 변형(derived table) 포함 5번 중 5번(`pt` 만 있는 새 DB 포함). head: 같은 문장 11번 실행(trace 4번 포함) 누수 보고 0건, SHOW TRACE `parallel workers: 4`. base 는 SELECT 요청 끝에서 죽어 SHOW TRACE 를 얻지 못했다.
- 차등 실행 16문장 (MERGEABLE_LIST / BUILDVALUE_OPT, 힙·인덱스·파티션 안쪽, 첫 파티션이 9행인 `pt`, 가운데 파티션이 10행인 `pq` 를 바깥에, semi/anti, hash join, UNION ALL, 3중 사슬): 두 빌드 모두 `parallel workers: 2..4`, 결과 차이 16문장 모두 0줄. trace 차이는 q04, q06 의 워커별 행 분포 각 2줄뿐.
- 메모리 검사: head 에 `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 로 16문장: 결과가 일반 실행과 0줄 차이, abort·SIGSEGV 0건.
- 증거: `.claude/review/PR-8962/evidence/` (summary, 누수 발췌, 스크립트, 게시 payload). 게시: review 6236438818 (APPROVED, commit eb17bc1560).
