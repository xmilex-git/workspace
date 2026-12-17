# PR #8848 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8848](https://github.com/CUBRID/cubrid/pull/8848)
**제목:** [CBRD-27791] Add zero-copy OOS read-ahead for serial heap scans
**작성자:** vimkim
**HEAD SHA:** `0fa652db67d505f8702a65baa6a342cdc8c8376f` (develop merge-base `7f707af0ce`)
**JIRA:** CBRD-27791 (Sub-task, Open, 첨부 없음) / 연관: CBRD-27788, CBRD-27785 (측정 배경), CBRD-26978 (부모)
**TC PR:** CUBRID/cubrid-testcases#4587 (`tc/pr-8848`, 변경 없음 draft) / CUBRID/cubrid-testcases-private-ex#5287 (변경 없음 draft)
**리뷰 일시:** 2026-12-15
**리뷰 결정:** 엔진 PR Request changes, review 6342952068, inline 4923087785 / 4923087797 (리뷰 세션 판단, P41) / TC PR 두 개 리뷰 없음 (변경 없음)

> **TL;DR** (Blocking): OOS 레코드가 하나도 없는 테이블도 가변 길이 컬럼만 있으면 직렬 heap scan이 모든 페이지의 slot을 한 번 더 훑어, 같은 쿼리가 명령어 +33%, wall time +23%(같은 바이너리의 read-ahead 끔 대비)로 느려진다. PR 본문은 non-OOS 테이블을 건너뛴다고 적었다. 정합성은 차등 실행 결과 차이 0줄로 문제 없다.

## Summary

- **변경 요약**: sector 순서 직렬 `S_HEAP_SCAN`이 앞으로 읽을 heap 페이지를 미리 fix해 OOS head 페이지 VPID를 모으고 `pgbuf_read_ahead` (posix_fadvise WILLNEED 힌트)로 넘긴다. 파라미터 `oos_read_ahead_pages`(기본 16, 0이면 끔).
- **주요 이슈**: 1) non-OOS 테이블의 페이지마다 도는 OOS 검사 (Blocking), 2) OOS가 될 수 없는 컬럼만 조건에 쓰는 쿼리의 빈 look-ahead (Non-blocking).
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)

1. `src/query/scan_manager.c` `scan_heap_oos_count_page` -- `armed` 상태에서 scan이 fix한 페이지마다 `heap_oos_page_has_oos_record`가 모든 slot을 훑는다. arming 조건(`scan_attr_cache_has_oos_candidate`)은 `is_fixed == 0`, 곧 가변 길이 컬럼 하나뿐이라 OOS 파일이 없는 일반 테이블(`VARCHAR(64)`)도 걸리고, OOS 레코드가 끝내 안 나오므로 스캔 끝까지 모든 페이지를 두 번 읽는다.
   ```c
   else if (ra->armed && heap_oos_page_has_oos_record (page_ptr))
   ```
   release SA, `t_plain(id INT, name VARCHAR(64))` 2M행, `SELECT COUNT(*) FROM t_plain WHERE name LIKE '%zz%'` 한 번당 instructions:u: base 0.757G, head 1.008G (+33%), head `oos_read_ahead_pages=0` 0.759G. perf record에서 `heap_oos_page_has_oos_record`, `heap_recdes_contains_oos`, `spage_get_record_type`가 head에만 늘어난 몫이다. wall time(5회 실행 합, 3회씩 교대, load 23-28/32코어): base 중앙값 0.321s (0.298-0.346), head 0.356s (0.355-0.407), head off 0.289s (0.275-0.290) -> head가 두 쪽과 범위가 겹치지 않는다. PR 본문의 "non-OOS 테이블은 건너뛴다"와 다르다.

### Non-blocking (should consider)

2. `src/query/scan_manager.c` `scan_heap_oos_read_ahead` -- OOS 테이블에서 조건이 OOS가 될 수 없는 컬럼만 읽을 때(`WHERE name = 'x'`), read-ahead가 enable된 뒤 매 window마다 heap 페이지를 한 번 더 fix하고 레코드마다 VOT를 읽지만 모은 VPID는 0개다. `t_oos(id, name VARCHAR(64), pad, doc)` 50k행 `SELECT COUNT(*) FROM t_oos WHERE name LIKE '%zz%'`: base 0.089G, head 0.115G (+28%), off 0.090G. wall time은 base 0.063s (0.056-0.070), head 0.075s (0.070-0.080), off 0.065s (0.056-0.072)로 범위가 겹쳐 Blocking 근거로 쓰지 않는다. JIRA 수행 목적의 "작은 컬럼만 읽을 때의 성능 이득도 유지한다"와 방향이 어긋난다.

## JIRA -> Engine PR

