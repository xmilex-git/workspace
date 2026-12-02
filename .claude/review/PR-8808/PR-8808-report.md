# PR #8808 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8808](https://github.com/CUBRID/cubrid/pull/8808) (Draft)
**제목:** [CBRD-28032] Bitmap heap scan and batch join: heap lookups of an index scan in file order, and the inner heap pages of a nested-loop join told to the OS ahead
**작성자:** xmilex-git
**HEAD SHA:** `b59b870bf826c519034ca46c04eec98474bc1d5b` (develop merge-base `f638ca09582e25c374dcef3458f19b39ff95390a`, drift 0)
**JIRA:** CBRD-28032 (Improve, Resolved / `design.md` §5-1·`test.md` T23-T26 갱신 완료) / 연관: CBRD-28466(Open)
**TC PR:** CUBRID/cubrid-testcases#4536 (`tc/pr-8808` `5bfcddba5b6e`, Draft, 3파일) / CUBRID/cubrid-testcases-private-ex#5237 (`tc/pr-8808` `80a833714414`, Draft, 0파일)
**리뷰 일시:** 2026-11-28 (2차 리뷰, 커밋 4~5 반영본)
**리뷰 결정:** 엔진 PR #8808 `APPROVE`, public TC `#4536` `APPROVE` (차단 결함 0건, 비차단 항목만으로 `herdr` 전달 생략; 머지 전 PR 제목 조정·Draft 해제·빈 private TC `#5237` 닫기만 처리)

> **TL;DR** (승인 / `herdr` 전달 생략): 중첩 루프 배치 조인(nested-loop batch join, 외측 행을 모아 내측 힙 페이지를 OS에 미리 알리는 경로)의 행 경로 전문화(커밋 1~3), `use_iss` `batch->pass` 포함 및 `join_null` 단락 평가(커밋 4), 그리고 메모이즈(memoize, 내측 스캔 결과를 조인 키별로 캐시하는 구조)의 NULL 첫 키 고속 경로(`null_ends_scan`, `m_null_ended`, 커밋 5) 전반에서 차단 결함은 발견되지 않았습니다. TLA+ 2개 스펙(`NlBatchRowpath` 25/25 + `MemoizeNullKey` 26/26, Apalache `IndInv` 및 실서버 트레이스 검증 포함)과 CS 차등·메모리·성능(`instructions:u` -38.0% / -11.0%)·CI 전 스위트 검증을 모두 통과했으며, 비차단 항목만 남아 `herdr` 전달 없이 리뷰를 종결합니다.

## Summary

- **변경 요약**: 커밋 1~3의 행 경로 전문화(`qexec_execute_scan_row_plain`, `own->plain`, `own->idle`, `row_target` 리셋, 초기 OID 배열 256건)에 더해, 커밋 4(`bc7107e361`)가 1차 리뷰 지적 3건(`use_iss != 0`을 `batch->pass`에 포함, `qexec_nl_batch_add()`에서 `join_null`을 `has_key()`보다 먼저 검사, `func_vector` 주석 정정)을 모두 반영했고, 커밋 5(`b59b870bf8`)가 내측 인덱스 스캔의 첫 키 값이 NULL이면 행 없이 끝나는 경우(`null_ends_scan`)에 키 생성·해시 조회 없이 `storage::get()`이 `ENDED`, `storage::has_key()`가 `true`를 반환하는 고속 경로(`m_null_ends`, `m_null_ended`)를 추가했습니다.
- **주요 이슈**: 차단(Blocking) 결함 0건. 비차단 2건(`query_executor.c` `static` 프로토타입 순서, TC `#4536` 선택 경계 케이스 보강 검토).
- **확인 필요 사항**: PR 제목 조정 및 Draft 해제, 변경 0줄인 private TC PR `#5237` 닫기(`TC Merge Gate` 해소), QA 코멘트 말미의 JOB `9d` 트레이스 `MEMOIZE` 누락 건 별도 추적 여부.

---

## Findings

### Blocking (must fix)

