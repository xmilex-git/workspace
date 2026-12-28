# PR #9157 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9157](https://github.com/CUBRID/cubrid/pull/9157)
**제목:** [CBRD-28837] Keep the outer scan parallel when a correlated derived table or subquery runs a hash join
**작성자:** HyunukLee (draft)
**HEAD SHA:** `e32df6520376438bfce69a725d351f9b90c3d970` (develop merge-base `16bb2dccdc`)
**JIRA:** CBRD-28837 (Correct Error, Analysis, 담당 hulee) / 연관: CBRD-28345 (원인 커밋 19d436cc4), CBRD-27205
**TC PR:** CUBRID/cubrid-testcases#4977 (`tc/pr-9157` 64b29fe97) / CUBRID/cubrid-testcases-private-ex#5726 (변경 파일 없음)
**리뷰 일시:** 2026-12-11
**리뷰 결정:** 엔진 PR APPROVE (Non-blocking 인라인 1) / cubrid-testcases#4977 COMMENT (인라인 1) / private-ex#5726 리뷰 없음(변경 파일 없음)

> **TL;DR** (Non-blocking): 바깥 스캔 병렬 복원은 JIRA Q1~Q3 모두 맞고 결과도 develop 직렬과 같습니다. 다만 워커가 돌린 dptr 해시 조인은 SHOW TRACE의 `HASH BUILD`/`hash_probe` 수치가 0으로 나오고 `RUNTIME FILTER` 줄이 빠집니다(질의 결과는 그대로). 이 PR이 연 경로에서 생기므로 이 PR 안에서 `xasl_merge_stats ()`를 고쳐 달라고 요청합니다.

## Summary

- **변경 요약**: `px_scan_checker`가 dptr/부질의 안 해시 조인(HASHBUILD_PROC + hash probe 스펙)을 "워커가 실행할 수 없음"으로 읽던 세 곳을 풀고, 그 게이트를 블록 자신의 구동 스캔에만 적용하는 `check_own_hash_join ()`으로 옮김.
- **주요 이슈**: 워커가 돌린 dptr 해시 조인의 trace 통계 누락(진단 출력, TLA+ H1, 런타임 재현).
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. `src/xasl/xasl_iteration.cpp` `xasl_merge_stats ()` (호출: `px_scan_trace_handler.cpp` `merge_xasl_tree ()`) - 워커 클론이 끝날 때 리더 XASL로 합치는 통계는 `xasl_stats`와 `spec_list->s_id.scan_stats`뿐이고, `proc.hashbuild.stats`(build 행 수, method, runtime filter 수치)와 `s.hash_probe_node.stats`는 옮기지 않음 -> 리더의 HASHBUILD 노드는 실행된 적이 없으므로 SHOW TRACE가 빈 통계를 출력함. 이 PR 전에는 이 모양이 직렬이라 develop에서는 나오지 않음. 질의 결과는 바뀌지 않으므로 P41에 따라 Non-blocking(리뷰 세션 판단); TLA+ 후보 수정 cfg `fix-merge`(해시 통계도 같은 mutex 아래 병합) 통과.
   - JIRA Q1, debug 빌드 CS: develop dd84074ab8(직렬) `HASH BUILD #1 (... rows: 4, method: memory)` + `RUNTIME FILTER (keys: 4, rows: 500, dropped: 499)` + `SCAN (hash_probe: #1), (... readrows: 1, readkeys: 1, rows: 4)` / PR e32df65203(병렬 4) `HASH BUILD #1 (... rows: 0, method: memory)`, `RUNTIME FILTER` 줄 없음, `hash_probe (... readrows: 0, readkeys: 0, rows: 0)`.
   - runtime filter 자체는 워커에서 동작함: 6000행 Q1 50회 `perf record`에서 `eb_rtf_kid` 샘플이 워커 스레드 4개에 각 530~568개. 빠지는 것은 trace뿐.
   - TC #4977 answer에도 이 상태가 들어 있음: 병렬 trace에 `RUNTIME FILTER` 없음, Case 5 워커 build는 spill해도 `method: memory`, cases 45행 주석 "rows 0 으로 찍히므로".

## JIRA -> Engine PR

