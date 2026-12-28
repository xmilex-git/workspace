# PR #9170 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9170](https://github.com/CUBRID/cubrid/pull/9170)
**제목:** [CBRD-28748] Fix a host variable read where it was never published, a nested program leak, the missing worker dump under ;plan detail, and the per-statement sort of heap sectors
**작성자:** soheejung-cs
**HEAD SHA:** `db8898dff6` (develop merge-base `6ec6ac955c`)
**JIRA:** CBRD-28748 (Correct Error, Open) / 연관: CBRD-28753 (subtask)
**TC PR:** CUBRID/cubrid-testcases#4993 (`tc/pr-9170` `9127dc7c36f5`) / CUBRID/cubrid-testcases-private-ex#5740 (`tc/pr-9170` `f09fbedd4934`)
**리뷰 일시:** 2026-12-14
**리뷰 결정:** 엔진 PR #9170 Approve (Non-blocking 인라인 2건), sql TC PR #4993 Approve, shell TC PR #5740 Approve

> **TL;DR** (Non-blocking): D-1/D-2/D-4/D-6/D-17 수정과 TC PR 둘은 결함 없이 의도를 충족하지만, D-7의 힙 섹터 목록(`partsect_ftab`)은 소비자가 순서에 기대지 않아 정렬 자체가 불필요하다. PR의 회전 fast path(`scan_heap_scan_sort_sectors`)는 다른 테이블 삭제 뒤 섹터를 재사용한 힙에서 `qsort`로 폴백해 develop보다 문장당 약 +15K instructions(1,000회 2.348G -> 2.363G) 더 든다.

## Summary

- **변경 요약**: 분기 안 호스트 변수 CSE 제외(D-1), 컴파일 포기 시 중첩 프로그램 해제(D-2), 병렬 워커 `;plan detail` 플래그 전달(D-4), `page_list_keep_*` 초기화(D-6), `-Wshadow` 정리(D-17), 힙 섹터 회전 fast path 추가(D-7).
- **주요 이슈**: `scan_heap_scan_page_list`의 힙 섹터 정렬은 소비 코드 어디도 필요로 하지 않으며, `scan_heap_scan_sort_sectors`는 섹터 재사용 힙에서 `qsort`로 폴백한다. `partition.c:974, 990-992`에도 D-6과 같은 `page_list_keep_snapshot`/`_npages` 미초기화가 남아 있다.
- **확인 필요 사항**: 없음 (그릴링 완료: Finding 1·2 모두 Non-blocking 유지, 엔진 PR 및 TC PR 둘 다 Approve).

---

## Findings

### Non-blocking (should consider)