없음. (커밋 5의 주요 위험 경계인 파티션 내측 테이블 `ACCESS_SPEC_FLAG_PRUNE_PER_ROW` 파티션 프루닝, 1컬럼 `R_RANGE` 두 번째 경계 오류, 2컬럼 `F_MIDXKEY` `R_KEY`/`R_RANGE`, `LEFT OUTER JOIN`·`INDEX_SS` 제외, `NOT EXISTS`(ANTIJOIN) 캐시 매치 직후 `has_range` 잔류 재진입(CBRD-27465), `insert_stopped` 예산 도달, `sq_batch` 조기 플러시 순서, `PARALLEL(4)` 병렬 워커를 코드 추적·TLA+·실서버 차등/메모리 검증으로 모두 확인했습니다.)

### Non-blocking (should consider)

1. **`src/query/query_executor.c:756-766, 13502-13512` -- 파일 내 `static` 프로토타입 선언 순서 불일치**
   - `qexec_execute_scan_row_body`(선언 L758, 정의 L14197)가 `qexec_execute_scan`(선언 L756, 정의 L14870) 뒤에 선언됐고, `qexec_execute_scan_row_plain`(선언 L762, 정의 L14753)이 `qexec_execute_scan_row`(선언 L764, 정의 L14741)보다 앞에 선언돼 있습니다.
   - `qexec_execute_scan_batch`(선언 L13502, 정의 L14967)·`qexec_execute_scan_join`(선언 L13505, 정의 L15040)이 `qexec_execute_scan_outer_body`(선언 L13507, 정의 L14767)·`qexec_execute_scan_outer`(선언 L13511, 정의 L14852)보다 앞에 선언돼 있습니다.
   - `src/AGENTS.md` 규칙에 맞춰 선언 순서를 정의 순서와 일치시키면 이후 함수 추가 시 가독성과 유지보수성이 좋아집니다.

2. **`CUBRID/cubrid-testcases#4536` (`sql/_36_guava/cbrd_28032/cases/cbrd_28032_batch_join_row_path.sql`) -- 커밋 5 경계 시나리오 보강 검토**
   - 현재 Case 1~4는 18-way 조인, 지연 에러+`LIMIT`, 1컬럼/2컬럼 NULL 키(inner/left outer/EXISTS/NOT EXISTS)를 잘 다루고 있습니다.
   - 다만 커밋 5의 `null_ends_scan()` 안전 경계 중 (a) 1컬럼 `R_RANGE`에서 첫 경계가 NULL일 때도 두 번째 경계 오류(`1 / denom`)가 생략되지 않는 회귀 테스트와 (b) `NOT EXISTS`에서 캐시 매치 직후 NULL 키가 이어지는 재진입(CBRD-27465 경계) 또는 `memoize_memory_limit=4K`(`insert_stopped`) 경계를 함께 넣어 두면 향후 `null_ends_scan()` 수정 시 보호력이 커집니다.

### Questions for the author

1. **PR 제목·Draft 해제 및 빈 private TC PR `#5237` 처리**: `design.md` §5-1과 `test.md` T23-T26은 현재 HEAD `b59b870bf8`에 맞춰 모두 갱신됐지만, PR #8808 제목은 이미 머지된 #8627 제목을 그대로 쓰고 있습니다. 머지 전 제목을 행 경로·메모이즈 NULL 키 변경 범위에 맞게 수정할지, 그리고 0파일 빈 draft인 `CUBRID/cubrid-testcases-private-ex#5237`을 닫아 `TC Merge Gate`를 통과시킬지 확인이 필요합니다.
2. **QA 코멘트(2026-11-27) 말미의 JOB `9d` 트레이스 `MEMOIZE` 누락 건**: 1차 리뷰 이후 커밋 4~5 및 `design.md` §5-1에는 포함되지 않았습니다. 이 PR 범위 밖(별도 이슈 추적)으로 확정하면 되는지 확인이 필요합니다.

## JIRA -> Engine PR

기준: `CBRD-28032` 2026-11-27 QA 회귀 코멘트 2건, 첨부 `design.md` §5-1, `test.md` T23-T26이 PR #8808 HEAD `b59b870bf8`에 일치하는지 확인했습니다.

