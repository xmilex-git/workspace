# PR #9278 코드 리뷰 보고서 (3차)

**PR:** [CUBRID/cubrid#9278](https://github.com/CUBRID/cubrid/pull/9278) (draft)
**제목:** [CBRD-28844] Hand the free pages malloc keeps back to the system periodically, and bound its arenas
**작성자:** soheejung-cs
**HEAD SHA:** `05d21083010e2616004e00f47fa72c97617bcca1` (develop `3d41155f12`을 합친 merge 커밋; PR 커밋은 `c0af23dff`까지 `git range-diff` 동일, 리뷰 빌드는 `c0af23dff` on `b05ad28650`), 2차 리뷰는 `31a8e91c62` (`PR-9278-report-r2.md`, 리뷰 6386287152)
**JIRA:** CBRD-28844 (Improve Function/Performance, Open, Resolution Unresolved) / 연관: CBRD-28848
**TC PR:** CUBRID/cubrid-testcases#5136 (`tc/pr-9278` `4a20774391`, 변경 0건) / CUBRID/cubrid-testcases-private-ex#5886 (`tc/pr-9278` `be944eac0e`, `bacb6c22f0` + develop merge, `cbrd_26111` 답지 5개)
**리뷰 일시:** 2026-12-17
**리뷰 결정:** 엔진 PR #9278 `APPROVE` (리뷰 6388217030 at `05d21083`, 인라인 4959757776 Non-blocking `boot_sr.c:2020`, 2026-12-17 게시) / TC PR #5886, #5136 리뷰 없음

> **TL;DR** (Non-blocking): `c0af23dff`는 2차 Blocking(부하 도중 trim이 기준 RSS를 정점으로 잡아 부하 뒤 해제분을 돌려주지 않음)을 제안대로 고쳤다. 건너뛴 라운드가 10회에 닿으면 RSS와 상관없이 trim하고, 서버 데모와 glibc 프로브 모두 부하 뒤 해제분이 상한 뒤 첫 라운드에 돌아왔다. 남은 것은 새 주석의 비용 문장 한 줄(0.58 ms)이 바로 위 주석의 90~112 ms와 엇갈리는 것뿐이다.

## Summary

- **변경 요약**: 2차 이후 커밋 1개(`c0af23dff`, `boot_sr.c` +11/-2). `BOOT_MEMORY_TRIM_MAX_SKIPS 10`을 두고, 건너뛰기 조건에 `boot_Memory_trim_skip_count < BOOT_MEMORY_TRIM_MAX_SKIPS`를 더했다. 데몬 머리 주석에 상한을 적었다.
- **주요 이슈**: 없음. 새 주석의 비용 문장 1건(Finding 1, Non-blocking).
- **확인 필요 사항**: 없음. 리뷰 중 작성자가 develop을 합쳐(`05d21083`, private-ex#5886 `be944eac`) 충돌을 풀었고, 두 파라미터가 develop의 HA 파라미터 앞에 들어간 순서를 엔진 enum, `prm_Def`, 답지가 똑같이 따른다.

---

## Findings

### Non-blocking (should consider)

1. **`src/transaction/boot_sr.c:2020` — 상한의 비용을 "0.58 ms"로 적은 문장이 바로 위 `BOOT_MEMORY_TRIM_MIN_RSS_GROWTH` 주석의 "돌려줄 것이 없어도 90~112 ms"와 엇갈린다.**
   ```c
    * back until the size grows again. A trim that finds little to give back is short (0.58 ms measured).
   ```
   0.58 ms는 2차 리뷰가 `malloc_arena_max=4` 서버에서 XASL 캐시를 비운 뒤 잰 값이고, 90~112 ms는 1차 리뷰의 16스레드·빈 청크 약 192 MB 프로브 값이다. 돌려줄 것 없는 trim의 비용은 단편화 상태에 따라 갈리므로, 상한이 그 비용을 매 라운드에서 11라운드에 한 번으로 줄인다고 적어야 읽는 사람이 상한 10을 고른 이유를 안다.

## 문제 판정

**실제 문제** (1차 판정 유지). develop `b05ad28650` release(`perf-node0` Exp 3)에서 40세션 SQL 버스트 뒤 `VmRSS` `1,555 -> 1,594 MB`가 유휴 뒤에도 남았고, 티켓의 SQLancer 부하에서 `malloc_trim (0)` 1회가 `1,004 MB`(63%)를 돌려줬다.

## JIRA -> Engine PR

CBRD-28844에 `design.md`/`test.md` 첨부는 없다. JIRA 본문 기준:

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: 쓰지 않는 빈 메모리를 운영체제에 돌려준다 | 기동 뒤 첫 주기, RSS가 64 MB 늘었을 때, 10라운드 건너뛴 뒤 trim. 부하 도중 trim이 돈 뒤 해제분도 상한 뒤 첫 라운드에 반환(데모: 정점 기준 1,424,256 KB 뒤 10라운드 건너뛰고 `1,081,524 -> 843,888 KB`) | 충족 |
| 개선안(B, 주): 주기·켜기는 시스템 파라미터 | `malloc_trim_interval_in_secs`(0~86,400, 기본 60), DBA `SET SYSTEM PARAMETERS`(2차 확인, 3차에서 거부 두 건 재확인) | 충족 |
| 개선안(A, 보조): 기동 때 `mallopt (M_ARENA_MAX, n)` | 숨김 `malloc_arena_max`, 워커 풀 생성 전 호출 | 충족 |
| 개선안: 동시성 성능 develop 대비 측정 | 1차 `perf-node0` YCSB 4개 실험(15초 주기 p99 회귀 없음). 상한은 돌려줄 것 없는 trim을 11라운드에 한 번만 더한다 | 충족 |
| 연관 CBRD-28848 | 질의 수명 메모리 컨텍스트; 직접 `malloc`분은 이 PR이 맡음 | 해당 없음(분리) |

## develop 대비 달라지는 것

| 형태 | develop (`b05ad28650`) | head (`c0af23dff`) | 문제 해결에 필요한가 |
|---|---|---|---|
| `cub_server` 스레드 | `memory-trim` 없음 | `memory-trim` 1개(thread entry 없음), 값 0이어도 생성, 최대 60초마다 깨어 파라미터를 읽음 | 필요(온라인 켜기) |
| `malloc_trim (0)` 호출 | 없음 | 기본 60초마다: 기동 뒤 첫 주기, RSS가 마지막 trim 뒤 64 MB 늘었을 때, 10라운드 연속 건너뛴 뒤(유휴 서버면 11분에 한 번) | 필요(상한은 2차 Blocking을 막음) |
| 공개 파라미터 `malloc_trim_interval_in_secs` | 없음 | 기본 60, DBA가 운영 중 변경, 60초 안에 반영 | 필요 |
| 숨김 파라미터 `malloc_arena_max` | 없음 | 기본 0(동작 같음) | 필요(기본 0 유지) |
| 서버 에러 로그 | 없음 | `er_log_debug=yes`면 trim마다 `memory-trim:` 한 줄 | 필요(운영 중 trim 비용 확인) |
| `cubrid paramdump` 출력 | 새 줄 없음 | `malloc_trim_interval_in_secs` 한 줄 | 필요(공개 파라미터) |

## TC PRs

시나리오와 판정은 2차와 같다(데몬 시작·정지, 운영 중 변경, RSS 증가 조건은 PR 본문과 리뷰 실행으로 로컬 기록, P19; `cbrd_26111` 답지는 통과).

| 시나리오 | 근거 | 판정 |
|---|---|---|
| `memory-trim` 데몬 시작·정지, 값 0에서도 생성 | PR 본문 + 2차 리뷰 실행 (TC PR 미포함) | 미포함(로컬 기록, P19) |
| 운영 중 변경, `-1`·`public` 거부 | PR 인라인 답글 4957615059 + 2·3차 리뷰 실행 (TC PR 미포함) | 미포함(로컬 기록, P19) |
| RSS 증가 조건 + 건너뛰기 상한(부하 뒤 반환) | 작성자 답글 4959076293(유휴 150초) + 3차 데모·프로브 (TC PR 미포함) | 미포함(로컬 기록, P19) |
| `cbrd_26111`(paramdump 전체 목록) 답지에 새 파라미터 줄 | private-ex#5886 `be944eac0e` 답지 5개 +6줄, 새 줄이 `log_commit_batching_max_wait_in_usecs` 뒤 `ha_writeset_max_keys` 앞(엔진 `05d21083`의 enum·`prm_Def` 순서와 같음, 정적 확인) | 통과 |

private-ex#5886은 리뷰 중 develop을 합쳐(`be944eac0e`, develop `230ae89004`의 CBRD-27508 답지 갱신 포함) 새 줄을 develop의 HA 줄 앞에 두었다. `paramdump`는 `prm_Def` 순서로 찍으므로 엔진 merge의 순서와 맞는다. 합친 head로 `cbrd_26111`을 돌리지는 않았다(TC PR 리뷰 이벤트 없음, 작성자 `/run all` 7799689205). cubrid-testcases#5136은 변경이 없어 리뷰하지 않는다.

## TLA+ Verification

**해당 없음.** 3차 커밋은 데몬 스레드만 읽고 쓰는 정적 변수 `boot_Memory_trim_skip_count`를 조건에 더했을 뿐이다(2차 판정 유지: 데몬 생성 전 초기화, 그 뒤 데몬 스레드 전용; 락·래치·MVCC·WAL·병렬 워커 프로토콜에 닿지 않음).

## Runtime Verification

- **빌드 (개발 호스트, worktree `pr9278` 재생성, optdebug 전체 빌드)**: head `c0af23dff` `libcubrid.so.11.5` sha256 `db80e63e74ce`, 설치 `/home/cubrid/optdebug/CUBRID-pr9278`.
- **CI**: `c0af23dff`에는 `/run`과 gha-ci tarball이 없었다(404). 게시 직전 head가 `05d21083`(develop merge)로 바뀌고 작성자가 `/run all`(7799689205)을 남겼다. 기다리지 않았다(P40).
- **head 이동 (P25)**: `git range-diff b05ad28650..c0af23dff 3d41155f12..05d21083`에서 PR 커밋 4개 모두 `=`. 유효 diff(`b05ad28650..c0af23dff` 대 `3d41155f12..05d21083`)의 `+/-` 줄 차이는 2줄(`PRM_LAST_ID` 변경이 빠짐: 두 파라미터가 develop의 `PRM_ID_HA_WRITESET_MAX_KEYS` 앞에 들어가 `PRM_LAST_ID`는 develop 값 유지). `boot_sr.c` 유효 diff는 같고 인라인 줄(2020)도 같다.
- **XASL 캐시 데모 (CS optdebug, port 1707, `use_system_malloc=yes`, `malloc_arena_max=4`, `max_plan_cache_entries=10000`, 기동 conf `malloc_trim_interval_in_secs=2`, `MALLOC_TRIM_THRESHOLD_=0`)**: 서로 다른 8-branch `UNION ALL` 질의 2,000개(4세션) -> 8초 유지 -> `cubrid plandump -d` -> 2초 간격 RSS 15회(`smoke/demo-c0af.log`). 첫 시도는 conf에 주기를 넣지 않고 기동 뒤 `SET`으로 2초를 줘서, 데몬이 기동 때 잡은 60초 대기를 마칠 때까지 trim이 없었다(설계대로, 측정에서 제외).

| 빌드 | 기동 직후 | 채운 뒤 | `plandump -d` 직후 | 그 뒤 | trim |
|---|---|---|---|---|---|
| `31a8e91c6` (2차) | 694,700 KB | 1,273,260 KB | 929,468 KB | 20초 동안 929,468 KB | 정점 기준 뒤 0회 |
| `c0af23dff` (head) | 844,672 KB | 1,424,256 KB | 1,081,524 KB | +14초에 843,888 KB | 채우는 중 마지막 trim(18:07:45, 기준 1,424,256 KB) 뒤 10라운드 건너뛰고 18:08:07 trim 38.4 ms |
| `c0af23dff` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` | 2,868,300 KB | 3,507,276 KB | 3,163,924 KB | +14초에 2,863,848 KB | 같은 순서, trim 43.3 ms |

  두 빌드의 기동 직후 RSS 차이는 conf 차이(이번 conf는 `log_buffer_size=256M`, `parallelism=24`)다. 비교는 빌드마다 기동 직후 값 대비로 읽는다. 세 번 실행 모두 서버 로그 assert 0건, `/data/core`에 해당 pid core 0개, 정지 후 남은 `cub_server`/`cub_master` 없음. `public` 사용자와 `-1` 거부는 2차와 같다.
- **glibc 2.28 프로브** (`probe/trim_probe.c` mode C, `K=11`: 10회 건너뛴 뒤 11번째 라운드 trim = head 조건, `MALLOC_TRIM_THRESHOLD_=0`, 16스레드 x 40 MB, 주기 1초 x 14라운드, 3회, `probe/run-r3-cap10.log`): 부하 도중 t=3 trim이 기준을 637/648/641 MB로 잡고, t=14 trim이 `637 -> 80`, `648 -> 91`, `641 -> 84 MB`(85.3/99.3/105.4 ms). 2차의 `31a8e91c6` 방식은 같은 프로브에서 639/639/643 MB에 머물렀다.

## Existing Comments

2차 인라인 4958220379에 작성자 답글 4959076293(상한 반영, 유휴 서버 150초 로그), 1차 스레드 4946009984에 답글 4959078312가 있다. 미응답 스레드 없음.