1. `src/query/scan_manager.c:5924-5973`, `src/query/scan_manager.c:6054` -- 결론: **정렬 불필요**. `scan_heap_scan_page_list` (`src/query/scan_manager.c:5997`)의 반환값 `partsect_ftab` (파일의 섹터별 할당 페이지 비트맵 배열) 소비자는 모두 선형 순회만 수행하고 순서에 기대지 않는다.
   - 호출자 4곳(`qexec_open_scan` `src/query/query_executor.c:12084`, `qexec_next_scan_block:12823`, `qexec_init_next_partition:17072`, `parallel_scan::manager::reset` `src/query/parallel/px_scan/px_scan.cpp:2146`) 아래 직렬 스캔(`scan_heap_next_listed_page` `scan_manager.c:6115-6138`, `scan_batch_next_page:10274-10302`)과 병렬 스캔(`input_handler_heap::init_on_main` `src/query/parallel/px_scan/px_scan_input_handler_heap.cpp:66-136`, `ftab_set::split` `src/storage/ftab_set.hpp:102-144`)은 이진 탐색, 병합, 중복 제거, 연속 구간 가정, 순서 assert가 없다. `heap_page_list_fix_next` (`src/storage/heap_file.c:3283-3357`)는 다음 페이지를 `pgbuf_ordered_fix` (VPID 순서 준수 페이지 핀) 하기 전에 이전 페이지를 먼저 풀고, 섹터 안 64페이지(1 MB)는 `bit64_count_trailing_zeros`로 항상 오름차순으로 걷는다.
   - `file_manager.c`는 `PART_FTAB` (부분 할당 섹터 표)과 `FULL_FTAB` (가득 찬 섹터 표)의 각 페이지 안에서 이미 `VSID` (볼륨·섹터 번호) 오름차순을 유지한다(`file_perm_expand:4733`, `file_table_add_full_sector:5130`, `file_perm_dealloc:6674`). 페이지 하나가 약 1,000~2,040섹터(1~2 GB)이고 섹터 하나 자체가 연속 1 MB(Linux 기본 `read_ahead_kb=128`의 8배, CBRD-28043 평균 I/O 255 KB의 4배)라, 정렬을 빼도 16 KB 무작위 I/O로 돌아가지 않는다.
   - PR의 회전 fast path(`scan_heap_scan_sort_sectors` `scan_manager.c:5946`)는 단조 증가 힙에서만 동작한다. 다른 테이블을 `DROP`해 앞쪽 섹터(`0|95..110`)를 재사용한 1,687섹터 힙에서 `FULL_FTAB` 2페이지가 `[0|305..1326, 0|95, 0|96, 0|1327..1975]`로 갈리면 `SCAN_VSID_GT(&sects[nsects-1], &sects[0])`에 걸려 `qsort`로 폴백하며, 1,000회 `LIMIT 1` 기준 develop `2.348G` -> PR `2.363G`(문장당 약 +15K instructions)로 늘어난다(release `SA_MODE`).
   - `file_collect_data_sectors` (`src/storage/file_manager.c:13184-13213`)에서 `FULL_FTAB`을 `PART_FTAB`보다 먼저 모으고 정렬 호출을 제거한 변형 빌드를 실측한 결과, 단조 적재 `t_small`(11섹터)·`t_big`(1,667섹터) 모두 `LIMIT 1` 첫 행이 `1`로 유지되고(단순 정렬 제거만 했을 때는 마지막 partial 섹터 `5742`·`959553`), 1,000회 `LIMIT 1` 명령어 수가 단조 `t_big` `1.824G`(develop `2.404G`, PR `1.877G`), 섹터 재사용 `t_big` `1.829G`(develop `2.348G`, PR `2.363G`)로 줄었다.

```c
/* src/query/scan_manager.c:5946-5951 */
if (SCAN_VSID_GT (&sects[nsects - 1].vsid, &sects[0].vsid))
  {
    /* the two runs interleave */
    qsort (sects, nsects, sizeof (FILE_PARTIAL_SECTOR), disk_compare_vsids);
    return;
  }
```

2. `src/query/stream_to_xasl.c:6255-6257` -- D-6과 같은 미초기화가 `pruningset_to_spec_list` (`src/query/partition.c:974, 990-992`)에 남아 있다. `malloc`으로 할당한 `PARTITION_SPEC_TYPE`의 `page_list_keep_snapshot`과 `page_list_keep_npages`를 초기화하지 않아, 빈 파티션(`HFID_IS_NULL`)처럼 `page_list == NULL`인 경로에서 `scan_heap_scan_set_page_list` (`src/query/scan_manager.c:6086-6087`)가 미초기화 `spec->curent->page_list_keep_snapshot`을 `hsidp->page_list_build`로 복사한다(`sector_order == false` 단락 평가로 분기·크래시·결과 변화 없음, `MALLOC_PERTURB_=165` 및 `valgrind --track-origins=yes` 확인).

## JIRA -> Engine PR

