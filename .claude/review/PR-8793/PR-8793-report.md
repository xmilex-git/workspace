# PR #8793 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8793](https://github.com/CUBRID/cubrid/pull/8793)
**제목:** [CBRD-28416] Destroy a worker result list that a parallel scan merge fails to chain
**작성자:** soheejung-cs
**HEAD SHA:** `49ea25ec4ed925fc18c76569adad3ab03f6fcfc6` (develop merge-base `bed13689ebde7b66c7d32a5c57c6ac5f559ced42`)
**JIRA:** CBRD-28416 (Correct Error, Confirmed) / 연관: CBRD-28502 (Relates inward, Open)
**TC PR:** [CUBRID/cubrid-testcases#4516](https://github.com/CUBRID/cubrid-testcases/pull/4516) (`tc/pr-8793` `616127f5d8`, draft, 변경 파일 0건) / [CUBRID/cubrid-testcases-private-ex#5217](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5217) (`tc/pr-8793` `dc07c5f583`, draft, 변경 파일 0건)
**리뷰 일시:** 2026-11-30
**리뷰 결정:** 엔진 PR(`CUBRID/cubrid#8793`): Comment / TC PR(`#4516`, `#5217`): 변경 없음(리뷰 불필요)

> **TL;DR** (Blocking): `merge_list_ids ()`의 연결 실패 정리 수정은 `CBRD-28416` 본문 재현(`BUILDLIST_PROC`)의 `m_qlist_count` 누수와 debug abort를 해소한다(런타임 300회 + `use_system_malloc=yes` 100회 0 abort, TLA+ `RESULT: OK`). 그러나 같은 파일 `BUILDVALUE_OPT::finalize_node ()` 3곳이 동일한 `qfile_connect_list ()` 실패 누수를 갖고 있어 PR HEAD에서 9회 만에 같은 `m_qlist_count` assert로 abort 하므로 이번 PR에서 함께 수정해야 한다. `merge_list_ids ()` 실패 후 남은 연결을 건너뛰는 보강도 Non-blocking으로 권한다.

## Summary

- **변경 요약**: 병렬 스캔 결과 병합 함수 `parallel_scan::merge_list_ids ()`에서 `qfile_connect_list ()`가 실패할 때 이어지지 못한 `QFILE_LIST_ID`(임시 리스트 파일 핸들)를 `qfile_destroy_list ()`와 `QFILE_FREE_AND_INIT_LIST_ID ()`로 즉시 정리한다.
- **주요 이슈**: 같은 파일 `BUILDVALUE_OPT::finalize_node ()` 3곳의 동일 `qfile_connect_list ()` 실패 누수(PR HEAD에서 9회 만에 같은 `m_qlist_count` assert 재현, 이번 PR에서 함께 수정 요청); `merge_list_ids ()` 실패 뒤 남은 반복에서 `qfile_connect_list ()`를 계속 호출하는 기존 구조(Non-blocking).
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)

- `src/query/parallel/px_scan/px_scan_result_handler.cpp:2386-2392`, `2451-2457`, `2520-2526` -- 같은 파일의 `BUILDVALUE_OPT::finalize_node ()`(병렬 집계 전용 결과 핸들러: `Q_DISTINCT`, `MEDIAN`/`PERCENTILE_*`, `GROUP_CONCAT(ORDER BY)`) 3곳이 `qfile_copy_list_id ()`로 `m_qlist_count`(`SERVER_MODE`(서버 프로세스 빌드 모드) 전용 원자 계수)를 1 올린 뒤 `qfile_connect_list ()`가 실패할 때 `qfile_destroy_list ()` 없이 `free_and_init (list_id_p)`만 호출하고 `cur_agg_p->list_id`도 `qfile_clear_list_id ()`로만 비워 임시 파일과 `m_qlist_count` 1을 놓지 않는다. 이 PR HEAD(`49ea25ec4e`, debug)에서 `COUNT(DISTINCT c0)` 갈래와 오버플로 갈래를 묶은 `UNION ALL`을 돌리면 9회 만에 `query_executor.c:26939`의 같은 `m_qlist_count` assert로 서버가 죽는다(release 빌드에서는 임시 파일과 `domp`가 남는다). 3곳 모두 `qfile_destroy_list (thread_p, list_id_p); QFILE_FREE_AND_INIT_LIST_ID (list_id_p);`로 이번 PR에서 함께 고쳐야 한다.
  ```cpp
  if (qfile_connect_list (thread_p, orig_agg_p->list_id, list_id_p) != NO_ERROR)
    {
      m_err_messages_p->move_top_error_message_to_this ();
      m_interrupt_p->set_code (parallel_query::interrupt::interrupt_code::ERROR_INTERRUPTED_FROM_WORKER_THREAD);
      free_and_init (list_id_p);
    }
  qfile_clear_list_id (cur_agg_p->list_id);
  ```