| 항목 | 출처 | PR #8808 (`b59b870bf8`) 반영 여부 |
|---|---|---|
| 5-way 카테시안(`cbrd_25454`) 온캐시 회귀 해소 | QA 코멘트 #1, `design.md` §5-1 | 반영 (`row_plain` 슬롯 교체 + `ALWAYS_INLINE`, 1차 실측 `instructions:u` -31.3%) |
| JOB 온캐시 다중 NL 조인 회귀 완화 | QA 코멘트 #2, `design.md` §5-1 | 반영 (`own->plain`, `own->idle`, `row_target` 리셋, 초기 OID 256건, `use_iss` `batch->pass`) |
| NULL 조인 키 메모이즈 고속 경로 | `design.md` §5-1, `test.md` T25-T26 | 반영 (`null_ends_scan`, `m_null_ends`/`m_null_ended` in `get()`/`has_key()`, 실측 `instructions:u` -38.0% / -11.0%) |
| 1차 리뷰 반영(커밋 4) | 1차 리뷰 지적 3건 | 반영 (`join_null` 단락 평가, `use_iss` `batch->pass`, 주석 2곳; 프로토타입 순서만 잔존) |
| `design.md` / `test.md` 동기화 | JIRA 첨부(2026-11-28) | 일치 (§5-1에 `b59b870bf8` 명시, T23-T26과 TC Case 1~4 1:1 대응) |
| PR 제목 / JOB `9d` `MEMOIZE` 누락 | PR 메타 / QA 코멘트 #2 말미 | 확인 필요 (질문 #1, #2) |

- 판정: **충족 (메타·범위 확인 2건)** -- 모든 기술 요구사항과 설계/테스트 문서가 `b59b870bf8` 구현과 일치합니다.

## TC PRs

기준: `CUBRID/cubrid-testcases#4536` (`5bfcddba5b6e`)과 `CUBRID/cubrid-testcases-private-ex#5237` (`80a833714414`)이 변경 동작과 경계를 고정하는지 확인했습니다.

