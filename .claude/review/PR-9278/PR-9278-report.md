# PR #9278 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9278](https://github.com/CUBRID/cubrid/pull/9278) (draft)
**제목:** [CBRD-28844] Hand the free pages malloc keeps back to the system periodically, and bound its arenas
**작성자:** soheejung-cs
**HEAD SHA:** `17712173793cfd56e0d6fb31a2c3e542a58a44ae` (develop merge-base `b05ad28650a0bde7685e8b300cb0c599566337d1`)
**JIRA:** CBRD-28844 (Improve Function/Performance, Develop) / 연관: CBRD-28848
**TC PR:** CUBRID/cubrid-testcases#5136 (`tc/pr-9278` `4a20774391`, 빈 draft) / CUBRID/cubrid-testcases-private-ex#5886 (`tc/pr-9278` `e6ce4aea74`, 빈 draft)
**리뷰 일시:** 2026-12-16
**리뷰 결정:** 엔진 PR #9278: `COMMENT` / TC PR #5136, #5886: 리뷰 생략(변경 파일 없음)

> **TL;DR** (Non-blocking): 정상 OLTP(YCSB 32스레드)에서는 15초 주기 `malloc_trim (0)`과 `malloc_arena_max` 제한 모두 p99 회귀가 없었으나, glibc 2.28은 이미 반환한 단편화 청크에도 매 주기 `madvise (MADV_DONTNEED)`를 반복해 0 KB 반환에도 90~112 ms 동안 아레나 락을 쥔다. 새 `memory-trim` 데몬 대신 기존 `log_checkpoint_execute` 끝에서 최소 간격 + `/proc/self/statm` RSS 증가 임계값 조건으로 `malloc_trim (0)`을 부르는 대안이 같은 RSS 회수량으로 스레드 추가와 반복 `madvise` 지연을 함께 없앤다.

## Summary

- **변경 요약**: `SERVER_MODE`(서버 프로세스 빌드 모드) + glibc 환경에서 `memory-trim` 데몬을 추가해 `malloc_trim_interval_in_secs`(기본 60초)마다 `malloc_trim (0)`을 부르고, 숨김 파라미터 `malloc_arena_max`(기본 0)로 기동 시 `mallopt (M_ARENA_MAX, n)`을 적용한다.
- **주요 이슈**: (1) 단편화 아레나가 쌓인 뒤 무조건 60초마다 `malloc_trim (0)`을 부르면 glibc 2.28이 이미 비운 페이지에도 `madvise`를 반복한다 -> `log_checkpoint_execute` + RSS 증가 임계값 대안 제안, (2) `malloc_trim_interval_in_secs`에 `PRM_USER_CHANGE`(온라인 변경 허용 플래그)가 없어 운영 중 재기동 없이 끄거나 주기를 바꿀 수 없다.
- **확인 필요 사항**: 별도 데몬 유지 대비 `log_checkpoint_execute` 결합 + RSS 증가 임계값 도입 여부.

---

## Findings

### Non-blocking (should consider)

1. **`src/transaction/boot_sr.c:1998-2061` — 무조건 60초 `malloc_trim (0)` 데몬은 단편화 아레나에서 0 KB 반환에도 아레나 락 + `madvise`를 매 주기 반복한다 -> `log_checkpoint_execute` + RSS 임계값 대안 제안.**
   ```c
   static void
   boot_memory_trim_execute (cubthread::entry &thread_ref)
   {
     (void) malloc_trim (0);
   }
   ```
   glibc 2.28 `mtrim ()`은 각 아레나 뮤텍스를 쥔 채 4 KB 이상 빈 청크마다 `madvise (MADV_DONTNEED)`를 부르며 이미 반환한 청크를 표시하지 않는다. 16스레드 단편화 프로브(~192 MB 빈 청크)에서 1회차 `111.5 ms` 뒤 2~5회차도 반환 0 KB인데 매회 `89.8~111.8 ms`(`16,000`회 `madvise`) 걸려 워커 `p99.9`가 `1.2 -> 2.9 us`(2.4배), `max`가 `8.1 -> 14.1 ms`로 뛰었다.
   - `log_checkpoint_execute ()`(`src/transaction/log_manager.c:11099`)에서 `logpb_checkpoint (&thread_ref)` 반환 직후(CUBRID 락·래치 보유 0건)에 최소 간격 + `/proc/self/statm` RSS 증가 임계값(예: 64 MB, ~3 us, 아레나 락 0건; `mallinfo ()`는 2~3 ms 아레나 락과 2 GiB 32비트 오버플로 존재)으로 `malloc_trim (0)`을 부르면 새 데몬과 불필요한 반복 `madvise`를 모두 없애고 읽기 전용 워크로드에서도 `checkpoint_interval`(기본 360초)마다 동작한다(예외: `checkpoint_interval=0` + 읽기 전용 조합).
   - `vacuum_master_task::execute`(`src/query/vacuum.c:3422`)는 10 ms 주기로 깨어나며 `vacuum_Data.first_page`/`last_page`를 `PGBUF_LATCH_WRITE`(페이지 버퍼 쓰기 래치)로 상시 고정하고(`src/query/vacuum.c:238`), `disable_vacuum=yes`에서 기동하지 않아 부적합하다. `vacuum_worker_task`는 읽기 전용 부하에서 실행되지 않는다.
   - `perf-node0` Exp 3(40세션 SQL 버스트 후 YCSB Workload C 32스레드, 공유 디스크 쓰기 0 GB)에서 이 `alt_chkpt_rss` 스케치는 `pr15s`와 같은 RSS 회수량(`-11.7/-8.6 MB` vs `-7.6/-11.2 MB`)을 내면서 Read p99 `2,099/2,101 us`(`pr15s` `2,187/2,141 us`, `base` `2,203/2,283 us`)를 기록했다.

