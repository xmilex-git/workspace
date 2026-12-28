# PR #8937 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8937](https://github.com/CUBRID/cubrid/pull/8937)
**제목:** `[CBRD-28201] With parallelism=1, uncorrelated subqueries and UNION branches without a PARALLEL hint run on a parallel worker`
**작성자:** xmilex-git
**HEAD SHA:** `783dfe29d2568cc57a77854c5e1f410d90ecb606` (develop merge-base `132b68bc7f0fbcc6b3d02e2564f8a058c0c03e62`)
**JIRA:** CBRD-28201 (Correct Error, Develop) / 연관: CUBRIDQA-1714, CBRD-26104, CBRD-26947
**TC PR:** CUBRID/cubrid-testcases#4713 (`tc/pr-8937` `d6caf4fef7`, 빈 draft) / CUBRID/cubrid-testcases-private-ex#5443 (`tc/pr-8937` `2b852c867b`, 빈 draft)
**리뷰 일시:** 2026-12-06
**리뷰 결정:** 엔진 PR Approve 권고 / TC PR #4713 닫기(변경 없음) / TC PR #5443 shell 회귀 TC 추가 또는 닫기 필요 (본인 PR 로컬 리뷰, 미게시)

> **TL;DR** (Non-blocking): 엔진 변경 한 줄은 `parallelism=1` 무힌트 부질의 병렬 실행 결함을 정확히 막고 A/B 검증(base 7건 실패 -> head 18/18 통과)과 gha-ci 전 스위트를 통과했다. 다만 두 TC PR이 모두 빈 draft 상태여서 `test.md`가 명시한 shell 회귀 TC가 `tc/pr-8937`에 커밋되지 않았고, 머지 전 TC 추가 또는 빈 draft 정리가 필요하다.

## Summary

- **변경 요약**: `src/query/parallel/px_parallel.cpp:154-155`의 `parallel_type::SUBQUERY` 무힌트 분기가 `MIN (auto_degree, parallelism)` 대신 `parallelism >= start_degree` (2) 일 때만 1, 아니면 0을 돌려주게 고쳤다.
- **주요 이슈**: 엔진 코드 결함 없음. 비차단 1건 - `cubrid-testcases-private-ex#5443`이 빈 draft라 `CBRD-28201` 회귀 shell TC가 아직 없다.
- **확인 필요 사항**: 없음.

---

## Findings

### Non-blocking (should consider)

- `CUBRID/cubrid-testcases-private-ex#5443` (`tc/pr-8937` `2b852c867b`, 0 files changed) - JIRA `test.md`는 `shell/_06_issues/_26_2h/cbrd_28201/cases/cbrd_28201.sh`에 T1~T9를 두라고 적었으나 두 TC PR 모두 봇 초기화 커밋만 있는 빈 draft로 남아 있어 회귀 방지 자동 테스트가 없고 `Check TC PRs` 게이트도 막혀 있다. 머지 전 shell TC를 `tc/pr-8937`에 넣거나 QA 후속 등록으로 돌릴 경우 빈 draft TC PR 두 개를 닫아야 한다.

## JIRA -> Engine PR

CBRD-28201의 Expected Result 6건과 `design.md` 변경 1건이 모두 구현되고 런타임 증거로 확인됐다(`design.md` 미정 항목 없음).

