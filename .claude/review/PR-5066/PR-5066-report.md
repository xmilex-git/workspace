# PR #5066 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#5066](https://github.com/CUBRID/cubrid-testcases/pull/5066)
**제목:** [CBRD-27485] Extend sql testcase for [NOT] EXISTS on a partitioned inner when an outer row matches no partition
**작성자:** ssihil
**HEAD SHA:** `d55ca40218e4d748ecd81b1dac6f925f13151c98` (testcases develop merge-base `7e600b8e0`, develop과 차이 없음)
**JIRA:** CBRD-27485 (Correct Error, Test) / 연관: CBRD-27484, CBRD-27493
**TC PR:** 이 PR 자체가 TC 전용 확장 (엔진 PR CUBRID/cubrid#8011 머지 완료 `f1bd99ed43`, 원 TC #3574 머지 완료)
**리뷰 일시:** 2026-12-15
**리뷰 결정:** TC PR #5066 Approve + greptile 스레드(4922457930)에 답글 1건 (Non-blocking 제안). 엔진 PR 리뷰 없음(머지 완료).

> **TL;DR** (Non-blocking): 확장한 Case 7~12는 develop 3ba0ee2234 optdebug·release `sql`과 optdebug `sql_by_cci`에서 통과하고, Case 7~10 질의 7개는 모두 병렬 구동 스캔 + 파티션 inner의 NL semi/anti join을 탄다. 헤더가 적은 Case 9 언네스트와 Case 10 pruning이 답지에 남지 않는 점만 제안으로 남긴다.

## Summary

- **변경 요약**: 머지된 `cbrd_27485` TC에 "어느 파티션에도 매칭이 없는 outer 행" 경로(빈 파티션, list 파티션, IN, 상수 pruning, trace 조합)와 `parallel(0)` twin을 더하고, 헤더/evaluate 라벨을 룰북 형식으로 바꿈
- **주요 이슈**: 없음 (Non-blocking 1건)
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. `cbrd_27485.sql` Case 9, Case 10: 헤더가 "Case 9 runs an IN subquery, which is unnested into the same semi join"이라고 적지만 답지에는 그 plan이 없다(룰북 writing-rules "Make every label, comment, and line of the header block say what its query and its answer file actually show"). Case 10의 상수 pruning(PR 본문 "상수로 pruning된 inner")도 답지에 없다. GROUP BY를 뺀 `count(*)` 형태를 trace하면 develop optdebug에서 `NESTED LOOPS (semi join)` + `rewritten query: ... semi join [dba.part_gap] s on o.k=s.k`, Case 10은 `PARTITION` 줄이 `__pm`, `__ph` 둘만 나온다(아래 Runtime). greptile P2(4922457930)가 같은 자리를 짚었으므로 새 코멘트 대신 그 스레드에 답글로 단다.

## JIRA -> Engine PR

엔진 PR #8011은 2026-09-29 머지됐고 이 PR은 TC만 바꾼다. 아래는 JIRA `test.md` 시나리오가 TC에 남아 있는지만 본다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: EXISTS = 전체, NOT EXISTS = 0 (해시/레인지) | Case 1~4 그대로 + `parallel(0)` twin 추가 | 충족 |
| design.md 첫 종료 경로 (trace on 첫 실행, 전 파티션 miss 후 `curr_spec` NULL) | Case 11 셋째 질의 (매칭 없는 행 2 + k=3,5 외) | 충족 |
| design.md 둘째 종료 경로 (trace 없이 캐시된 clone 위 trace 실행) | Case 5(해시), Case 11 앞 두 질의(레인지) | 충족 |
| design.md `finalize()`의 `curr_spec = spec_list` 복원 | Case 7, 8, 10 NOT EXISTS (끝 파티션까지 miss) | 충족 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| T1~T4 EXISTS/NOT EXISTS × hash/range | Case 1~4 | 충족 |
| T5 trace on, 에러/서버 종료 없음 | Case 5, 11 (cached plan), 6, 12 (recompile) | 충족 |
| 일부 키만 가진 inner + NULL outer 행 | Case 7, 8, 10 + `insert ... (null)` 2행 | 충족 |
| list 파티션 | Case 8 | 충족 |
| IN 언네스트 | Case 9 (수정 전에도 결과 맞음, 헤더에 명시) | 충족 |
| 상수 pruning | Case 10 (답지에 pruning 근거 없음: Finding 1) | 충족 |

- 답지: 변경된 `.sql`의 모든 질의가 답지 블록과 맞는다. twin 12쌍은 블록이 같다.
- 헤더(`/** */`, 1~41행)에 `;`, `'`, `?`, `--` 없음. `evaluate` 라벨 안의 `; result =`는 따옴표 안이라 CTP가 문장을 자르지 않는다(답지 라벨 블록 12개로 확인).
- `set trace off`가 마지막 `show trace` 바로 뒤에 있고, 테이블 5개를 모두 drop한다.
- `outer_big` 221페이지 / test_mode 임계 32페이지: 약 6.9배 여유, 그 근거가 `--` 줄로 생성문 위에 있다.
- TC 위치(`_36_guava`, 룰북상 Correct Error는 `_13_issues/_26_2h`)는 이 PR 머지 뒤 rename만 하는 별도 PR로 옮긴다고 본문에 적었다(이력 보존 근거 포함).

판정: Approve.

## TLA+ Verification

해당 없음: TC 저장소의 `.sql`/`.answer` 두 파일만 바꾸며 엔진 코드 변경이 없다.

## Runtime Verification

| 실행 | 빌드 | 테스트케이스 ref | 결과 |
|---|---|---|---|
| `just ctp sql _36_guava/cbrd_27485` (`EXCLUDE=''`) | develop `3ba0ee2234` optdebug (gha-ci 49268003395) | `d55ca40218` | PASS 1/1, core 0 |
| 같음 | develop `3ba0ee2234` release (같은 run) | `d55ca40218` | PASS 1/1, core 0 |
| `just ctp sql_by_cci _36_guava/cbrd_27485` | develop `3ba0ee2234` optdebug | `d55ca40218` | PASS 1/1 (`.answer_cci` 불필요) |
| adhoc: Case 7~10 질의 7개 recompile + trace | develop `3ba0ee2234` optdebug | adhoc (PR head 기반) | 7개 모두 `parallel workers` 줄(`gather: mergeable list`), NL semi/anti, 파티션 inner. Case 10은 `PARTITION` `__pm`, `__ph`만 |
| adhoc: Case 9·10 `count(*)` 형태 trace (제안 검증) | 같음 | adhoc | 33333 / 33335, semi join 줄과 `__pm`/`__ph` 두 줄 확인 |

- `cbrd_27485.sql`은 ctp-run `dirsplit_exclusions.txt`(workspace#382, cbrd_24876 trace 누수)에 올라 있어 `EXCLUDE=''`로 돌렸다.
- 수정 전 빌드(`d4385858be`, 11.5.0.2627)는 아카이브에 없어 돌리지 않았다. 수정 전 판정은 PR 본문의 2627 결과(Case 1~4 오답, Case 5에서 서버 종료, trace 뺀 사본에서 Case 7·8·10 오답)를 인용한다. 그 값들은 "첫 파티션만 탐색" 메커니즘과 맞는다(Case 7 EXISTS 행 없음 = 첫 파티션 `pa`가 비어 있음, Case 8 EXISTS k=1만 = `la`, Case 10 EXISTS k=2,3만 = pruning 뒤 첫 파티션 `pm`).
- 증거: `.claude/review/PR-5066/evidence/probe-traced-c7-10.result`, `probe-count-c9-c10.result`.

## Existing Comments

| 작성자 | 위치 | 내용 | 처리 |
|---|---|---|---|
| greptile-apps | `cbrd_27485.sql:139` (4922457930) | Case 7~10이 결과만 비교, plan이 바뀌어도 통과 | 답글로 측정 결과와 Case 9·10 한정 제안 |
