# PR #9229 Review Report — CBRD-28848

- **PR**: https://github.com/CUBRID/cubrid/pull/9229 (draft, head `09b45889b0ec36081465fbb7068b01cd6aa6075b`, `+5434/-200`, 37 files)
- **JIRA**: CBRD-28848 (담당 `soheejung` — 외부 담당 이슈로 JIRA 수정 없음)
- **리뷰 결정**: `REQUEST_CHANGES` (인라인 17건: Blocking 7개 항목 10건, Non-blocking 4개 항목 7건)

> **TL;DR (Blocking)** 자체 메모리 컨텍스트 할당기와 작업 메모리 예산은 문제의식과 달리 RSS(SQLancer 10시간 뒤 glibc 아레나 1.0~1.15 GB 잔존)·OLTP(+1.05% 무변화) 개선이 없고, 크로스 스레드 `blk->owner` 역참조 UAF·GENERAL 병합 stale free 오해석·비원자 전역 발행·release `MEMCTX_ROW` 정수 오버플로·이중 집계·소형 컨테이너 `L` 오산·동시 진입 grant 폭주·`rc_track` 누락 7건의 수정이 필요하다. 할당기 본체와 작업 메모리 예산을 분리해 재설계하는 방향을 권고한다.

## Summary

- `memctx_free_checked()`/`memctx_ptr_is_live()`가 락 없이 타 스레드의 `blk->owner`를 역참조해 UAF가 발생하고, `memctx_coalesce()`의 GENERAL 병합이 stale free 시 사용자 페이로드를 블록 헤더로 해석한다.
- `memctx_Range_start/end`, `memctx_Backend.state`, `memctx_Server_limit_auto`, `static int stat`에 비원자 데이터 레이스가 있고, release `MEMCTX_ROW` 빠른 경로에 `size_t` 오버플로 검사가 빠졌다.
- `memoize`·`subquery_cache`가 `S`에 이중 집계되며 `sq_cache_initialize()`는 `grant == 0`이어도 테이블과 컨텍스트를 생성한다.
- 자동 한도 `L = MAX(base/2, 1 GB)`와 루트 cgroup 조회가 소형 컨테이너 안전망을 무력화하고, 동시 진입 미예약 grant 폭주·FCFS 기아·외부 정렬(`sort_buffer_size`) 누락이 겹친다.
- `db_private_move_from_context()`가 `rc_track`을 무시해 debug 빌드 리소스 트래커 누수 assert를 유발한다.
- 64 KiB 고정 슬롯·8,184 B 절벽·빈 `"scan"` 컨텍스트·`pending` 64 MiB `S` 누락 및 O(N^2) flush·`eval_data_filter` 250줄 화이트리스트 등 단편화와 유지보수 부채가 크다.

## Findings

### Blocking (must fix)

1. `src/base/memory_context.h:517`, `src/base/memory_context.c:1773, 1808` — `memctx_free_checked()`와 `memctx_ptr_is_live()`가 락 없이 타 스레드의 `blk->owner`(`MEMCTX *`)를 역참조해, 소유 스레드가 스택 `exec_ctx`나 블록을 정리한 직후 SIGSEGV(UAF)가 발생한다.
2. `src/base/memory_context.c:588` — `memctx_coalesce()`가 인접 GENERAL 자유 슬롯을 합쳐 대용량 청크로 재사용하면 내부 슬롯 시작 주소에 사용자 페이로드가 쓰여, stale free 시 `memctx_block_of()`가 사용자 데이터를 `MEMCTX *`로 역참조한다.
3. `src/base/memory_context.c:285, 302, 408-420, 434, 2762`, `src/base/memory_context.h:381` — `memctx_Range_start/end`, `memctx_Backend.state`, `memctx_Server_limit_auto`, `memctx_mmon_*_stat()`의 `static int stat`이 atomic release/acquire 없이 공유되어 데이터 레이스(C/C++ UB, ARM64 재배치 오류)가 발생한다.
4. `src/base/memory_context.h:438` — release(`NDEBUG`) `MEMCTX_ROW` 빠른 경로에서 `need >= size` 오버플로 검사가 빠져, `size >= SIZE_MAX - 14` 입력 시 `need == 0`으로 통과해 버퍼 오버런이 일어난다.
5. `src/query/memoize.cpp:1284, 1397`, `src/query/subquery_cache.c:76, 365-400` — `memoize`와 `subquery_cache`가 자기 `MEMCTX`(`in_use`)와 `memctx_grant_reserve()`(`reserved`)에 이중 집계되고, `sq_cache_initialize()`는 `grant == 0`이어도 `mht_create()`와 컨텍스트를 해제하지 않으며 첫 키가 `request` 컨텍스트에 할당된다.
6. `src/base/memory_context.c:2669, 2718-2741` — `MAX(base/2, 1 GB)` 하한 때문에 소형 컨테이너(`base < 1 GB`)에서 OOM까지 감쇠가 작동하지 않고, 루트 cgroup 파일만 읽어 systemd slice의 실제 메모리 한도를 놓친다.
7. `src/base/memory_context.c:2370-2475`, `src/query/query_hash_join.c:4405` — `memctx_grant_acquire()`가 `S`에 예약하지 않아 동시 진입 시 `L`을 N배 초과하고, `Q`를 FCFS로 배분하면서 `hjoin_build_end`에서 `memctx_grant_shrink()`를 부르지 않으며, 외부 정렬(`external_sort.c`)이 예산에서 빠져 있다.
8. `src/base/memory_alloc.c:624, 721-728` — `db_private_move_from_context()`가 항상 `rc_track = true`인 `db_private_alloc()`을 불러 `db_private_realloc_external`이나 `MEMCTX_ROW`의 1 MiB 초과 확장 시 debug 리소스 트래커 누수 assert가 난다.