기준: Expected Result가 JIRA repro 조건에서 성립하고, design.md 변경과 미정 항목이 반영됨.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Q1 바깥 스캔 병렬, 결과 1200 / 5580600 | PR 빌드 `parallel workers: 4`, 결과 같음 | 충족 |
| Q2 바깥 스캔 병렬, 결과 300 | `parallel workers: 4`, 결과 같음 | 충족 |
| Q3 바깥 스캔 병렬, 결과 300 / 1200 | `parallel workers: 4`, 결과 같음 | 충족 |
| design.md / test.md | 첨부 없음(QA 등록 이슈) | 해당 없음 |

CBRD-28345는 원인 커밋이고, 같은 결함을 다루는 다른 이슈는 없음. 판정: 충족(찾은 사항 1은 Expected Result 밖의 trace 출력).

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| Q1 상관 dptr 안 inner 해시 조인 | #4977 Case 1 | 통과 |
| LEFT OUTER (NULL 패딩) | Case 2 | 통과 |
| 해시 조인 2단 | Case 3 | 통과 |
| GROUP BY / ORDER BY | Case 4 | 통과 |
| build spill | Case 5 | 통과 |
| Q2 WHERE 상관 부질의 안 파생 테이블 | Case 6 | 통과 |
| Q3 상관 dptr 안 비상관 파생 테이블 | Case 7 | 통과 |
| probe 키 세션 변수 / ON의 비PE SP / build 키 비PE SP -> 직렬 | Case 8~10 | 통과 |
| 바깥 블록 자신의 `no_parallel_hash_join` -> 직렬 | `cbrd_28345_slot_spill_reversal` Case 4(기존) | 통과 |
| SEMI/ANTI, build가 파생 테이블, 빈 build/probe, 오류 전파, runtime filter 꺼짐 | PR 본문 로컬 배터리만, TC 없음 | 미포함(게시 안 함, P19) |

파일 검토: case마다 answer 있음, 헤더 주석에 `;` 없음. `.answer_cci` 없음은 정수 집계뿐이라 해당 없음. private-ex #5726은 변경 파일이 없음. 판정: 시나리오는 통과. answer가 해시 통계 누락 상태의 trace(병렬 trace에 `RUNTIME FILTER` 없음)를 굳히고 있어, 찾은 사항 1 수정 뒤 answer(병렬 trace의 `RUNTIME FILTER` 줄, Case 5 method)와 45행 주석을 다시 맞춰야 함.

## TLA+ Verification

TLA+ 검증: 통과 - `.claude/review/PR-9157/tla/dptr-hashjoin/`
- 속성: C0 바깥 스캔 병렬(JIRA Expected) TLC 통과, IndInv 귀납성 Apalache / C5 세션 변수, 비PE SP, 바깥 블록 직렬 해시 조인은 직렬(PR 본문, TC Case 8~10) TLC 통과, Apalache / C1 행마다 결과가 gather에 한 번(JIRA 값) TLC 통과, Apalache / C2 build state, RTF 목록은 할당한 워커가 해제하고 join 시점 잔여 없음(PR 본문, AGENTS.md) TLC 통과, Apalache / C3 풀로 돌아간 클론은 깨끗함(CBRD-27484) TLC 통과, Apalache / C4 병렬 SHOW TRACE가 build를 보고(CBRD-28345 trace 형식): 범위 축소, 출처 review session judgment (P41) - 반례가 질의 결과를 바꾸지 않음. head 병합은 `mutant-merge-scan-only`로 위반 확인, 후보 수정 `fix-merge` 통과 -> 찾은 사항 1 / L1 질의 종료 liveness TLC 통과. TLAPS 요청 없음.
- 결함: 없음(C4 반례 H1은 위 범위 축소로 찾은 사항 1, 런타임 재현: Q1 trace `rows: 0`, trace run의 `WMerge` 이벤트 모두 `hs=0`).
- mutant: 10개 모두 위반 검출(`base`, `no-during`, `no-probe-key`, `no-own-hj`, `dup-take`, `leader-clears`, `no-clear-start`, `no-clear-finalize` x2, `merge-scan-only`) / 살아남은 mutant 없음. 코드 mutant(P90): `no-during` -> TC Case 9 `Error:-21019`와 `parallel-query` 스레드 코어, `no-own-hj` -> `cbrd_28345_slot_spill_reversal` NOK, `no-probe-key` -> 결과 변화 없음(dptr 루트의 `check<false> (arg)` -> `sibling_check`가 probe 키를 한 번 더 봄, 모델 mutant는 두 자리를 함께 제거).
- 경계: 워커 2, 클론 3, 행 3, 모양 5; scale 워커 3, 클론 4, 행 4; IndInv 귀납성은 Apalache로 NR = 3 고정(역할 집합 고정); liveness는 TLC 경계 안에서만. 체커는 모양 5종의 결정표로 모델함.
- trace validation: 수용 3건(정상 24 이벤트, probe 오류 16, build 오류 13), 거부 2건(attach-before-build, retire-before-merge). 계측 빌드 e32df65203 + 68줄.
- 반례: C4 반례 H1(범위 축소, 찾은 사항 1). Apalache CTI 2건은 IndInv 보강으로 해소. 최종 `RESULT: OK`, run `.git_ignored_dir/scratch/tla/dptr-hashjoin-20261211-161400-1317462`(축소 전 run `dptr-hashjoin-20261211-160607-1258590`은 `RESULT: FAILED (1)`).

