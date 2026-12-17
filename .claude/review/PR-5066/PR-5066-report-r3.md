# PR #5066 코드 리뷰 보고서 (3차, 증분)

**PR:** [CUBRID/cubrid-testcases#5066](https://github.com/CUBRID/cubrid-testcases/pull/5066)
**제목:** [CBRD-27485] Extend sql testcase for [NOT] EXISTS on a partitioned inner when an outer row matches no partition
**작성자:** ssihil
**HEAD SHA:** `9b53c52e5b7481e7368e1cf813b79420568e7b4d` (2차 `c408cebacd` 위 커밋 1개 "bagus-kim's review", testcases develop과 차이 없음)
**JIRA:** CBRD-27485 (Correct Error, Test) / 엔진 PR CUBRID/cubrid#8011 머지 완료 `f1bd99ed43`
**TC PR:** 이 PR 자체 (TC 전용 확장)
**리뷰 일시:** 2026-12-17
**리뷰 결정:** TC PR #5066 Approve (새 head에서 다시). 인라인 없음. 1차 `PR-5066-report.md`, 2차 `PR-5066-report-r2.md`.

> **TL;DR** (Non-blocking): bagus-kim 지적 두 건을 반영했다. Case 11은 alias `r`로 캐시 항목을 따로 만들어 trace 없이 먼저 돌리고, Case 13은 파티션 inner 두 개를 한 질의에 잇는다. 수정 전 엔진 optdebug에서 Case 11의 trace 실행이 `pruningset_to_spec_list` assert로 3/3 종료하고 Case 13은 k=0만 남는다. 최신 develop `ac6dd56b`의 optdebug, release `sql`과 optdebug `sql_by_cci`는 통과한다. 새 지적 없음.

## Summary

- **변경 요약**: Case 11의 range inner 질의를 alias `r` + trace 없는 선행 실행(+ `parallel(0)` twin)으로 바꾸고, Case 13(EXISTS range inner + NOT EXISTS list inner)을 추가, 헤더/답지 갱신
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## develop 대비 달라지는 것

없음: TC 저장소의 `.sql`/`.answer` 두 파일만 바뀌고 엔진 코드 변경이 없다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| range inner에서 trace 없이 캐시된 clone을 trace 실행이 이어받는 경로 (design.md 둘째 경로, bagus-kim 4941749990) | Case 11 앞 네 질의 + trace 두 질의. 답지의 trace 블록에 Query Plan 텍스트가 없다(재사용). 수정 전 optdebug에서 trace EXISTS가 `parallel_scan::task::initialize` -> `partition_prune_spec` -> `pruningset_to_spec_list` assert 3/3 | 충족 |
| 파티션 inner 두 개가 이어진 SEMI/ANTI, trace 없음 (bagus-kim 7761715927) | Case 13 병렬 질의 + `parallel(0)` twin + recompile trace(semi, anti join, 양쪽 파티션 3줄씩). 수정 전 optdebug 병렬 k=0만, twin k=0, 2, 3, 5 | 충족 |
| 1, 2차 시나리오 | 1차 표와 같음. Case 1~10, 12 질의 변경 없음 | 충족 |

- 산술: Case 11 trace 없는 EXISTS 100000(k 0~5 전부 매칭), NOT EXISTS 2(NULL 두 행). Case 13 16666+16667+16667+16666 = 66666 = trace 질의 count. k=1(la), k=4(lc)는 `part_list`에 있어 NOT EXISTS로 빠진다.
- 헤더(1~48행)에 `;`, `'`, `?`, `--` 없음. 헤더의 twin 설명(Case 1~4, 7~11, 13 + Case 11 마지막 trace 질의)과 본문 "15쌍"이 `.sql`과 맞는다.
- `.sql` 160~162행 주석("Case 6 replaced the plans of Cases 3 and 4")은 수정 전 대조 실행과 맞는다: Case 3, 4 -> Case 6 recompile trace 순서는 Case 6에서 `scan_reset_scan_block` (`s_id=0x118`) SIGSEGV(design.md 첫째 경로)로 먼저 종료한다.
- 본문의 답지 numstat(+415/-6)은 compare API 값과 같다. 본문의 2627 결과(Case 11 33333/66669, Case 13 k=0, `partition.c:903`)는 아래 실행과 같다.

판정: Approve.

## TLA+ Verification

해당 없음: TC 저장소의 `.sql`/`.answer` 두 파일만 바꾸며 엔진 코드 변경이 없다.

## Runtime Verification

| 실행 | 빌드 | 테스트케이스 ref | 결과 |
|---|---|---|---|
| `just ctp sql _36_guava/cbrd_27485` (`EXCLUDE=''`) | develop `ac6dd56b81` optdebug CI 타르볼 (11.5.0.3521, run 49938829914, `libcubrid.so.11.5` `5607518c...`) | `9b53c52e5b` | PASS 1/1, core 0 (`sql-20261217T010237Z-1522974`) |
| 같음 | develop `ac6dd56b81` release CI 타르볼 (`59a525a1...`) | `9b53c52e5b` | PASS 1/1, core 0 (`sql-20261217T010236Z-1522968`) |
| `just ctp sql_by_cci _36_guava/cbrd_27485` | develop `ac6dd56b81` optdebug | `9b53c52e5b` | `:OK:` 1/1 (`sql_by_cci-20261217T010235Z-1522969`) |
| adhoc `rv5066_new`: 준비 + NULL 행 + Case 11 (head 그대로) | 수정 전 `d4385858be` optdebug 로컬 빌드 (11.5.0.2627, `f1d3ca42...`) | adhoc | 3/3: 병렬 33333 / twin 100000, 병렬 66669 / twin 2, 이어진 trace EXISTS에서 `partition.c:903` assert, core 3 |
| adhoc `rv5066_old`: Case 3, 4 -> Case 6 range 두 질의 -> 2차 Case 11 | 같음 | adhoc | Case 6 recompile trace EXISTS에서 SIGSEGV `scan_reset_scan_block (s_id=0x118)` <- `drain_slot_oids` |
| adhoc `rv5066_c13`: 준비 + NULL 행 + Case 13 병렬 질의 + twin | 같음 | adhoc | 병렬 k=0 16666만, twin k=0, 2, 3, 5. core 0 |

- 수정 전 빌드는 CI 아카이브에 없어(`builds/develop/d4385858be.../debug` 404) `just build optdebug`로 만들었다. 엔진 PR 머지 2026-09-29라 optdebug preset이 있다(P26 해당 없음).
- core 스택은 cubridci 이미지 rootfs를 sysroot로 gdb로 오프라인으로 읽었다(assert 문구는 각 run의 `console.log`).
- 작성자 검증(11.5.0.3515-5ec2446 release `sql`/`sql_by_cci`, debug `sql`)과 결과가 같다.
- 증거: `.claude/review/PR-5066/evidence/r3-summary.txt`, `r3-prefix-*.result`, `r3-adhoc-*.sql` (run 디렉터리, core, 수정 전 빌드는 리뷰 뒤 정리).

## Existing Comments

| 작성자 | 위치 | 내용 | 처리 |
|---|---|---|---|
| bagus-kim | `cbrd_27485.sql:163` (4941749990) | Case 11이 trace 없는 캐시 항목을 이어받지 못함 | 작성자 반영(4955584279), 수정 전 assert로 확인 |
| bagus-kim | issue 7761715927 | 파티션 inner 두 개를 잇는 Case 13 추가 | 코드와 본문에 반영. 작성자 답글 7790914713은 Case 11 답글을 그대로 옮긴 글이지만 TC 판정과 무관 |