### Non-blocking (should consider)

- `src/query/parallel/px_scan/px_scan_result_handler.cpp:665-696` -- `merge_list_ids ()`는 루프에서 `qfile_connect_list ()`가 실패해 `error = ER_FAILED`가 된 뒤에도 남은 워커 리스트와 `dest`에 `qfile_connect_list ()` 및 `qfile_copy_list_id ()`를 계속 호출한다. 트랜잭션 인터럽트(`ER_INTERRUPTED`)가 아닌 일시적 `pgbuf_fix ()`(페이지 버퍼 핀 고정) 오류 뒤에 다음 연결이 성공하면 `src/query/list_file.c:2951`의 `ASSERT_NO_ERROR_OR_INTERRUPTED ()`가 debug 빌드에서 abort 한다(기존 루프 구조이나 이번에 실패 경로를 고치는 김에 `error != NO_ERROR`일 때 남은 리스트와 `tmp_merged_list`를 바로 파괴하도록 분기하면 불필요한 페이지 고정과 assert 위험을 함께 없앤다).
  ```cpp
  else if (qfile_connect_list (thread_p, tmp_merged_list, list_id) != NO_ERROR)
    {
      error = ER_FAILED;
      qfile_destroy_list (thread_p, list_id);
      QFILE_FREE_AND_INIT_LIST_ID (list_id);
    }
  ```

## JIRA -> Engine PR

기준: JIRA Expected Result 충족, `design.md` 변경 항목 구현, `design.md` 미정 항목 해소(`CBRD-28416`에는 `design.md`/`test.md` 첨부 없이 `setup.sql`과 `query.sql`만 존재).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: 첨부 `setup.sql`/`query.sql` 반복 시 매번 `-732` 오류로 끝나고 서버가 생존 | 본문 `BUILDLIST_PROC` 재현은 PR HEAD(`49ea25ec4e`, debug) 300회 + `use_system_malloc=yes` 100회 0 abort(merge-base `bed13689eb`는 140회 중 3회 abort). 그러나 같은 파일 `BUILDVALUE_OPT::finalize_node ()` 3곳이 동일 패턴으로 PR HEAD에서 9회 만에 같은 assert로 abort(Blocking 1건) | 부분 |
| `design.md` 변경 항목 / 미정 항목 | JIRA에 `design.md` 첨부 없음(타 팀 PR; 보고서 표에만 기록) | 해당 없음 |

연관 이슈: `CBRD-28502`(Relates inward, Open)는 취소·실행 오류가 섞인 병렬 집계(`BUILDVALUE_PROC`) 부하에서 `query_executor.c:26939` `m_qlist_count` assert(`1` 또는 `3`)로 죽는 이슈이며, 위 `BUILDVALUE_OPT::finalize_node ()` 3곳이 같은 증상의 직접 후보다.

판정: **부분** (본문 `BUILDLIST_PROC` 재현은 충족하나 같은 파일 `BUILDVALUE_OPT` 3곳 보완 필요).

## TC PRs

기준: 엔진 PR 검증 시나리오와 JIRA `test.md` 시나리오 커버 및 TC 파일 형식 확인.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| `UNION ALL` 병렬 부질의 오류(-732) 중 `merge_list_ids ()` 인터럽트 실패 | PR Remarks에 비결정적 워커 타이밍(약 1/30)으로 반복 TC를 두지 않기로 명시; `test.md` 없음 | 면제(사유 명시) |

TC 파일 검토: `CUBRID/cubrid-testcases#4516`과 `CUBRID/cubrid-testcases-private-ex#5217` 모두 변경 파일 0건인 빈 draft PR이며 별도 TC 리뷰 대상이 없다(로컬 참고: `gha-ci` `test_sql`/`test_sql_by_cci`의 `cbrd_28371.sql` NOK는 `tc/pr-8793`이 `cubrid-testcases#4535` 이전 분기여서 생긴 TC skew).

판정: **변경 없음(통과)**.

## TLA+ Verification