CBRD-28748에는 `design.md`/`test.md` 첨부가 없어 본문 표(D-1~D-7, D-17)와 작성자 결과 댓글(4781017)을 기준으로 판정했다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| D-1 (분기 안 호스트 변수 CSE 오답) | `expr_compile.c:6386` 수정, sql TC 추가 및 fail-before/pass-after 확인 | 충족 |
| D-2 (컴파일 포기 시 nested_prog 누수) | `expr_compile.c:7075`에서 `expr_build_rewind`와 동일하게 해제 | 충족 |
| D-3 (이미지 판독 검사 빈 곳) | 이 코드가 쓴 이미지에서 발생 불가 근거 기록 후 무변경 종결 | 충족 |
| D-4 (병렬 워커 `;plan detail` 누락) | `px_scan_task.cpp:104, 574` 전달/해제, shell TC 추가 및 fail-before/pass-after 확인 | 충족 |
| D-5 (RTF 키 벡터 SCALAR 여부) | 열 벡터 전용 근거 기록 후 결함 아님 종결 | 충족 |
| D-6 (`page_list_keep_hfid` 미초기화) | `stream_to_xasl.c:6255-6257` 초기화(`partition.c:990` 미포함 -> Finding 2) | 충족 |
| D-7 (문장마다 힙 섹터 `qsort` 비효율) | `scan_manager.c:5924-5973` 회전 fast path 추가; 섹터 재사용 힙에서 `qsort` 폴백 -> Finding 1 | 부분 |
| D-17 (`-Wshadow` 3건 정리) | `expr_compile.c:2198, 5303`, `fetch_arith_ops.c:4854` 정리 | 충족 |

연관 이슈 `CBRD-28753`은 성능 항목(D-8~D-16) 전용 sub-task로 이 PR 범위 밖이다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| D-1: `YEAR`/`HOUR` `CAST (? AS ...)` 분배 OR, 리터럴 대조, 재실행, 혼합 행 | `CUBRID/cubrid-testcases#4993` `cbrd_28748.sql` (Case 1~6) | 충족 |
| D-2: 컴파일 포기 시 중첩 프로그램 누수 | 누수는 CTP TC 대상 외, PR 본문 valgrind 3,546B -> 0 기록 | 충족 |
| D-4: `;plan detail` 직렬 대조, `parallel(4)` 워커 확인, `[px worker]` 덤프 | `CUBRID/cubrid-testcases-private-ex#5740` `cbrd_28748.sh` (Case 1~3) | 충족 |
| D-6 / D-7 / D-17 | 동작/결과 불변(정리·초기화·성능)으로 TC 불필요 | 충족 |

- `CUBRID/cubrid-testcases#4993`: `.sql` 주석에 `;` 없음, `.answer` 일치, merge-base `dev-dbg` NOK -> PR CI `sql`(optdebug)·`sql_by_cci`(release) 모두 OK(`.answer_cci` 불필요).
- `CUBRID/cubrid-testcases-private-ex#5740`: Case 1(직렬 대조)·Case 2(`parallel workers` 양성 대조) 포함, 정리 깔끔, merge-base `dev-dbg` Case 3 NOK -> PR CI `shell` shard 18(optdebug, 9.68s) OK.
- 판정: TC PR 둘 다 충족 (Approve).

## TLA+ Verification

- **판정**: 해당 없음. `px_scan_task.cpp:104, 574`는 요청 스레드의 불변 플래그 `trace_plan_detail`을 기존 `on_trace`와 같이 워커 스레드 엔트리에 복사/초기화할 뿐 공유 가변 상태·락·래치·순서를 바꾸지 않는다(`add_expr_compile_dump`의 `m_stats_mutex` 무변경). `scan_heap_scan_sort_sectors`는 워커 기동 전 리더 단독의 `page_list_keep` 배열만 다룬다.

## Runtime Verification