2. **`src/base/system_parameter.c:5984-5996` — `malloc_trim_interval_in_secs`에 `PRM_USER_CHANGE`가 빠져 운영 중 재기동 없이 끄거나 주기를 바꿀 수 없다.**
   ```c
   {PRM_ID_MALLOC_TRIM_INTERVAL_IN_SECS,
    PRM_NAME_MALLOC_TRIM_INTERVAL_IN_SECS,
    (PRM_FOR_SERVER),
   ```
   기본값이 60초(켜짐)인데 `optdebug`(assert 활성 최적화 빌드) 확인에서 `SET SYSTEM PARAMETERS 'malloc_trim_interval_in_secs=30'`이 `ERROR: Cannot change system parameter`로 거절된다. `PRM_USER_CHANGE`를 추가하고 매 라운드마다 값을 읽으면(`log_checkpoint_execute` 또는 `log_get_checkpoint_interval`식 `period_function`) 장애 시 무중단 대응이 가능하다.

3. **`src/transaction/boot_sr.c:2001-2055` — 별도 데몬을 유지한다면 `create_daemon` 대신 `create_daemon_without_entry`를 쓰면 스레드 엔트리 슬롯 점유를 없앨 수 있다.**
   `boot_memory_trim_execute`는 `thread_ref`를 쓰지 않는데 `REGISTER_DAEMON (memory_trim)`(데몬 스레드 슬롯 예약 매크로) + `create_daemon`이 `malloc_trim_interval_in_secs=0`이나 비-glibc 빌드에서도 `cubthread::entry` 1개를 예약한다. `cubthread::manager::create_daemon_without_entry ()`(`src/thread/thread_manager.cpp:145`)는 엔트리를 예약하지 않는다.

4. **`src/transaction/boot_sr.c:110-112` — 시스템 헤더 `#include <malloc.h>`가 CUBRID 헤더(`"domain_rules.h"`) 뒤에 놓여 include 순서를 어긴다.**
   `boot_sr.c:27-44` 시스템 헤더 블록으로 올려야 한다.

## 문제 판정

**실제 문제.** develop merge-base `b05ad28650` release 빌드(`perf-node0` Exp 3)에서 40세션 복합 SQL 버스트 뒤 `cub_server` `VmRSS`가 `1,555 -> 1,594 MB`로 늘어난 뒤 유휴 및 YCSB 65초 후에도 `1,593~1,594 MB`로 남았고, `malloc_trim (0)` 호출 시 `-8~12 MB`가 즉시 내려갔다. 티켓의 SQLancer 48분 부하(`MALLOC_TRIM_THRESHOLD_=0`)에서도 `473 -> 1,590 MB` 증가분 중 `1,004 MB`(63%)가 `malloc_trim (0)` 1회로 반환됐다.

## JIRA -> Engine PR

CBRD-28844의 `design.md`/`test.md` 첨부는 없다. JIRA 본문 기준 대조:

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: 빈 메모리를 주기적으로 OS에 반환 | `memory-trim` 데몬이 `malloc_trim_interval_in_secs`(기본 60초)마다 `malloc_trim (0)` 호출; `perf-node0` Exp 3에서 RSS 반환 확인 | 충족 |
| 개선안(A): 기동 시 `mallopt (M_ARENA_MAX, n)` | `boot_tune_memory_allocator ()` 구현; `/proc/<pid>/maps`에서 `0->92`, `2->2`, `4->4`, `8->8` 아레나 상한 확인 | 충족 |
| 개선안: 동시성 성능(경합·trim 비용) develop 대비 측정 | PR 본문 OLTP TPS는 호스트 부하로 보류 상태였으나, 본 리뷰 `perf-node0` YCSB 4개 실험으로 develop 대비 측정 완료 | 충족 |
| 연관 이슈 CBRD-28848 | 영역 할당기(다음 버전 예정)와 분리된 glibc 아레나 직접 할당분 대응 | 해당 없음(분리) |