| 시나리오 / 경로 | public `#4536` | private `#5237` | 비고 |
|---|---|---|---|
| 18-way 비스팬 조인(T23) | `cbrd_28032_batch_join_row_path.sql` Case 1 | 없음 | BASE/HEAD 동일 PASS (회귀 방지) |
| 지연 에러 + `LIMIT 1`(T24) | `cbrd_28032_batch_join_row_path.sql` Case 2 | 없음 | BASE/HEAD 동일 PASS (회귀 방지) |
| 1컬럼 NULL 키 inner/left outer/EXISTS/NOT EXISTS(T25) | `cbrd_28032_batch_join_row_path.sql` Case 3 | 없음 | `left outer` 2,370행 고정 (초기 결함 2,083 재발 방지) |
| 2컬럼 `F_MIDXKEY` NULL 키(T26) | `cbrd_28032_batch_join_row_path.sql` Case 4 | 없음 | BASE/HEAD 동일 PASS |
| 다중 키 첫 컬럼 NULL `MEMOIZE` hit 증가 | `cbrd_24843_1.answer` (+4 `MEMOIZE` 줄) | 없음 | **Fail-before 확인**: BASE optdebug CTP NOK (`1/34`) -> HEAD CI PASS |
| 1컬럼 `R_RANGE` 2nd bound 오류 / `insert_stopped` / ANTI 재진입 | 없음 | 없음 | 로컬 CS 차등 + TLA+로 검증 완료 (비차단 보강 제안 #2) |

- TC 파일 검토: `#4536`의 신규 SQL은 헤더 주석 세미콜론 없음, `drop table` 정리 완료, 결정적 집계 출력 등 `cubrid-tc-author` 규칙을 충족합니다. `#5237`은 변경 0줄 빈 draft로 현재 `TC Merge Gate` 실패 원인이므로 닫아야 합니다.
- 판정: **public `#4536` 충족 / private `#5237` 닫기 필요**

## TLA+ Verification

- **판정**: 통과 (2개 스펙 모두 `RESULT: OK`, TLAPS 요청 없음)
- **스펙 1 (커밋 1~3 행 경로·백오프·슬롯 교체)**: `.claude/review/PR-8808/tla/nl-batch-rowpath` (`NlBatchRowpath.tla` `c8db7e48`, `NlBatchRowpathTrace.tla` `c8cd50f4`, `NlBatchRowpathTraceData.tla` `c2eb6cde`, `MAP.md`)
  - `C1`~`C5` 전원 통과 (`bcf9cd63ed`, 커밋 4~5에서 상태 전이 변경 없음): TLC 기본(238,696 / 170,960 상태, depth 50, 12s), `scale-1`(1,041,580 / 745,652 상태, depth 60, 49s), Apalache 0.62.4 `IndInv`(PASS, 34s), 뮤턴트 7/7 포착, 위트니스 8/8 도달, 실서버 CS 트레이스 4건 수용 + 오염 3건 거부 (`25/25 PASS`, `RESULT: OK`, run dir `.git_ignored_dir/scratch/tla/nl-batch-rowpath-20261128-012919-3045047`).
- **스펙 2 (커밋 4~5 `null_ends_scan`·`m_null_ended`·`use_iss` `batch->pass`·`join_null` 단락)**: `.claude/review/PR-8808/tla/memoize-null-key` (`MemoizeNullKey.tla` `bd967085`, `MemoizeNullKeyTrace.tla` `0b88983f`, `MemoizeNullKeyTraceData.tla` `4a2d67d4`, `MAP.md`)
  - **Claim별 결과 (`b59b870bf8` 근거)**:
    - `C1` (행 동치 및 1컬럼 `R_RANGE` 오류 보존, `ResultMatchesRef`/`ErrorMatchesRef`): 통과 (`memoize.cpp:492-525, 652-750`)
    - `C2` (`null_ends_scan` 자격 조건 및 ANTIJOIN `has_range` 해제 재진입 안전성, `EligibilitySafe`/`AntiReentrySafe`): 통과 (`memoize.cpp:492-525, 654-668, 728-749`)
    - `C3` (첫 NULL 행 스캔 후 `m_null_ended` 설정, `insert_stopped`/다중 키 `has_key()` 일관성 및 `sq_batch` 플러시 순서, `FirstNullScanned`/`HasKeyConsistent`/`SqOrderSafe`): 통과 (`memoize.cpp:654-668, 752-780`, `query_executor.c:14231-14241`)
    - `C4` (커밋 4 `use_iss` `batch->pass` 및 `join_null` 선검사, `IssPassSafe`/`NoWastedHasKeyOnJoinNull`): 통과 (`query_executor.c:13598-13600, 14022-14025`)
  - **탐색·귀납·뮤턴트·위트니스**: TLC 기본(`N=3, K2Max=2, Budget=1`, 158,732 / 고유 141,452 상태, depth 11, 10s), `scale-1`(`N=4, K2Max=2, Budget=2`, 1,159,564 / 고유 1,055,884 상태, depth 14, 42s), Apalache 0.62.4 `IndInv` 귀납 증명(PASS, 10s), 뮤턴트 8/8 포착(특히 `mutant-keep-has-range`가 `N=4, Budget=2`에서 CBRD-27465 이중 출력 반례 포착), 위트니스 7/7 도달.
  - **Trace Validation**: `b59b870bf8` add-only 계측 optdebug 빌드(`git diff | grep '^-[^-]'` 0줄, `libcubrid.so.11.5` sha256 `3e7adecf`) CS 실서버 `TLATRACE` 5건(`RunNullMultiCol` 28, `RunAntiReentry` 20, `RunHasKeyStopped` 115[`ins_stop=1` + 8x `MemoHasKeyNullFast`], `RunExclOuter` 20[`sf=3 -> null_ends=0`], `RunExclRRange` 13[`midx=0, rtype=4 -> null_ends=0`]) 전원 수용 + 오염 트레이스 3건(`BadOuterNullEnds`, `BadFastBeforeFirst`, `BadMapAfterNullEnded`, `seq` 재부여) 전원 거부. 반례 없음.
  - **최종 줄**: `RESULT: OK` (`26/26 PASS`, run dir `.git_ignored_dir/scratch/tla/memoize-null-key-20261128-125457-3417627`).

## Runtime Verification

- **재사용 CI 증거 (`gha-ci` run `46099704485`, HEAD `b59b870bf8`, TC `#4536` `5bfcddba5b6e` / `#5237` `80a833714414`)**:
  - 통과: `code-style`, `cppcheck`, `license`, `memory-monitor-check`, `pr-style`, `build (debug)`, `build (release)`, `test_medium`(975건 pass), `test_sql`(17,933건 pass; `cbrd_24843_1.sql` ok 129ms, `cbrd_28032_batch_join_row_path.sql` ok 387ms), `test_sql_by_cci`(17,933건 pass), `test_shell`(전 샤드 pass).
  - 실패: `TC Merge Gate / Check TC PRs` (TC PR 2건이 열린 draft 상태이며 `#5237`은 빈 PR).
- **로컬 실행 검증** (CI 빌드 아티팩트 sha256: `head-debug` `163e8471`, `head-release` `c25afac1`, `base-debug` `58ff88f1`, `base-release` `ffe9b0c8`):
  - **컨테이너 CTP fail-before (`base-debug`, `PR=8808`, `_36_guava/cbrd_28032` + `_13_issues/_23_1h`, 34건)**: `33/34 PASSED`, `1 FAILED` (`_13_issues/_23_1h/cases/cbrd_24843_1.sql`에서 신규 `MEMOIZE` 4줄 누락으로 실패, 코어 0건). HEAD CI `test_sql`에서 동일 케이스 PASS 확인.
  - **CS optdebug BASE vs HEAD 차등 검증 (2회 실행, 전 케이스 비시간 stdout diff `0`줄, stderr diff `0`줄, 서버 에러·어설트·`restrack` 누수 `0`건)**:
    - 1차(25+ 쿼리): 파티션 HASH/RANGE 내측, 1컬럼 `R_KEY` INNER/LEFT/SEMI/ANTI(후속 조인·`dptr`·`if_pred` 포함), 2컬럼 `F_MIDXKEY` `R_KEY`/`R_RANGE`, 1컬럼 `R_RANGE` 2nd bound `1/0` 오류 동일 발생 확인, 계산 키(`COALESCE`/`+0`), `memoize_memory_limit=4K`(`insert_stopped`), `sq_batch`+메모이즈+NULL, DESC/필터/함수/접두사 인덱스, 256건 초과 OID `realloc`, `ORDER BY` 행 단위 비교.
    - 2차 경로 활성화 검증(`SHOW TRACE` 확인): `PARALLEL(4)`(`parallel workers: 4`, `MEMOIZE hit: 3959, miss: 41`), 파티션 per-row 프루닝(`ACCESS_SPEC_FLAG_PRUNE_PER_ROW`, `mp.p = o.p_ok and mp.k = o.kn`: BASE `hit: 480, miss: 120, 26KB` -> HEAD `hit: 527, miss: 73, 15KB`, 47개 NULL 키 생략 확인, `mp.p = o.s_bad` 강제 변환 오류 포함 0 diff). (참고: `INDEX_SS` 조인 내측은 옵티마이저가 `TABLE SCAN`을 선택해 실서버 `use_iss != 0` 경로는 미활성화되었으며 코드 정적 검사 및 TLA+ 모델로 검증함.)
  - **메모리 검증 (`head-debug` CS, `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`)**: 위 1·2차 전 쿼리군 재실행 결과 HEAD와 비시간 stdout/stderr diff `0`줄, 에러·어설트·`restrack` 누수 `0`건.
  - **Release SA 성능 실측 (`perf stat -e instructions:u`, 200k 외측 99.5% NULL x 10k 내측, 4회 실행, 결과 비시간 diff `0`줄)**:
    - 1컬럼 `R_KEY` (`q_null1`): BASE `2,093,463,251` -> HEAD `1,297,930,686` (**-38.0%**)
    - 2컬럼 `F_MIDXKEY` 고유 2열 (`q_null2`): BASE `2,173,372,649` -> HEAD `1,934,207,130` (**-11.0%**)
    - (1차 커밋 1~3 실측 유지: 5-way 카테시안 -31.3%, 3-table warm NL -3.25%, 2-table warm NL -1.39%.)
  - **릴리스 인라인 심볼 확인 (`nm -C` `head-release/lib/libcubrid.so.11.5`)**: `qexec_execute_nljoin_with_memoize`, `qexec_execute_scan_row_body`, `qexec_execute_scan_row`, `scan_next_index_scan`, `scan_next_index_lookup_heap`, `null_ends_scan` 모두 인라인 완료.