TLA+ 검증: 통과 -- `.claude/review/PR-8793/tla/px-scan-merge-list`
- 속성: C1(`NoListLeak`) safety TLC 통과 / IndInv 귀납성 Apalache 통과 (JIRA `CBRD-28416`, PR #8793 Purpose); C2(`NoDoubleDestroy`) safety TLC 통과 / IndInv 귀납성 Apalache 통과 (`list_file.c:2909-2928`, `file_manager.c:9822`, PR #8793 Implementation); C3(`NoSilentTruncation`) safety TLC 통과 / IndInv 귀납성 Apalache 통과 (`px_scan_result_handler.cpp:649-650`); C4(`SuccessCompleteness`) safety TLC 통과 / IndInv 귀납성 Apalache 통과 (PR #8793 Remarks); TLAPS 요청 없음
- 결함: 없음 (`merge_list_ids ()`의 `ER_INTERRUPTED` 및 `qfile_copy_list_id` OOM 범위; 비-인터럽트 일시 `pgbuf_fix` 오류의 기존 루프 지속과 `BUILDVALUE_OPT::finalize_node ()`는 범위 밖으로 `MAP.md`와 Findings에 별도 기록)
- mutant: 6개 모두 위반 검출 (`pre_fix_loop` -> `NoListLeak`, `pre_fix_dest` -> `NoListLeak`, `no_destroy_on_copy_fail` -> `NoListLeak`, `partial_chain_on_fail` -> `NoDoubleDestroy`, `no_error_on_connect_fail` -> `NoSilentTruncation`, `skip_empty_destroy` -> `SuccessCompleteness`) / 살아남은 mutant: 없음
- 경계: main `N=3, InitQlistCount=0` (`947/650` states, depth 8), scale `N=4, InitQlistCount=2` (`2317/1616` states, depth 9); IndInv 귀납성은 Apalache로 `InitQlistCount \in Nat` 전 범위(`N=3` 고정, 10s 통과)
- trace validation: 수용 2건(`OkRun` 17/14 states depth 8, `FailLoopRun` 10/9 states depth 8 -- `49ea25ec4e` 계측 optdebug 빌드 `libcubrid.so.11.5` `2d7e2454...` 실측), 거부 1건(`CorruptSwappedRun` 6/5 states depth 4)
- 반례: 없음
- 최종 결과: `RESULT: OK` (run dir `.git_ignored_dir/scratch/tla/px-scan-merge-list-20261130-174833-2469526`)

## Runtime Verification

- **CI 증거** (gha-ci run `45967126575`, engine `49ea25ec4ed925fc18c76569adad3ab03f6fcfc6`, `tc/pr-8793` `616127f5d8`):
  - `build (debug)`, `build (release)`, `test_medium`, `test_shell`, `code-style`, `cppcheck`, `license`, `memory-monitor-check`, `pr-style`: 모두 PASS.
  - `test_sql` (optdebug) 및 `test_sql_by_cci` (release): `sql/_36_guava/cbrd_28371/cases/cbrd_28371.sql` 1건 NOK. diff가 `index: i_kc_g_nm term[?]` -> `index: i_kc_g_nm term[?] (bitmap heap scan)` 플랜 문자열 차이이며, `tc/pr-8793`이 `develop`을 머지한 시각(`2026-11-27 08:37Z`)보다 4시간 뒤 `cubrid-testcases#4535`(`c0c0ab9608`, `12:37Z`)에서 answer가 갱신된 TC skew로 확인됨(이 PR 결함 아님).
- **로컬 A/B 재현** (4K 페이지 DB, `stored_procedure=no`, `data_buffer_size=512M`, `parallel_*_page_threshold=2`, JIRA `setup.sql` + `query.sql`, CS 모드; `SHOW TRACE`로 `parallel workers: 3` 확인):
  - merge-base `bed13689eb` (CI debug/optdebug tarball, `libcubrid.so` `ae1b9f79...`): 140회 중 **3회 abort**(45, 52, 140회; 모두 `query_executor.c:26939` `m_qlist_count` assert).
  - PR head `49ea25ec4e` (CI debug/optdebug tarball, `libcubrid.so` `a6e8b73f...`): 300회 **0 abort**, 300회 모두 `-732` 반환.
  - PR head `49ea25ec4e` + `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`: 100회 **0 abort**, 100회 모두 `-732` 반환, glibc 메모리 오류 없음.
- **추가 프로브 (`BUILDVALUE_OPT::finalize_node ()`)**: PR head `49ea25ec4e` (debug)에서 `SELECT COUNT(DISTINCT c0) FROM t0 ... UNION ALL ... SELECT t0.c0 FROM t0 WHERE (((((- (+ t0.c0)))<=(-1.803966667E9))) IS NULL)` 반복 시 **9회 만에** `query_executor.c:26939` `m_qlist_count` assert로 서버 abort 확인.
