# PR #9209 코드 리뷰 보고서 (r2, 증분)

**PR:** [CUBRID/cubrid#9209](https://github.com/CUBRID/cubrid/pull/9209)
**제목:** [CBRD-28866] Merge long runs already in order instead of sorting them on the normalized key
**작성자:** shparkcubrid
**HEAD SHA:** `f013921e9d8ff84849f170b3b4cbbfbe826f093b` (develop merge-base `3e155bab9e51`)
**JIRA:** CBRD-28866 (Correct Error, Develop, 담당 shpark) / 연관: CBRD-28360(회귀 원인), CUBRIDQA-1714(발견 경로)
**TC PR:** CUBRID/cubrid-testcases#5036 (`tc/pr-9209` 5ff733e126, r1의 5545cb7383과 파일 내용 같음) / CUBRID/cubrid-testcases-private-ex#5787 (빈 draft)
**리뷰 일시:** 2026-12-15
**리뷰 결정:** 엔진 #9209 Approve 6346599145 (f013921e9d), r1 인라인 스레드 답글 4925914919. TC #5036은 r1 Approve 유지(내용 변경 없음, 새 엔진 head에서 통과 확인). private-ex #5787 리뷰 없음

> **TL;DR** (Non-blocking): r1 지적(같은 키가 이어지는 오름차순 입력이 키 묶음마다 구간으로 끊김)은 `sort_run_find ()`가 앞쪽 같은 키를 건너뛴 뒤 방향을 정하도록 고쳐졌다. 성능 서버 wall time에서 보고자 질의가 develop 대비 -19.0%, 16bb2dccd 대비 -4.5%이고, 결과·optdebug 실행·CTP에 이상이 없다.

## Summary

- **변경 요약(r1 이후)**: 리베이스(3e155bab9e 위) + 커밋 1개(f013921e9d). `sort_nk_few_runs ()`는 표본 이웃 쌍의 순서 방향이 바뀐 횟수를 세어 16번을 넘으면 정규화 키(normalized key, 키를 바이트열로 만들어 radix 분배하는 CBRD-28358 정렬) 정렬로 간다. `sort_run_find ()`는 구간 첫 키와 같은 키들을 방향 결정 전에 흡수한다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

JIRA에 design.md / test.md 첨부는 없다. 기준은 Expected Result 하나다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 정렬 기반 GROUP BY가 16bb2dccd 대비 느려지지 않음 | 성능 서버 wall time(아래): NO_HASH_AGGREGATE COUNT(*) 16bb2dccd 0.716 s, develop 0.844 s, head 0.684 s. GROUP_CONCAT(DISTINCT v) 1.149 / 1.298 / 1.106 s. 대조(부분 해시) 0.779 / 0.780 / 0.786 s | 충족 |
| 회귀 원인 CBRD-28360 | PR Remarks에 원인 커밋 55ac243fe | 충족 |

같은 테이블의 ORDER BY는 develop 대비 -9.8%, 16bb2dccd 대비 +1.1%다. Expected Result는 GROUP BY만 다룬다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 오름차순 / 내림차순 구간 GROUP BY | #5036 Case 1, 2 | 통과 |
| 같은 키가 이어지는 구간(r2에서 바뀐 `sort_run_find ()` 경로) | #5036 Case 3 | 통과 |
| 순서 없는 입력(정규화 키 경로) | #5036 Case 4 | 통과 |
| ORDER BY / DISTINCT / 문자열 키 | #5036 Case 5, 6, 7 | 통과 |

TC 파일 두 개는 r1에서 본 5545cb7383과 sha256이 같다(리베이스만). 새 엔진 head optdebug에서 `cbrd_28866` 포함 287개 통과(Runtime Verification).

## TLA+ Verification

해당 없음. r2 커밋은 `sort_run_find ()`(한 스레드가 자기 버퍼의 슬롯 배열에서 구간을 찾음)와 `sort_nk_few_runs ()`(지역 변수만 쓰는 표본 판정)만 바꾸고, 스레드 사이에 공유하는 상태를 새로 쓰지 않는다. r1에서 본 `ovc_tree` 모음 경로는 바뀌지 않았다.

## Runtime Verification

- 빌드(모두 gha-ci tarball, GCC 8.3.1): head release e54ea5b64bae7693, develop 3e155bab9e release 9ed92e8ebd2471a9, 16bb2dccd release ad8dfd27ebead7c9, head optdebug 8ea39d2bdb5b52ce, develop optdebug 22c725055721e086(libcubrid.so sha256 앞 16자리).
- 성능 서버 perf-node0, run 20261215-154430-248(15:44-16:12, perf-node1 예약 없음, load 0.5-1.0). 표준 conf에 `sort_buffer_size=2M`, `parallelism=1`(보고자 조건). 150만 행 테이블 5종, CS 서버, 질의마다 워밍업 1회 뒤 5회, 빌드 순서를 돌린 4세션의 중앙값. 네 세션 범위는 모두 1% 안이다.

| 질의 / 입력 | 16bb2dccd | develop | head | head/develop |
|---|---|---|---|---|
| NO_HASH COUNT(*) / 보고자 | 0.716 | 0.844 | 0.684 | -19.0% |
| GROUP_CONCAT(DISTINCT) / 보고자 | 1.149 | 1.298 | 1.106 | -14.8% |
| ORDER BY / 보고자 | 1.534 | 1.720 | 1.551 | -9.8% |
| 부분 해시 COUNT(*) / 보고자(대조) | 0.779 | 0.780 | 0.786 | +0.7% |
| NO_HASH COUNT(*) / 키당 3행 오름차순(`t_cyc3`) | 0.747 | 0.691 | 0.675 | -2.4% |
| GROUP_CONCAT(DISTINCT) / `t_cyc3` | 1.180 | 1.091 | 1.075 | -1.5% |
| ORDER BY / `t_cyc3` | 1.566 | 1.526 | 1.529 | +0.2% |
| NO_HASH COUNT(*) / 작은 값·큰 값 교대 | 0.866 | 0.817 | 0.830 | +1.6% |
| ORDER BY / 교대 | 1.771 | 1.697 | 1.725 | +1.7% |
| NO_HASH COUNT(*) / 무작위 | 1.055 | 0.908 | 0.914 | +0.7% |
| ORDER BY / 무작위 | 1.873 | 1.711 | 1.731 | +1.2% |
| NO_HASH COUNT(*) / 100행 오름차순 구간 | 0.760 | 0.831 | 0.760 | -8.6% |
| ORDER BY / 100행 구간 | 1.633 | 1.702 | 1.648 | -3.2% |

- 교대·무작위·대조의 +0.7~1.7%: 같은 노드에서 timing과 따로 `perf stat -p <cub_server>`(5회, 2라운드)로 재면 instructions:u가 두 빌드에서 0.003% 안으로 같고(교대 COUNT 25.863G 대 25.864G) cycles만 +0.7~1.7%다. head가 develop과 같은 명령을 실행하므로 PR의 판정 로직이 아니라 코드 배치 차이로 본다. 보고자 COUNT(*)는 instructions 27.136G -> 21.971G(-19.0%).
- 정확성(이 호스트, CS optdebug, `sort_buffer_size=1M`, parallelism 1과 8): 40만 행 테이블 4종(키당 3행 오름차순, 오름·내림 블록 교대, 정렬 블록과 무작위 블록 교대, 같은 키 길이가 늘어나는 입력)에 GROUP BY, 문자열 GROUP BY, DISTINCT, UNION, ORDER BY ASC/DESC, 분석 함수, GROUP_CONCAT(DISTINCT) 40개 질의. head와 develop의 결과 줄이 두 설정 모두 0줄 다름. parallelism=8에서 ORDER BY 정렬 `parallel workers: 3`. assert와 core 없음.
- P30/P53: `just ctp sql _13_issues/_26_2h _36_guava/cbrd_27801 cbrd_27802 cbrd_27806 cbrd_27807 _37_huckleberry/cbrd_28360`, head optdebug, `tc/pr-9209` 5ff733e126: 287/287 통과, core 0(sql-20261215T070236Z-2546083). 첫 시도는 make_locale가 300초 무출력이라 hang 감시에 멈췄고(케이스 0개 실행), `CTP_HANG_SECS=1500`으로 다시 돌렸다.
- gha-ci run 49480577125(head f013921e9d): build 2종과 medium 통과, sql·shell은 리뷰 시점에 실행 중(판정 근거로 쓰지 않음).