## Runtime Verification

- 빌드: PR head e32df65203 로컬 optdebug(`libcubrid.so` sha256 7c382dbeb6ca...), merge-base 16bb2dccdc gha-ci debug tarball(77249eb69f6d...), develop dd84074ab8 gha-ci debug(재현 비교), 계측 빌드(e32df65203 + TLATRACE 68줄, TLA+ 전용).
- JIRA repro(CS, `test_mode=yes`): develop Q1~Q3 직렬 / PR 병렬 4, 결과 3건 모두 같음. 대조(NL)는 양쪽 병렬.
- 추가 모양: dptr 안 `parallel(4)` 힌트, dptr 안 `no_parallel_hash_join` -> PR에서 바깥 병렬, 결과 같음. develop에서도 dptr 안 `no_parallel_scan`, `parallel(0)`은 바깥 병렬을 막지 않음(힌트는 그 블록에만 걸림).
- 중첩 병렬: dptr은 `process_xasl_node_recursive_force_cannot_parallel (x, true)`로 `parallelism = 1`, 모든 스펙 `NO_PARALLEL_SCAN`. regu 연결 부질의는 build 스펙 `NO_PARALLEL_SCAN`, `XASL_HASH_PROBE_EXCHANGE_ELIGIBLE` 해제. probe exchange와 Phase 2 병렬은 그 플래그 없이는 시작하지 않음. 판정은 코드 근거. 데이터가 작아(바깥 300행, build 4행) 런타임 탐침만으로는 갈리지 않음.
- 메모리 검사: `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`로 Q1~Q3 + 탐침 + 6000행 Q1 5회, 결과 차이 0줄, assert/tracker 0건.
- CTP (`just ctp`, `PR=9157`, optdebug): `_13_issues/_26_2h` head 261/262(`sql-20261211T063711Z-932271`), merge-base 260/262(`sql-20261211T063710Z-932175`). `cbrd_28837` base NOK(16줄 차이, 그중 7줄 `parallel workers`) -> head OK. `cbrd_28680`은 양쪽 NOK(`select * ... natural join ... order by 1, 4`가 `-494`, merge-base 뒤 갱신된 answer, PR 무관). `_36_guava/cbrd_27205`, `cbrd_28345` head 5/5(`sql-20261211T063711Z-932412`). 코어 0.
- CI: build(debug/release) 통과. medium NOK 3건(`6670`, `num_minmax`, `test_to_number_QA`)은 diff가 닿지 않는 경로, sql/shell은 진행 중 -> 판정 근거로 쓰지 않음(P40).
- 워커마다 build를 반복하는 비용(워커 N개가 각자 build, 메모리 최대 N x `max_hash_list_scan_size`)은 CBRD-28345 이전 동작으로 돌아간 것이라 지적하지 않음. 성능은 재지 않음.