### Non-blocking (should consider)

1. `src/base/memory_context.h:116`, `src/base/memory_context.c:1627`, `src/query/scan_manager.c:749` — `MEMCTX_MAX_SMALL = 8184 B`로 정확히 8 KiB 요청이 64 KiB 슬롯(87.5% 낭비), 64 KiB가 128 KiB(50% 낭비)를 먹고, 블록 잔여분 최대 8 KiB를 폐기하며, 빈 `"scan"` 래퍼가 스캔당 3슬롯(192 KiB)을 잡는다.
2. `src/base/memory_context.h:139`, `src/base/memory_context.c:809` — 스레드당 최대 64 MiB `pending`이 `S`에서 누락되고, `memctx_flush_pending()`이 단일 리스트 끝까지 도는 O(N^2) 탐색을 하며, 최외곽 요청마다 동기 `madvise(MADV_DONTNEED)`가 `mmap_lock`·TLB shootdown 경합을 유발할 수 있다.
3. `src/query/expr_batch.c:976, 4278`, `src/query/memoize.cpp:1311`, `src/base/memory_context.c:490` — `expr_batch.c`의 범위 고갈 폴백이 일관되지 않고, `clear_memoize_storage()`에서 `release_context()`가 false일 때 `storage`가 누수되며, `memctx_Backend.committed`가 최고점에 영구 고착된다.
4. `src/query/query_evaluator.c:3527` — `eval_data_filter()`에 헤더 없는 `MEMCTX_ROW`를 쓰느라 250줄 화이트리스트와 수동 `memctx_switch_to_base`가 흩어져 유지보수 부채와 숨은 Use-After-Free 위험을 만든다.

## TC PRs

- `CUBRID/cubrid-testcases#5075` (`tc/pr-9229`, draft), `CUBRID/cubrid-testcases-private-ex#5819` (`tc/pr-9229`, draft) — 본 리뷰 범위는 엔진 PR #9229의 기존 정적 설계·코드 분석 게시이며 TC PR 별도 리뷰 없음.

## TLA+ Verification

- **동시성 판단**: 동시성에 닿는 변경(예) — `memctx_Backend_lock`, lock-free 전역 발행(`memctx_Range_start/end`, `memctx_Backend.state`), 원자 작업메모리 카운터, 타 스레드 `blk->owner` 검사, 병렬 워커 grant·storage 소유권.
- **상태**: 미수행 (기분석 정적 보고서 즉시 게시 지시에 따라 별도 빌드·TLA+ 검증 생략).

## Runtime Verification

- 정적 분석 보고서(`.git_ignored_dir/scratch/cbrd-28848-alloc-review/report.md`) 기반 리뷰 게시; PR head `09b45889b0ec36081465fbb7068b01cd6aa6075b`의 로컬 빌드·CTP·벤치마크는 수행하지 않음.
