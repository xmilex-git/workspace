# PR #9157 코드 리뷰 보고서 (r2, 증분)

**PR:** [CUBRID/cubrid#9157](https://github.com/CUBRID/cubrid/pull/9157)
**제목:** [CBRD-28837] Keep the outer scan parallel when a correlated derived table or subquery runs a hash join
**작성자:** HyunukLee (draft)
**HEAD SHA:** `b965baeaeeeb200722a6fa0de75d719bf4af0ea2` (develop merge-base `762e829c8e`); r1 이후 새 커밋 `44f8dc851c`(해시 통계 병합) + develop 병합
**JIRA:** CBRD-28837 (Correct Error, Analysis, 담당 hulee) / 연관: CBRD-28345 (원인 커밋 19d436cc4)
**TC PR:** CUBRID/cubrid-testcases#4977 (`tc/pr-9157` 0180977fb0, r1 이후 answer 갱신) / CUBRID/cubrid-testcases-private-ex#5726 (변경 파일 없음)
**리뷰 일시:** 2026-12-14
**리뷰 결정:** 엔진 PR 새 리뷰 없음(r1 APPROVE 6294604431 유지) + 스레드 4884447332 답글 / TC #4977 APPROVE(0180977fb0) + 스레드 4884447525 답글 / private-ex #5726 리뷰 없음 / 병렬 trace의 "가장 큰 마지막 실행" 의미는 코멘트 안 함 (orchestrator 확인 2026-12-14). 게시 2026-12-14: 엔진 답글 4908797928, TC #4977 APPROVE 6325272335 + 답글 4908798143

> **TL;DR** (Non-blocking): r1에서 요청한 해시 통계 누락은 `44f8dc851c`로 고쳐졌습니다. 워커가 돌린 dptr 해시 조인의 `HASH BUILD` / `RUNTIME FILTER` / `hash_probe` 줄이 직렬 trace와 같은 값을 보이고, 캐시된 플랜을 다시 실행해도 앞 실행의 값이 남지 않습니다. 새로 막을 지적은 없습니다.

## Summary

- **변경 요약**: `xasl_merge_stats ()`가 probe 스펙 노드에서 클론의 build 통계와 probe 통계를 한 쌍으로, 비교해서 큰 쪽(build rows -> filter keys -> probe rows ...)을 리더로 옮기고, `qexec_clear_xasl ()`의 최종 정리가 두 통계를 지움.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

기준: Expected Result가 JIRA repro 조건에서 성립하고, design.md 변경과 미정 항목이 반영됨.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Q1 바깥 스캔 병렬, 결과 1200 / 5580600 | head 빌드 `parallel workers: 4`, 결과 같음 | 충족 |
| Q2 바깥 스캔 병렬, 결과 300 | `parallel workers: 4`, 결과 같음 | 충족 |
| Q3 바깥 스캔 병렬, 결과 300 / 1200 | `parallel workers: 4`, 결과 같음 | 충족 |
| r1 요청: 병렬 trace에 dptr 해시 통계 | Q1~Q3 병렬 trace의 해시 줄이 `parallel(0)` 직렬과 값까지 같음 | 충족 |
| design.md / test.md | 첨부 없음(QA 등록 이슈) | 해당 없음 |

판정: 충족.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| Q1~Q3, LEFT OUTER, 2단, GROUP BY/ORDER BY, spill, 직렬 유지 모양 | #4977 Case 1~10(r1 판정 그대로) | 통과 |
| 병렬 trace의 해시 통계(r1 요청) | #4977 0180977fb0: Case 1·3·4·6·7 `RUNTIME FILTER` 줄, Case 5 `method: hybrid` + spill 줄 | 통과 |
| 캐시된 플랜 재실행 시 앞 실행 값 없음 | PR 본문/답글의 로컬 확인만, TC 없음 | 미포함(게시 안 함, P19) |

파일 검토: 갱신된 answer가 수정 빌드 출력과 맞고(head 빌드 CTP OK), 44-45행 주석은 새 동작을 설명하며 `;`가 없음. private-ex #5726은 변경 파일이 없음. 판정: 통과.

## TLA+ Verification

TLA+ 검증: 통과 - `.claude/review/PR-9157/tla/dptr-hashjoin/` (r1 모델을 b965baeaee로 갱신, 같은 캐시 플랜의 실행 2회와 클론별 build/probe 통계 쌍을 추가)
- 속성: C0 바깥 스캔 병렬(JIRA Expected), C5 직렬 유지 모양(PR 본문, TC Case 8~10), C1 행마다 결과 한 번(JIRA 값), C2 build state와 RTF 목록은 할당한 워커가 해제(PR 본문, AGENTS.md), C3 풀로 돌아간 클론은 깨끗함(CBRD-27484): r1과 같이 TLC 통과, Apalache 귀납성 / C4 병렬 trace가 build를 보고(r1 인라인 4884447332, CBRD-28345 trace 형식): r1의 범위 축소를 풀고 TLC 통과, Apalache / C6 trace의 build 통계와 probe 통계는 한 실행에서 옴(커밋 44f8dc851c 메시지, 답글 4907787563): TLC 통과, Apalache / C7 캐시된 플랜의 다음 실행 trace에 앞 실행 통계가 없음(같은 출처): TLC 통과, Apalache / L1 질의 종료 liveness TLC 통과. TLAPS 요청 없음.
- 결함: 없음.
- mutant: 14개 모두 위반 검출(r1 10개 + `split-pair` -> C6, `no-reset-leader`, `no-reset-clone`, `no-final-reset` -> C7; r1의 `merge-scan-only`는 r1 head 병합 그대로 -> C4) / 살아남은 mutant 없음. 코드 mutant(P90): `no-final-reset` -> 탐침에서 다음 실행이 앞 실행의 `rows: 4`와 filter 줄을 찍음, `merge-scan-only` -> `cbrd_28837` NOK(차이 9줄 = #4977이 이번에 넣은 `RUNTIME FILTER` 6줄과 Case 5 `hybrid`/spill 줄), 무변이 266/266.
- 경계: 워커 2, 클론 3, 행 3, 실행 2, 모양 5; scale 워커 3, 클론 4, 행 3(실행 1, 오류 주입) / 행 3(실행 2, 오류 없음); IndInv 귀납성은 Apalache로 NR = 3, NE = 2 고정; liveness는 TLC 경계 안에서만. 비교 규칙(build rows, filter keys, probe rows, ...)은 build 크기 -> probe 크기 두 단계로 접어 모델함. 바깥 행이 0인 실행은 모델에 없고 런타임 탐침으로 확인.
- trace validation: 수용 4건(정상 2회 실행 374 이벤트, probe 오류 16, build 오류 13, 코드 mutant `no-final-reset` 374를 같은 이름의 모델 mutant로), 거부 3건(attach-before-build, retire-before-merge, `no-final-reset` trace를 head 모델로). 계측 빌드 b965baeaee + `evidence/tla-instrumentation-r2.diff`.
- 반례: 없음(r1 H1은 이번 수정으로 해소, `mutant-merge-scan-only`가 r1 병합을 유지).
- 최종 실행: `RESULT: OK` (30 PASS, 0 실패) - `.git_ignored_dir/scratch/tla/dptr-hashjoin-20261214-135435-2424046`. 첫 r2 실행은 위반 없이 scale cfg 2개가 상수상 발화하지 않는 action으로 `FAILED (2)`였고, `uncovered-ok`와 MAP.md 설명을 넣어 다시 돌림.

## Runtime Verification

- 빌드: PR head b965baeaee 로컬 optdebug(`libcubrid.so` sha256 462240984d7f3bfe...), 계측 빌드(b965baeaee + TLATRACE/코드 mutant, TLA+ 전용).
- JIRA repro(CS, `test_mode=yes`, `parallel(4)` vs `recompile parallel(0)`): Q1~Q3 결과 같음. 병렬 trace `HASH BUILD #1 (... rows: 4, method: memory)`, `RUNTIME FILTER (keys: 4, rows: 500, dropped: 499)`, `hash_probe (readrows: 1, readkeys: 1, rows: 4)` -> 직렬과 같음(r1 head는 `rows: 0`, filter 줄 없음, probe 0).
- 캐시된 플랜 재실행(`recompile` 없이 같은 문장, 리셋 판별): 1회차 `rows: 4` -> 바깥 0행 실행(`o.k <= 0`, 같은 플랜) `rows: 0`, filter 줄 없음 -> `i27205`에서 k2마다 1행 삭제 뒤 `rows: 3`, `keys: 3` = 직렬 `rows: 3`. 리셋을 뺀 코드 mutant(`no-final-reset`, 계측 빌드)는 같은 순서에서 바깥 0행 실행에 `rows: 4` + `RUNTIME FILTER (keys: 4 ...)`, 삭제 뒤 `rows: 4`(직렬 3)를 찍음 -> 리셋이 판별됨.
- 메모리 검사: `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`로 위 탐침 3벌, 결과와 해시 줄 차이 0줄(남은 차이는 리더 `readkeys` 301/302 범위 분할), assert 0건.
- CTP (`just ctp`, `PR=9157`, optdebug head): 해시 조인 trace answer가 있는 sql 디렉터리 31개(`_13_issues/_20_2h`, `_23_1h`, `_26_2h`, `_35_fig_cake/cbrd_25382`, `_36_guava` 27개) 419/419 OK, 코어 0 (`sql-20261214T025921Z-1155431`).
- CI(run 49198069490, 참고만, P40): build/sql/medium 통과, `sql_by_cci` NOK 57건은 문자셋·로케일 케이스(euckr, BINARY charset 등)로 `cbrd_28837`과 해시 조인 TC는 없음, shell 진행 중.
- 같은 문장 안에서 build 크기가 바깥 행마다 다를 때 병렬 trace는 "워커들의 마지막 실행 중 가장 큰 것", 직렬 trace는 "마지막 실행"을 보여 두 숫자가 다를 수 있음. 작성자가 답글에서 정한 의미(한 실행을 보임)이고 결과를 바꾸지 않아 지적하지 않음.