JIRA에 design.md / test.md가 없어 본문 Specification Changes 세 항목과 Triage의 목표를 기준으로 삼는다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 큰 값 조회의 cold 대기 감소 (목표) | PR 본문 링크의 작성자 측정(리팩터링 전 단계 7.220s -> 2.497s). 이 리뷰는 cold wall time을 재지 않았고, CS optdebug 차가운 버퍼에서 read-ahead 2246페이지(t), 1597페이지(파티션 tp) 힌트 발동만 확인 | 부분 (head 수치 없음) |
| 작은 컬럼 조회 이득 유지 | 작은 컬럼 조건 +28%, non-OOS 테이블 +33% 명령어 | 부분 (Finding 1, 2) |
| 불필요한 큰 값을 가져오지 않음 | 힌트만 낸다. 고정 컬럼 단락 평가 시 힌트 0 (unit test) | 충족 |
| 행 버전 값, 참조 위치 확인 | 값은 기존 경로로 읽는다. optdebug head/base 14개 쿼리 결과 차이 0줄 | 충족 |
| 동시 접근 제어, 실패/취소 시 자원 정리 | look-ahead watcher는 모든 출구에서 unfix, `ER_INTERRUPTED`만 전파. CS optdebug 로그에 assert/leak 없음 | 충족 |
| 미정: 모을 행/페이지 수, 메모리 상한 | PR이 16페이지 window, VPID 256개 스택 배열로 정함. JIRA Implementation은 TBD 그대로 | 부분 (JIRA 미갱신, 게시 안 함) |

판정: 정합성 항목은 충족, 성능 목표 하나가 Finding 1, 2로 부분.

## TC PRs

시나리오 출처는 PR Test Plan(unit test 6건)뿐이다(JIRA test.md 없음).

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 활성화, 비활성화, `LIMIT 1`, 고정 컬럼 단락, non-OOS, ALTER/상관 재스캔 | 엔진 PR `unit_tests/oos/sql/test_oos_sql_read_ahead.cpp`에만 있음. TC PR 두 개 변경 없음 | CTP TC 없음 |

TC PR #4587, #5287은 develop 대비 변경 파일 0개인 draft라 리뷰 대상 없음. 성능 기능이라 CTP 결과 차이가 없는 변경이며, TC 부재는 게시하지 않는다(P19).

## TLA+ Verification

해당 없음. 새 상태 `HEAP_SCAN_ID.oos_ra`는 스캔 하나(한 스레드)가 소유한다. 새 page fix는 스캔이 이미 쓰는 `heap_page_list_fix_next`(다음 페이지 전에 쥔 페이지를 놓음)를 watcher 하나로 부르고, 그 전에 스캔 페이지를 놓으며 `pgbuf_has_perm_pages_fixed`이면 건너뛴다. 한 번에 read latch 하나만 쥐고 쥔 채 기다리지 않는다. `pgbuf_read_ahead`는 develop에 이미 있는 fadvise 힌트다.

## Runtime Verification

- 빌드: gha-ci tarball. head `0fa652db67` debug(optdebug) libcubrid sha256 `010178ef63773f6a`, release `f7dc777e0c2fbaa2`; base `7f707af0ce` debug `a5bc4ece68e86037`, release `6320524ee3b43420`.
- CI(재사용): build debug/release, test_sql, test_medium, test_shell 통과(run 49260733517). TC ref `tc/pr-8848`(변경 없음).
- 명령어 수(release SA, 직렬, 5회 x 2라운드, csql 기동분 `SELECT 1` 빼고): 위 Finding 수치. 목표 쿼리 `WHERE doc = <5000B>` warm은 base 2.870G / head 2.909G (+1.4%).
- 정합성(optdebug): head/base SA에서 OOS 테이블(삭제 행, ALTER 후 두 repr, UPDATE로 바뀐 OOS, NULL), 파티션, 상관 서브쿼리, NL 조인, EXISTS, ROWNUM, LIMIT/OFFSET 14개 쿼리 결과 차이 0줄. CS optdebug 서버(port 1703, parallelism=1): 차가운 버퍼 read-ahead 발동 확인, head 기본값과 `oos_read_ahead_pages=0` 결과 차이 0줄, assert/core/leak 없음. `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` SA 변형도 결과 동일.
- wall time(이 호스트, 오케스트레이터 지시 76afe169: 측정 직전 1분 load 29.4 < 32코어): release SA, base/head/head off를 3회씩 교대, 한 번 = csql 한 프로세스에서 워밍업 1회 뒤 5회 합. 앞뒤 load 23.4-28.3. 원자료 `evidence/localwall-1.txt`, `evidence/pstat-r1.txt`.
- 확인 못 한 것: look-ahead 도중 `ER_INTERRUPTED` 경로(쿼리 취소 타이밍을 맞추지 못함), cold wall time(성능 서버 미사용).

## Existing Comments

| 작성자 | 위치 | 요지 | 답변 |
|---|---|---|---|
| greptile-apps | `scan_manager.c:6206` | look-ahead가 미래 페이지를 unconditional latch로 기다림 | 없음 (중복 코멘트 안 함) |