| 항목 | PR 상태 | 판정 |
| --- | --- | --- |
| Expected 1: `parallelism` 0/1 + 힌트 없음 -> 부질의 포함 모든 병렬 연산 직렬 (`parallel workers` 없음) | `px_parallel.cpp:155`가 `0`을 반환해 `qexec_execute_mainblock_internal` (`query_executor.c:26683`, `SERVER_MODE` (서버 프로세스 빌드 모드) 전용)이 워커를 예약하지 않고 `executed_parallelism = 0` 경로로 간다. Step 3c A/B에서 base 7 NOK -> head 18/18 OK 확인 | 충족 |
| Expected 2: 본질의 `PARALLEL(2)` 이상 -> `parallelism` 0/1 이어도 켜짐(`parallel workers: 2`), `PARALLEL(0/1)` -> 꺼짐 | `px_parallel.cpp:157-166` 분기 유지. Step 3c T3(`p=1`), T3b(`p=0`), T4, T8 통과 | 충족 |
| Expected 3: 부질의 안 `PARALLEL` 힌트 -> 그 부질의 스캔/정렬만 제어, 부질의 병렬 실행 무관 | 최상위 `XASL` (실행 질의 계획 트리)의 `xasl->parallelism`만 읽는 구조 유지. Step 3c T6, T7 통과 | 충족 |
| Expected 4: `parallelism >= 2` + 힌트 없음 -> 부질의 병렬 켜짐(`parallel workers: 2`) | `parallelism >= start_degree` 분기가 `auto_degree` (1) 반환. Step 3c T5a, T5b 통과 | 충족 |
| Expected 5: CPU 코어 <= 2, `sysop` (트랜잭션 내부 짧은 원자 시스템 작업) 내부, 워커 예약 실패 -> 직렬 유지 | `px_parallel.cpp:111-121`, `query_executor.c:26693-26699` 무변경 | 충족 |
| Expected 6: 스캔, 해시 조인, 머지 조인, 정렬 병렬 수준 무변경 | `SUBQUERY` 외 `compute_parallel_degree` 분기 및 타 `PRM_ID_PARALLELISM` 호출처 무변경, gha-ci 전 스위트 통과 | 충족 |
| `design.md`: `px_parallel.cpp` `SUBQUERY` 무힌트 분기 1줄 변경 | `src/query/parallel/px_parallel.cpp:154-155`가 설계 코드와 일치 (`parallelism`은 `system_parameter.c:5172` 하한 0, `call_once`에서 `>= 0` assert로 `(UINT32)` 캐스트 안전) | 충족 |

연관 이슈: `CUBRIDQA-1714`가 보고한 `parallelism=1` 기준선 내 `parallel workers: 2` 혼입을 이 PR이 해소한다. `CBRD-26104`의 본문 최종 스펙과 2026-11-04 댓글 1번("parallelism=1에서도 켜짐")은 이 수정과 반대이며, `CBRD-28201` 티켓 본문에 develop 머지 시 함께 고친다고 명시돼 있다. `CBRD-26947`은 해시 조인의 `parallelism=1` assert 수정으로 이미 Closed 상태다.

**판정:** 충족

## TC PRs

`test.md`의 시나리오 T1~T9는 모두 문서화돼 있고 Step 3c adhoc shell A/B로 실행 확인했으나, 두 TC PR에는 아직 커밋된 변경 파일이 없다.

| 시나리오 | 근거 | 판정 |
| --- | --- | --- |
| T1: `parallelism=1`, Q1~Q3 (`UNION ALL`, 파생 테이블 2개, `INTERSECT`) 직렬 | JIRA `test.md`, Step 3c A/B (base NOK -> head OK; `UNION` distinct, `DIFFERENCE`, 최상위 `UNION ALL` 추가 확인) | 통과 |
| T2: `parallelism=0`, Q1~Q3 직렬 (T1과 동일) | JIRA `test.md`, Step 3c A/B (base/head OK) | 통과 |
| T3: `parallelism=1`, Q5 본질의 `PARALLEL(2)` -> `UNION` `parallel workers: 2` | JIRA `test.md`, Step 3c A/B (base/head OK; `parallelism=0` T3b도 OK) | 통과 |
| T4: `parallelism=1`, Q4 본질의 `PARALLEL(1)` -> 직렬 | JIRA `test.md`, Step 3c A/B (base/head OK) | 통과 |
| T5: `parallelism=2`, Q1/Q2 양성 대조 -> `UNION`/`SUBQUERY` `parallel workers: 2` | JIRA `test.md`, Step 3c A/B (base/head OK) | 통과 |
| T6: `parallelism=1`, Q6 부질의 내 `PARALLEL(2)` -> `UNION` 직렬, `SCAN` `parallel workers: 2` | JIRA `test.md`, Step 3c A/B (base NOK -> head OK) | 통과 |
| T7: `parallelism=4`, Q7 부질의 내 `PARALLEL(0)` -> `UNION` `parallel workers: 2`, `SCAN` 직렬 | JIRA `test.md`, Step 3c A/B (base/head OK) | 통과 |
| T8: `parallelism=4`, Q8 본질의 `PARALLEL(0)` -> `UNION` 직렬 | JIRA `test.md`, Step 3c A/B (base/head OK) | 통과 |
| T9: T1~T8 전 조합 결과 동일 | JIRA `test.md`, Step 3c A/B (Q1/Q4~Q8 `2200 219935400`, Q2 `100 220000`, Q3 `10 4570`, `UNION` `1000 499500`, `DIFFERENCE` `9 4363`) | 통과 |