## develop 대비 달라지는 것

| 형태 | develop (`b05ad28650`) | head (`1771217379`) | 문제 해결에 필요한가 |
|---|---|---|---|
| `cub_server` 스레드 수 (기본 설정) | `memory-trim` 없음 | `memory-trim` 스레드 + `cubthread::entry` 1개 추가 | 데몬 방식일 때만(Finding 1, 3) |
| 기본 60초 주기 `malloc_trim (0)` 실행 | 실행 안 함 | 단편화 여부와 무관하게 60초마다 전 아레나 락 + `madvise` | RSS 임계값 없는 반복 호출은 불필요(Finding 1) |
| 공개 파라미터 `malloc_trim_interval_in_secs` (기본 60) | 없음 | `cubrid.conf` 정적 설정만 가능(`SET SYSTEM PARAMETERS` 불가) | 파라미터 자체는 필요; 온라인 변경 추가 권장(Finding 2) |
| 숨김 파라미터 `malloc_arena_max` (기본 0) | 없음 | 기본 0에서 동작 동일; 양수 시 `mallopt (M_ARENA_MAX, n)` | 필요(기본 0 유지 타당; 고할당 부하 주의) |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| `memory-trim` 스레드 생성·`interval=0` 미생성·정상 종료 | PR 검증 문구 / 본 리뷰 optdebug CS 실행 확인 (TC PR `#5136`, `#5886` 모두 변경 없음) | 미포함(로컬 기록, P19) |
| `malloc_arena_max` 적용 및 `MALLOC_CHECK_=3` 안정성 | 본 리뷰 optdebug 메모리 검사 + `/proc/<pid>/maps` 확인 (TC PR 변경 없음) | 미포함(로컬 기록, P19) |

두 TC PR(`#5136`, `#5886`) 모두 봇이 만든 빈 draft이며 변경 파일이 없다.

## TLA+ Verification

**해당 없음.** diff(`src/base/system_parameter.c/.h`, `src/transaction/boot_sr.c`)는 단일 스레드 기동/종료 경로에서 `cubthread::daemon` 생성·파괴와 glibc `malloc_trim`/`mallopt` 호출만 추가하며, CUBRID 내부 공유 상태·락·래치·MVCC·WAL·병렬 워커 프로토콜을 변경하지 않는다.

## Runtime Verification

- **빌드 (개발 호스트, devtoolset-8 GCC 8.3.1 + el6 sysroot, 동일 서브모듈)**:
  - `base` release (`b05ad28650`): `libcubrid.so.11.5` sha256 `19955978becf`
  - `head` release (`1771217379`): `libcubrid.so.11.5` sha256 `87d6d82ede6e`
  - `alt` release (`log_checkpoint_execute` + RSS 임계값 스케치): `libcubrid.so.11.5` sha256 `93e40c408a74`
  - `head` optdebug (`1771217379`): `libcubrid.so.11.5` sha256 `d85bb45a1256`
  - 컴파일러 확인: 세 release 빌드 모두 `GCC: (GNU) 8.3.1 20190311 (Red Hat 8.3.1-3)` + `4.4.7`.
- **CI 재사용 증거** (gha-ci run `49762711650`, head `1771217379` + develop `9a89dff` 머지): `build (debug/release)`, `test_sql`, `test_medium` PASS (`test_sql_by_cci`, `test_shell` FAIL이나 P40에 따라 리뷰 근거로 쓰지 않음).
- **CS optdebug 기능·메모리 검사 (개발 호스트, port 1706)**:
  - `interval=60`: `memory-trim` 스레드 1개, `paramdump -C`에 `malloc_trim_interval_in_secs=60` 출력, `malloc_arena_max` 숨김, `SET SYSTEM PARAMETERS` 거절.
  - `interval=0` + `malloc_arena_max=4`: `memory-trim` 스레드 0개.
  - 메모리 검사(`use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`, `interval=2`, `arena_max=4`, 4세션 동시 질의): assert/크래시/누수 0건.
  - `/proc/<pid>/maps` 64 MB 아레나 수(`16`세션 동시 질의): `arena_max=0` -> 92개, `2` -> 2개, `4` -> 4개, `8` -> 8개.
- **성능 서버 YCSB (`perf-node0`, `RUN=20261216-205816-248`, `data_buffer_size=4G`, `MALLOC_TRIM_THRESHOLD_=0`, 2회 교대; `perf-node1` 타 예약 동시 진행으로 Exp 1~2 중 `sda` 쓰기 8~30 GB, Exp 3~4는 `sda` 쓰기 0.0 GB)**:

