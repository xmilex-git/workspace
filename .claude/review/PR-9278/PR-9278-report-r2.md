# PR #9278 코드 리뷰 보고서 (2차)

**PR:** [CUBRID/cubrid#9278](https://github.com/CUBRID/cubrid/pull/9278) (draft)
**제목:** [CBRD-28844] Hand the free pages malloc keeps back to the system periodically, and bound its arenas
**작성자:** soheejung-cs
**HEAD SHA:** `31a8e91c623b87e13c52a9090c14809daf93f36a` (develop merge-base `b05ad28650`), 1차 리뷰는 `1771217379` (`PR-9278-report.md`, 리뷰 6371378137)
**JIRA:** CBRD-28844 (Improve Function/Performance, Develop, Resolution `Duplicate` 잔존) / 연관: CBRD-28848
**TC PR:** CUBRID/cubrid-testcases#5136 (`tc/pr-9278` `4a20774391`, 변경 0건) / CUBRID/cubrid-testcases-private-ex#5886 (`tc/pr-9278` `bacb6c22f0`, `cbrd_26111` 답지 5개)
**리뷰 일시:** 2026-12-17
**리뷰 결정:** 엔진 PR #9278 `REQUEST_CHANGES` (리뷰 6386287152, 인라인 4958220379, 1차 스레드 답글 4958220946, 2026-12-17 게시) / TC PR #5886, #5136 리뷰 없음

> **TL;DR** (Blocking): 1차 이후 커밋 두 개가 1차 지적 4건을 모두 반영했으나, `31a8e91c6`의 RSS 증가 조건은 "마지막 trim 직후 RSS"를 기준으로 삼아 부하 도중(메모리가 아직 쓰이는 때) trim이 한 번 돌면 기준이 정점으로 올라가고, 부하가 끝나 해제된 메모리는 RSS가 다시 64 MB 늘 때까지 돌려주지 않는다. 이 조건은 1차에 리뷰어가 제안한 것이고, 건너뛴 라운드 수에 상한을 두면(기존 `boot_Memory_trim_skip_count` 사용) 막힌다.

## Summary

- **변경 요약**: 1차 이후 커밋 2개. `3b778ec8c`: `PRM_USER_CHANGE`, 0이어도 데몬 생성, period function이 최대 60초 대기 + 매 라운드 재조회, trim 시간 `er_log_debug`. `31a8e91c6`: 주기가 와도 `/proc/self/statm` RSS가 마지막 trim 직후 값(그 뒤 최솟값)보다 64 MB 늘지 않았으면 건너뜀, `create_daemon_without_entry`, `<malloc.h>`를 시스템 헤더 구간으로.
- **주요 이슈**: RSS 증가 조건이 부하가 지나간 뒤의 반환을 막는다(Finding 1, PR 본문 "부하가 지나간 뒤 서버 RSS 가 내려옵니다"와 어긋남).
- **확인 필요 사항**: 없음.

---

## Findings

### Blocking (must fix)

1. **`src/transaction/boot_sr.c:2109-2119`, `:2134` — 부하 도중 돈 trim이 기준 RSS를 정점으로 올려, 부하가 끝난 뒤 해제된 메모리를 돌려주지 않는다.**
   ```c
   if (rss_before >= 0 && boot_Memory_trim_base_rss >= 0
       && rss_before - boot_Memory_trim_base_rss < BOOT_MEMORY_TRIM_MIN_RSS_GROWTH)
     { ... boot_Memory_trim_skip_count++; return; }
   ...
   boot_Memory_trim_base_rss = rss_after;
   ```
   부하가 한 주기(기본 60초)보다 길면 그 사이 RSS가 64 MB 넘게 늘어 trim이 돌고, 그때 메모리는 아직 쓰이는 중이라 `rss_after`가 정점 근처로 기준이 된다. 부하가 끝나 `free ()`된 페이지는 아레나에 남고 RSS는 줄지 않으므로(`malloc_trim` 없이는 내려가지 않음) 이후 모든 라운드가 `rss_before - base < 64 MB`로 건너뛴다. 최솟값으로 내리는 처리도 RSS가 줄지 않으니 작동하지 않는다. 그 결과 서버는 다음 부하가 RSS를 64 MB 더 올릴 때까지 해제된 메모리를 쥐고 있고, PR 본문의 "부하가 지나간 뒤 서버 RSS 가 내려옵니다"가 성립하지 않는다.
   - glibc 2.28 프로브(이 함수의 판단을 그대로 옮김, 16스레드가 256 B~32 KB 청크로 640 MB를 잡고 주기를 넘긴 뒤 90% 해제, 주기 1초 x 14라운드): `3b778ec8c` 방식 `638 -> 80 MB`(해제 다음 라운드), `31a8e91c6` 방식 `639 MB`에서 11라운드 연속 건너뜀, 건너뛴 라운드 3회 상한 변형 `638 -> 83 MB`(3회 반복: 끝 RSS `82/83/96`, `640/639/643`, `85/81/82 MB`).
   - 서버(optdebug, CS, `use_system_malloc=yes`, `malloc_arena_max=4`, 주기 2초, `MALLOC_TRIM_THRESHOLD_=0`): 서로 다른 UNION 질의 2,000개로 XASL 캐시(질의 계획 캐시)를 채우고(RSS `+0.58 GB`) 주기를 넘긴 뒤 `cubrid plandump -d`로 비움. `3b778ec8c`는 다음 라운드 trim(35 ms)으로 `952,076 -> 711,292 KB`(기동 직후 `710,188 KB`), `31a8e91c6`은 채우는 도중 trim이 기준을 `1,211,820 KB`로 잡아 비운 뒤 10라운드(20초) 동안 trim 없이 `929,468 KB`(기동 직후 `694,700 KB`보다 `+235 MB`).
   - 고치는 방법: 기존 `boot_Memory_trim_skip_count`가 상한(예: 10, 기본 60초면 10분)에 닿으면 RSS 증가와 상관없이 trim한다(조건 한 줄 + 상수 하나). 같은 서버 데모에서 상한 3을 넣은 빌드(`31a8e91c6` + 2줄, 리뷰 전용)는 세 라운드를 건너뛴 뒤 trim(36.9 ms)으로 `939,248 -> 704,676 KB`, 이후 상한마다 도는 반복 trim은 0.58 ms였다.

## 문제 판정

**실제 문제** (1차 판정 유지). develop `b05ad28650` release(`perf-node0` Exp 3)에서 40세션 SQL 버스트 뒤 `VmRSS` `1,555 -> 1,594 MB`가 유휴 뒤에도 남았고 `malloc_trim (0)`이 `-8~12 MB`를 돌려줬다. 티켓의 SQLancer 부하에서 `malloc_trim (0)` 1회가 `1,004 MB`(63%)를 돌려줬다. 작성자 JIRA 2026-12-15 댓글: CBRD-28848 빌드의 10시간 부하에서도 아레나 상주가 서버당 1.0~1.15 GB였다.

## JIRA -> Engine PR

CBRD-28844에 `design.md`/`test.md` 첨부는 없다(`cubrid-jira attachment`: no attachments). JIRA 본문 기준:

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: 쓰지 않는 빈 메모리를 운영체제에 돌려준다 | 기동 뒤 첫 주기와 RSS가 64 MB 늘 때마다 trim; 부하 도중 trim이 돈 뒤 해제된 메모리는 반환하지 않음 | 부분(Finding 1) |
| 개선안(B, 주): 주기·켜기는 시스템 파라미터 | `malloc_trim_interval_in_secs`(0~86,400, 기본 60), DBA가 `SET SYSTEM PARAMETERS`로 변경(본 리뷰 optdebug: 0 -> 10 뒤 47초에 첫 trim, `public` 사용자와 `-1` 거부) | 충족 |
| 개선안(A, 보조): 기동 때 `mallopt (M_ARENA_MAX, n)` | 숨김 `malloc_arena_max`, 워커 풀 생성 전 호출(주석 보강) | 충족 |
| 개선안: 동시성 성능 develop 대비 측정 | 1차 `perf-node0` YCSB 4개 실험(15초 주기 p99 회귀 없음) | 충족 |
| 연관 CBRD-28848 | 질의 수명 메모리 컨텍스트; 컨텍스트를 거치지 않는 직접 `malloc`분은 이 PR이 맡음(작성자 12-15 댓글) | 해당 없음(분리) |

## develop 대비 달라지는 것

| 형태 | develop (`b05ad28650`) | head (`31a8e91c6`) | 문제 해결에 필요한가 |
|---|---|---|---|
| `cub_server` 스레드 | `memory-trim` 없음 | `memory-trim` 1개(thread entry 없음), 값이 0이어도 생성, 최대 60초마다 깨어 파라미터를 읽음 | 필요(온라인 켜기) |
| `malloc_trim (0)` 호출 | 없음 | 기본 60초마다, 기동 뒤 첫 주기 + RSS가 마지막 trim 뒤 64 MB 늘었을 때만 | trim은 필요; 상한 없는 건너뛰기는 불필요(Finding 1) |
| 공개 파라미터 `malloc_trim_interval_in_secs` | 없음 | 기본 60, DBA가 `SET SYSTEM PARAMETERS`로 변경, 60초 안에 반영 | 필요 |
| 숨김 파라미터 `malloc_arena_max` | 없음 | 기본 0(동작 같음) | 필요(기본 0 유지) |
| 서버 에러 로그 | 없음 | `er_log_debug=yes`면 trim마다 `memory-trim: ... took N usecs, resident A KB -> B KB (... N due rounds skipped ...)` | 필요(운영 중 trim 비용 확인) |
| `cubrid paramdump` 출력 | 새 줄 없음 | `malloc_trim_interval_in_secs` 한 줄 | 필요(공개 파라미터) |

## TC PRs

시나리오: PR 검증 항목(데몬 시작·정지, 온라인 변경, RSS 증가 조건) + 공개 파라미터로 바뀌는 `paramdump` 답지.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| `memory-trim` 데몬 시작·정지, 값 0에서도 생성 | PR 본문 검증 + 본 리뷰 CS optdebug 실행(값 0에서 스레드 1개, 정지 1초) (TC PR 미포함) | 미포함(로컬 기록, P19) |
| 운영 중 변경 0 -> 10, 10 -> 0, 3600 -> 5, `-1` 거부 | PR 인라인 답글 4957615059 표 + 본 리뷰 실행(0 -> 10 47초 뒤 첫 trim, 거부 두 건) (TC PR 미포함) | 미포함(로컬 기록, P19) |
| RSS 증가 조건(유휴 건너뜀, 부하 뒤 trim) | PR 본문 검증(debug 31a8e91c6) + 본 리뷰 프로브·서버 데모(부하 뒤 반환 실패, Finding 1) (TC PR 미포함) | 미포함(로컬 기록, P19) |
| `cbrd_26111`(paramdump 전체 목록) 답지에 새 파라미터 줄 | private-ex#5886 `bacb6c22f0` 답지 5개 +6줄 | 통과 |

private-ex#5886: 다섯 답지가 기존 마지막 줄(`log_commit_batching_max_wait_in_usecs`) 뒤에 한 줄씩(`sc5_both`는 두 목록에 한 줄씩) 더한다. 작성자가 `1771217379` release 빌드로 확인했고, 이후 커밋이 더한 `PRM_USER_CHANGE`는 `paramdump`의 포함·제외 조건(`PRM_HIDDEN`, `PRM_FOR_HA`, `--for-cm`; `util_cs.c`)에 쓰이지 않아 출력이 같다. 판정: 통과. cubrid-testcases#5136은 변경이 없어 리뷰하지 않는다.

## TLA+ Verification

**해당 없음.** 새 정적 변수(`boot_Memory_trim_last_time`, `_round_start`, `_base_rss`, `_skip_count`)는 `boot_memory_trim_daemon_init ()`이 데몬을 만들기 전에 쓰고 그 뒤로는 데몬 스레드만 읽고 쓴다. 파라미터는 `log_get_checkpoint_interval ()`과 같은 방식으로 전역 int를 읽기만 한다. CUBRID의 락·래치·MVCC·WAL·병렬 워커 프로토콜에 닿지 않는다.

## Runtime Verification

- **빌드 (개발 호스트, 같은 worktree `pr9278`, optdebug)**:
  - head `31a8e91c6` 전체 빌드: `libcubrid.so.11.5` sha256 `aaff8870bd27` (복사본 `CUBRID-pr9278-31a8`, RPATH 변경 후 `2eff149be165`)
  - `3b778ec8c` 증분 빌드: `6e8669546415` (A/B 비교용)
  - `31a8e91c6` + 건너뛰기 상한 3(리뷰 전용 2줄) 증분 빌드: `b24d32ed7f39`
- **CI**: head `31a8e91c6`의 gha-ci run `49988074699`는 진행 중이며 기다리지 않았다(P40). 1차의 run `49762711650` 결과는 1차 보고서에 있다.
- **CS optdebug 스모크 (head 복사본, port 1707, `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`(서버 `/proc/<pid>/environ` 확인), `malloc_arena_max=4`, 질의 부하 병행)**:
  - 값 0으로 기동: `memory-trim` 스레드 1개, 70초 동안 trim 0회. `paramdump -C`: `[S*] malloc_trim_interval_in_secs=0 (60)`.
  - `SET SYSTEM PARAMETERS` 0 -> 10: 47초 뒤 첫 trim(119 us, RSS 증가 없음이라 이후 trim 없음). 10 -> 0, 3600 -> 5: trim 없음(RSS 증가 조건으로 구분 불가, 대기 계산은 `3b778ec8c`와 같은 코드).
  - `public` 사용자: `can only be performed by the DBA or a DBA group member`. `-1`: `Unknown system parameter or bad value`.
  - 서버 정지 1초, core 0개, 서버 로그 assert 0건.
- **XASL 캐시 데모 (같은 conf, 주기 2초, `MALLOC_TRIM_THRESHOLD_=0`, MALLOC_CHECK_ 없음)**: 서로 다른 8-branch UNION 질의 2,000개(4세션 병렬, `plandump` Inserts로 항목 생성 확인) -> 8초 유지 -> `cubrid plandump -d` -> 2초 간격 RSS 10회.

| 빌드 | 기동 직후 | 채운 뒤 | `plandump -d` 직후 | 20초 뒤 | 그 사이 trim |
|---|---|---|---|---|---|
| `3b778ec8c` | 710,188 KB | 1,295,916 KB | 952,076 KB | 711,292 KB | 매 라운드, drop 다음 라운드 35.1 ms |
| `31a8e91c6` (head) | 694,700 KB | 1,273,260 KB | 929,468 KB | 929,468 KB | 채우는 도중 3회(기준 1,211,820 KB) 뒤 0회 |
| `31a8e91c6` + 상한 3 | 706,668 KB | 1,282,156 KB | 939,248 KB | 704,676 KB | 3회 건너뛴 뒤 36.9 ms |

- **glibc 2.28 프로브** (`.git_ignored_dir/scratch/pr9278/probe/trim_probe.c`, 시스템 gcc 8.5 + `/lib64/libc.so.6`, `MALLOC_TRIM_THRESHOLD_=0`, 16스레드 x 40 MB 256 B~32 KB 청크, 주기 1초 x 14라운드, 3회): 끝 RSS `3b778ec8c` 방식 82/83/96 MB, `31a8e91c6` 방식 640/639/643 MB, 상한 3 변형 85/81/82 MB. `3b778ec8c` 방식의 돌려줄 것 없는 반복 trim은 3.9~4.2 ms.

## Existing Comments

1차 스레드 4개(4946009984, 4946009990, 4946010000, 4946010012)와 mhoh3963 스레드 2개 모두 작성자 답글이 있고 반영됐다. Finding 1은 4946009984(RSS 조건을 제안한 1차 스레드)의 답글로 단다.
