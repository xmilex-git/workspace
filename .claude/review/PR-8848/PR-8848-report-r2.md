# PR #8848 코드 리뷰 보고서 (r2, 증분)

**PR:** [CUBRID/cubrid#8848](https://github.com/CUBRID/cubrid/pull/8848)
**제목:** [CBRD-27791] Add zero-copy OOS read-ahead for serial heap scans
**작성자:** vimkim
**HEAD SHA:** `a02cc9a6ede6948244b08adb98c62bb17600d139` (r1 `0fa652db67` 이후 `3e9917bb9f` + develop 머지, merge-base `a121b471cc`)
**JIRA:** CBRD-27791 (Sub-task, Open, 첨부 없음) / 연관: CBRD-27788, CBRD-27785 (측정 배경), CBRD-26978 (부모)
**TC PR:** CUBRID/cubrid-testcases#4587 (`tc/pr-8848` `afec1fd22f`, 변경 0개 draft) / CUBRID/cubrid-testcases-private-ex#5287 (`d0ac6934af`, 변경 0개 draft)
**리뷰 일시:** 2026-12-17
**리뷰 결정:** 엔진 PR Approve, review 6388403376, inline 4959906832 (`heap_oos.cpp:2266`, Non-blocking, 리뷰 세션 판단 P41) / TC PR 두 개 리뷰 없음 (변경 없음)

> **TL;DR** (Non-blocking): r1의 두 지적(OOS 없는 표의 페이지별 slot 순회, 작은 컬럼 조건의 빈 선행 탐색)은 `3e9917bb9f`에서 고쳐져 명령어 수가 develop과 같아졌다. 남은 비용은 read-ahead가 켜진 뒤의 힌트 비용이다. 읽을 OOS 페이지가 디스크에서 이어져 있으면 커널 readahead가 이미 그 페이지를 읽는데도 힌트를 내므로, cold에서도 develop보다 +5.7% 느리다(OOS 컬럼 하나, 행 순서대로 적재). 이어진 구간에 힌트를 내지 않는 변형으로 이 손해가 사라지는 것을 측정했다.

## Summary

- **변경 요약**: 직렬 sector 순서 `S_HEAP_SCAN`이 대상 컬럼의 OOS(Out-of-row Overflow Storage, 큰 값을 heap 레코드 밖 페이지에 두는 저장 방식) 값을 실제로 읽으면 앞 heap 페이지를 조건부 latch로 미리 fix해 OOS head 페이지 VPID를 `pgbuf_read_ahead`(posix_fadvise WILLNEED 힌트)로 넘긴다. OS에 넘긴 페이지가 없는 창이 두 번 이어지면 16페이지부터 1024페이지까지 두 배씩 쉰다.
- **주요 이슈**: 연속 배치 OOS 표의 cold/OS 캐시 손해 (Non-blocking, 작성자가 물은 트레이드오프에 대한 답)
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. `src/storage/heap_oos.cpp:2266` `heap_oos_read_ahead_vpids` -- 창에서 모은 OOS 페이지가 한 구간으로 이어져 있어도 힌트를 내고, 그 창은 "OS에 넘긴 페이지 있음"으로 쳐서 쉬지 않는다. 그런 페이지는 develop에서도 커널 readahead가 읽는다. 그래서 OOS 컬럼 하나를 행 순서대로 넣은 표에서는 cold에서 얻는 것 없이 선행 탐색 비용만 남는다.
   ```cpp
   return pgbuf_read_ahead (thread_p, vpids, (int) (end - vpids));
   ```
   perf-node0, release, `data_buffer_size=256M`, `t_oos` 20만 행(doc 5000바이트) `WHERE doc = <5000B>` cold: develop 2.62s, head 2.77s(+5.7%, 4회 범위가 겹치지 않음), head off 2.60s. 정렬한 VPID가 한 구간이면 힌트 없이 0을 돌려주는 변형(`evidence-r2/variant.patch`, 로컬 release 빌드)은 같은 쿼리 cold 2.63s, OS 캐시 `SUM(CAST(BIT_LENGTH(doc) AS BIGINT))` 0.87s(head 0.925s, off 0.87s), heap Q4 OS 캐시 1.66s(head 1.715s, off 1.651s)이고, `perf_overflow_22000` cold는 3.64s(head 3.63s, off 28.2-29.9s)로 이득이 그대로다.

## 문제 판정

실제 문제 (r1 판정 유지). develop `3d41155f12` release에서 `perf_overflow_22000` `WHERE cold_1 = <7000B>` cold가 32.89s(디스크 2069MB 읽음), 같은 표를 OS 캐시에서 읽으면 1.775s다. OOS 페이지를 한 장씩 동기 읽기로 기다리는 시간이 대부분이다.

## JIRA -> Engine PR

JIRA에 design.md / test.md가 없어 본문 Specification Changes 세 항목과 Triage의 목표를 기준으로 삼는다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 큰 값 조회의 cold 대기 감소 (목표) | 틈 있는 배치(overflow Q4) 32.89s -> 3.68s, OOS 2개(heap Q4) 3.69s -> 3.53s, 연속 배치(`t_oos`) 2.62s -> 2.77s | 부분 (Finding 1) |
| 작은 컬럼 조회 이득 유지 | OOS 없는 표, OOS 표의 작은 컬럼 조건 모두 명령어 수 develop과 같음 | 충족 |
| 불필요한 큰 값을 가져오지 않음 | 힌트만 낸다. 내장 LOB 제외, 고정 컬럼 단락 평가 시 선행 탐색 0페이지 (unit test) | 충족 |
| 행 버전 값, 참조 위치 확인 | 값은 기존 경로로 읽는다. optdebug CS 14개 쿼리 head/develop 결과 차이 0줄 | 충족 |
| 동시 접근 제어, 실패/취소 시 자원 정리 | 선행 탐색은 `LK_FORCE_ZERO_WAIT`(기다리지 않고, 거절돼도 에러를 남기지 않는 대기 값)로 바쁜 페이지를 기다리지 않고 건너뛴다. 동시 UPDATE 400회 중 3회 결과 차이 0줄 | 충족 |
| 미정: 모을 행/페이지 수, 메모리 상한 | 16페이지 창, VPID 256개 스택 배열. JIRA Implementation은 TBD 그대로 | 부분 (JIRA 미갱신, 게시 안 함) |

판정: 정합성 항목은 충족, 성능 목표 하나가 배치에 따라 부분.

## develop 대비 달라지는 것

release CI 빌드 head `61f051e096`(= `a02cc9a6ed` + develop `3d41155f12`) 대 develop `3d41155f12`. 명령어 수는 이 호스트 SA, 시간은 perf-node0 SA 3-4회 교대 중앙값.

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| OOS 없는 표 `t_plain` 2M행 `name LIKE` 5회 | 5.111G | 5.114G (off 5.105G) | 해당 없음 (r1 +33% 해소) |
| OOS 표 작은 컬럼 조건 `t_oos` 50k행 5회 | 1.769-1.784G | 1.769-1.785G | 해당 없음 (r1 +28% 해소) |
| OOS 조건, 버퍼에 모두 있음 (q3/q4 2-5번째 실행) | 15.357G / 2.846G | 15.358G / 2.848G | 해당 없음 (휴지로 해소) |
| OOS 조회, 틈 있는 배치 cold (overflow Q4) | 32.89s | 3.68s | 예 (목표) |
| OOS 조회, OOS 2개 cold (heap Q4) | 3.69s | 3.53s | 예 |
| OOS 조회, 연속 배치 cold (`t_oos` q3 / q4) | 2.62s / 2.115s | 2.77s / 2.155s | 아니오 (Finding 1) |
| 버퍼에 없고 OS 캐시에 있음 (overflow / heap / `t_oos` q3 / q4) | 1.775 / 1.655 / 1.976 / 0.878s | 1.91 / 1.714 / 2.03 / 0.922s | 아니오. 엔진이 OS 캐시를 알 수 없어 생기는 힌트 비용 (작성자 질문). 연속 배치 몫은 Finding 1 변형에서 사라지고 overflow +8%는 남음 |
| `ROWNUM <= 30`처럼 일찍 끝나는 스캔 | ioread 21 | 27 | 아니오. 선행 탐색이 스캔이 닿지 않는 6페이지를 더 읽음, 크기가 작아 지적 안 함 |
| 새 파라미터 `oos_read_ahead_pages` | 없음 | 기본 16, 0이면 끔 (`PRM_HIDDEN`) | 예 |

## TC PRs

시나리오 출처는 PR Test Plan(unit test)뿐이다(JIRA test.md 없음).

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 활성화, 비활성화, `LIMIT 1`, 고정 컬럼 단락, non-OOS, OOS 표의 인라인 컬럼, 버퍼에 있을 때 휴지, 내장 LOB 제외, 바쁜 페이지 건너뛰기, ALTER/상관 재스캔 | 엔진 PR `unit_tests/oos/sql/test_oos_sql_read_ahead.cpp`, `unit_tests/oos/test_pgbuf_conditional_latch_server.cpp`에만 있음. TC PR 두 개 변경 없음 | CTP TC 없음 |

TC PR #4587, #5287은 develop 대비 변경 파일 0개인 draft라 리뷰 대상 없음. 결과가 바뀌지 않는 성능 기능이며, TC 부재는 게시하지 않는다(P19).

## TLA+ Verification

해당 없음. r2가 바꾼 공유 상태 접근은 선행 탐색의 page latch 요청 하나다. `heap_page_list_try_fix_next`는 thread의 대기 시간을 `LK_FORCE_ZERO_WAIT`로 바꿔 `pgbuf_fix`가 조건부 latch로 요청하게 하고, 거절되면 에러 없이(`pgbuf_latch_bcb_upon_fix`는 `LK_ZERO_WAIT`일 때만 `er_set`) 다음 페이지로 넘어간 뒤 대기 시간을 되돌린다. 스캔은 여전히 read latch를 한 번에 하나만 쥐고, 쥔 채 기다리지 않는다. 새 상태(`oos_value_read`, `idle_windows`, `rest_pages`, `rest_length`)는 스캔 하나의 attribute cache와 `HEAP_SCAN_ID`가 갖는다. 테스트 카운터 `heap_Test_ahead_fixes`는 `CUBRID_UNIT_TEST_ENABLED` 빌드에만 있다.

## Runtime Verification

- 빌드(gha-ci run 50006937153 tarball): head `61f051e096` debug libcubrid sha256 `0b3b77ab1a1bef1b`, release `4902ce7ef031dd2f`; develop `3d41155f12` debug `35dcd8b6b6ee4b3d`, release `bf4de7aa08bc83ac`. CI 머지 커밋이라 develop 쪽도 `3d41155f12`로 맞췄다.
- 명령어 수(이 호스트, release SA, 직렬, `perf stat -e instructions:u`, 2-3회): 위 표. 첫 실행(버퍼 비어 있고 OS 캐시에 있음)만 떼면 head가 q3 +42M(쿼리 몫 2.82G의 +1.5%), q4 `SUM(BIT_LENGTH(doc))` +40M(0.32G의 +12%).
- wall time(perf-node0, run `20261217-172851-248`, 다른 노드 예약 없음, load 0.4-1.1): release SA `data_buffer_size=256M`, develop / head / head off 교대. cold는 볼륨 파일을 `dd iflag=nocache count=0`으로 OS 캐시에서 내린 뒤 1문장(디스크 1329-2090MB 읽음), OS 캐시는 볼륨을 읽어 둔 뒤 3문장 중 2-3번째. 표는 작성자 `fixture.sql`(`perf_heap_14500`, `perf_overflow_22000` 각 10만 행)과 `t_oos` 20만 행. 원자료 `evidence-r2/perf-bench-r2.txt`.
- 정합성(optdebug CS, port 1709/1710, `data_buffer_size=16M`, `parallelism=1`): r1의 14개 쿼리 head/develop 결과 차이 0줄, head off도 0줄. 같은 14개 중 read-ahead 힌트 18,684페이지(statdump 누적). 동시 UPDATE(`UPDATE t SET tag = tag WHERE MOD(id, 3) = 0` 400회)와 겹친 3회도 0줄. 쿼리별 새 서버 trace에서 ioread는 q6(`ROWNUM <= 30`) 21 -> 27 말고 같고, fetch는 heap 페이지 수만큼 늘었다(선행 탐색 fix).
- 메모리 검사: head optdebug 설치 사본 `use_system_malloc=yes`, 서버와 csql에 `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`. 14개 쿼리 단독과 동시 UPDATE 겹침 모두 결과 차이 0줄, 힌트 35,181페이지, 서버 로그 assert/손상 0건, core 0개.
- 변형 비교(perf-node0 같은 run, 3회 교대): 이 호스트에서 같은 툴체인으로 빌드한 head `a02cc9a6ed` libcubrid `6852595cee5a4462`과 변형 `ce5726d8fb35873d`(head + `variant.patch`, 빌드 뒤 worktree 되돌림). 로컬 head cold `t_oos` q3 2.77s는 CI head와 같다. 원자료 `evidence-r2/perf-bench-variant.txt`.
- 확인 못 한 것: look-ahead 도중 `ER_INTERRUPTED` 경로(r1과 같음).

## Existing Comments

| 작성자 | 위치 | 요지 | 답변 |
|---|---|---|---|
| vimkim | `scan_manager.c:6345` 4959070473 | OS 캐시에만 있는 경우 +5.5% 손해가 cold 이득과 맞바꿀 만한지 의견 요청 | 이번 리뷰 본문에서 답함 |
| hornetmj | `scan_manager.c:6345`, `test_oos_sql_read_ahead.cpp:216` | 성능 측정 요청, 건너뛰기 시험 | 작성자 답변 있음, hornetmj 쪽 확인 대기 |