TC PR 파일 검토: `CUBRID/cubrid-testcases#4713` (`d6caf4fef7`)과 `CUBRID/cubrid-testcases-private-ex#5443` (`2b852c867b`) 모두 변경 파일이 없는 빈 draft다. `parallelism`은 비동적 서버 파라미터라 `cubrid-testcases` (sql) 변경 대상은 아니며, `cubrid-testcases-private-ex` (shell) 쪽은 위 Non-blocking 항목대로 머지 전 회귀 TC 추가 또는 빈 draft 종료가 필요하다.

**판정:** 시나리오 검증 충족, TC PR 미작성 (Non-blocking 1건)

## TLA+ Verification

**판정:** 해당 없음

- **diff 근거 (ADR 0082, P39):** diff는 `src/query/parallel/px_parallel.cpp:154-155` 한 줄뿐이다. 단일 스레드에서 `std::call_once` 초기화 뒤 불변인 `static int parallelism`과 로컬 상수 `start_degree` (2)를 비교해 `0` 또는 `1`을 돌려주는 순수 임계값 판정이며, latch, lock, mutex/atomic, MVCC/vacuum, 워커-리더 공유 자료, page buffer, WAL/recovery, 스레드 간 상태 기계, 공유 캐시 어느 쪽도 바꾸지 않는다. `parallelism=1` 무힌트 경로는 이미 `parallelism=0`이 타는 기존 직렬 경로(`executed_parallelism = 0`)로 합류한다.
- **참고:** 작성자가 ADR 0082 이전(2026-12-04)에 만든 결정표 모델 `docs/tla/CBRD-28201/` (`SubqueryDegree.tla`)이 저장소에 있고 `design.md`에 `RESULT: OK`가 기록돼 있다.

## Runtime Verification

- **재사용한 gha-ci 증거** (엔진 head `783dfe29d2`, TC 브랜치 `tc/pr-8937`):
  - run `47300237972` (`/run all`, `tc_sha` `6d20fc2c` / `ff5715ce`): `build (debug)` (optdebug, assert 활성 빌드) PASS, `build (release)` PASS, `test_medium` PASS (975/975), `test_sql`/`test_sql_by_cci` 3 NOK, `test_shell` 13 NOK.
  - run `47499532362` (`/run rerun 47300237972`, `tc_sha` `d6caf4fef7` / `2b852c867b`): `test_medium` PASS, `test_shell` PASS (재실행 13/13 통과).
  - run `47507045914` (`/run sql sql_by_cci`, `tc_sha` `d6caf4fef7`): `build (debug)` PASS, `build (release)` PASS, `test_sql` PASS (17,990/17,990), `test_sql_by_cci` PASS (17,990/17,990).
- **리뷰 중 신규 실행** (컨테이너 `just ctp shell`, adhoc 케이스 `_99_review_adhoc/cbrd_28201`, T1~T9 + `UNION` distinct + `DIFFERENCE` + 최상위 `UNION ALL` + `parallelism=0` `PARALLEL(2)` 총 18개 판정, 데이터 200,000행 x 2테이블, cores 0):
  - merge-base `132b68bc7f` (optdebug CI tarball, `libcubrid.so` sha256 `14efef304e5a18d7a201150dc39a7ece7521961f21545a05f4ba7df9026fefb2`, `testcases@as-is`): **FAIL (11 OK / 7 NOK)** - `parallelism=1` 무힌트 6건(`UNION ALL`, 파생 테이블 2개, `INTERSECT`, `UNION`, `DIFFERENCE`, 최상위 `UNION ALL`)과 부질의 내 `PARALLEL(2)` 1건(`T6`) 모두 `parallel workers: 2`로 실패.
  - PR head `783dfe29d2` (optdebug CI tarball, `libcubrid.so` sha256 `9ca699bb751ac6a45663589896e1d24c9dc648665d8d1580afe1bf923c4d4748`, `testcases@as-is`): **PASS (18 OK / 0 NOK)** - 전 시나리오 trace와 결과 행 일치.
- **develop drift 확인 (P1):** `132b68bc7f..origin/develop` 구간에서 `src/query/parallel/px_parallel.cpp` 및 `px_parallel.hpp` 변경 0건.