| 실험 (2회 교대 r1 / r2) | 설정 | TPS (ops/s) | Read p99 (us) | Read max (ms) | RSS 변화 (KB) |
|---|---|---|---|---|---|
| Exp 1: Workload C 정상 (32t, 65s) | `base` | 38,052 / 37,645 | 2,221 / 2,241 | 68.1 / 54.1 | +0 / +0 |
| Exp 1: Workload C 정상 (32t, 65s) | `pr0s` (동일 ELF 대조) | 38,404 / 37,813 | 2,145 / 2,293 | 64.9 / 49.8 | +0 / +0 |
| Exp 1: Workload C 정상 (32t, 65s) | `pr15s` (데몬 15초) | 38,062 / 37,971 | 2,177 / 2,251 | 81.0 / 44.6 | -60 / +164 |
| Exp 1: Workload C 정상 (32t, 65s) | `alt_chkpt` (임계 0) | 37,741 / 37,840 | 2,309 / 2,313 | 66.1 / 50.5 | -88 / -24 |
| Exp 1: Workload C 정상 (32t, 65s) | `alt_chkpt_rss` (임계 64M) | 37,887 / 37,723 | 2,269 / 2,249 | 53.4 / 71.0 | -12 / -40 |
| Exp 2: Workload A 50/50 (32t, 65s) | `base` | 41,940 / 41,527 | 2,797 / 2,827 | 64.2 / 59.7 | +0 / +0 |
| Exp 2: Workload A 50/50 (32t, 65s) | `pr15s` | 41,890 / 42,296 | 2,939 / 2,749 | 82.7 / 49.9 | -92 / +136 |
| Exp 2: Workload A 50/50 (32t, 65s) | `alt_chkpt` (임계 0) | 41,578 / 41,501 | 2,895 / 2,909 | 129.1* / 100.7 | +232 / -56 |
| Exp 2: Workload A 50/50 (32t, 65s) | `alt_chkpt_rss` (임계 64M) | 41,824 / 42,143 | 2,861 / 2,833 | 50.0 / 89.1 | -20 / +220 |
| Exp 3: 40세션 버스트 후 WLC (32t, 65s, sdaW=0) | `base` | 37,859 / 37,907 | 2,203 / 2,283 | 62.6 / 55.5 | +0 / -864 |
| Exp 3: 40세션 버스트 후 WLC (32t, 65s, sdaW=0) | `pr15s` | 37,881 / 38,062 | 2,187 / 2,141 | 69.1 / 63.7 | -7,620 / -11,176 |
| Exp 3: 40세션 버스트 후 WLC (32t, 65s, sdaW=0) | `alt_chkpt` (임계 0) | 38,471 / 37,951 | 2,107 / 2,189 | 62.8 / 52.8 | -9,308 / -6,224 |
| Exp 3: 40세션 버스트 후 WLC (32t, 65s, sdaW=0) | `alt_chkpt_rss` (임계 64M) | 38,379 / 37,858 | 2,099 / 2,101 | 51.4 / 89.0 | -11,712 / -8,584 |
| Exp 4: `arena_max` 스윕 WLC (64t, 25s, sdaW=0) | `0 / 2 / 4 / 8 / 16` | 33.5K / 33.4K / 33.7K / 33.6K / 33.7K | 13.0 / 12.1 / 12.5 / 12.4 / 13.0 ms | 144~248 ms | +0~+1.3 MB |

  `*` Exp 2 `alt_chkpt_r1` 129.1 ms는 `t=12s`(`perf-node1` 19.3 GB 공유 디스크 쓰기 구간) 발생; 실제 checkpoint+trim 시점(`t=49s`)은 Read max `15.9 ms`, Update max `12.8 ms`.
- **glibc 2.28 멀티스레드 프로브 (개발 호스트, 16스레드 직접 `malloc`/`free`)**:
  - 깨끗한 아레나: `malloc_trim (0)` `0.33~0.57 ms`, 워커 p99 `0.8 us` 동일.
  - 단편화 아레나(~192 MB 빈 청크): 1회차 `111.5 ms`, 2~5회차(반환 0 KB) `89.8~111.8 ms`(`16,000`회 `madvise`), 워커 `p99.9` `1.2 -> 2.9 us`, `max` `8.1 -> 14.1 ms`.
  - `arena_max=0 / 8 / 4 / 2`: 처리량 `34.6 / 11.5(-67%) / 3.2(-91%) / 1.1(-97%) M ops/s`, p99 `0.8 / 10.7 / 27.9 / 60.6 us`. 단순 YCSB OLTP는 스레드별 `lea` private heap(스레드 전용 메모리 힙) 재사용으로 glibc 경합이 가려지지만, `use_system_malloc=yes`나 대량 직접 `malloc` 부하에서는 급격히 떨어지므로 `malloc_arena_max` 기본 0 + 숨김 유지가 맞다.