- **재사용한 CI 증거** (gha-ci run `48874412817`, PR head `db8898dff6`, `tc/pr-9170` sql `9127dc7c36f5` / shell `f09fbedd4934`):
  - `sql` (optdebug): 18,054/18,054 PASS (`cbrd_28748.sql` 38ms OK); `medium` (optdebug): 975/975 PASS.
  - `sql_by_cci` (release): `cbrd_28748.sql` 33ms OK; 57건 NOK은 PR #9108 run `49183902963` 실패 목록과 100% 일치하는 기존 환경/i18n 실패.
  - `shell` (optdebug): shard 18 `cbrd_28748.sh` 9.68s OK; shard 24 `cbrd_27287.sh` 1건 NOK은 본 PR 변경 파일과 무관한 타이밍 케이스.
- **로컬 fail-before 확인** (`dev-dbg` CI optdebug `6ec6ac955c`, `libcubrid.so` `04a4a92ae454...`, `PR=9170` 컨테이너 CTP):
  - `sql` `_13_issues/_26_2h/cases/cbrd_28748.sql` NOK (0/1); `shell` `_06_issues/_26_2h/cbrd_28748` Case 1·2 OK, Case 3 NOK (0/1).
- **로컬 정렬 제거 / `FULL_FTAB` 선행 변형 실측** (동일 GCC 8.3.1 el6 툴체인; `nosort-dbg` `114d8c4b4e4f...`, `nosort-rel` `e830a0f53875...`, `ff-dbg` `e0a95ae16ed6...`, `ff-rel` `e3e92087580e...`):
  - CS `optdebug` 비교: assert·크래시·누수 0건, 직렬·`PARALLEL(4)`(`parallel workers: 4` 확인)·상관 `EXISTS`·NL 조인 집계 100% 일치. `LIMIT 1` 첫 행은 단순 정렬 제거(`nosort-dbg`)에서 `5742`/`119790`/`959553`/`1710`, `FULL_FTAB` 선행 변형(`ff-dbg`)에서 `t_small`/`t_big`/`t_part` 모두 `1`.
  - `nosort-dbg` 컨테이너 CTP `medium`: **975/975 PASSED** (0 fail, 0 core).
  - Finding 2 재현(`pr-dbg`, 빈 파티션 `t_ep` 조회): `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 및 `valgrind --track-origins=yes` 모두 결과 일치·크래시 0건·분기 미발생.
  - Release `SA_MODE` `perf stat -e instructions:u` (1,000문장, 2회 평균; `perf-node0/1` 미운영 시간대라 개발 호스트 직렬 `instructions:u` 측정):
    - 단조 `monodb` `t_small` (11섹터) `LIMIT 1`: `dev-rel` 1.632G / `pr-rel` 1.635G / `ff-rel` 1.627G (모두 첫 행 `1`)
    - 단조 `monodb` `t_big` (1,667섹터) `LIMIT 1`: `dev-rel` 2.404G / `pr-rel` 1.877G (-527K/stmt) / `ff-rel` **1.824G** (-580K/stmt, 첫 행 `1`)
    - 단조 `monodb` `t_big` `EXISTS`: `dev-rel` 2.510G / `pr-rel` 1.976G / `ff-rel` **1.931G**
    - 상관 부질의 20문장 x 1,000회 재오픈 (`t_big`): `dev-rel` 1.625G / `pr-rel` 1.604G (문장당 1회 캐시 확인)
    - 섹터 재사용 `benchdb` `t_big` (1,687섹터, `DROP t_med` 후 6,000행 `INSERT`) `LIMIT 1`: `dev-rel` 2.348G / `pr-rel` **2.363G** (+15K/stmt, `msort_with_tmp` 17.36% 폴백) / `nosort-rel` 1.822G / `ff-rel` **1.829G** (-534K/stmt vs PR, 첫 행 `1`)
    - 섹터 재사용 `benchdb` `t_big` `EXISTS`: `dev-rel` 2.449G / `pr-rel` **2.474G** (+25K/stmt) / `nosort-rel` 1.927G / `ff-rel` **1.932G** (-542K/stmt vs PR)
