# PR #8906 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8906](https://github.com/CUBRID/cubrid/pull/8906)
**제목:** [CBRD-28360] Sort on a normalized key: one memcmp per comparison, a radix and three-way in-buffer sort, and NUMERIC compared on its disk bytes
**작성자:** shparkcubrid
**HEAD SHA:** `e423ca470cb622243fb449783a1d9e22e29162cf` (develop merge-base `9f39f237da5b2d53f4fa60a19e81c2e9f345e8fd`)
**JIRA:** CBRD-28360 (Improve Function/Performance, Develop) / 연관: CBRD-28356, CBRD-28357, CBRD-28358, CBRD-28359, CBRD-27390
**TC PR:** CUBRID/cubrid-testcases#4667 (`tc/pr-8906` `cb2e7d015f0f`) / CUBRID/cubrid-testcases-private-ex#5379 (`tc/pr-8906` `87e7c5fb1707`, 빈 draft)
**리뷰 일시:** 2026-12-04
**리뷰 결정:** 엔진 PR #8906: REQUEST_CHANGES / TC PR #4667: REQUEST_CHANGES / TC PR #5379: 생략 (빈 draft)

> **TL;DR** (Blocking): 정규화 키 비교와 버퍼 내 슬롯 예약의 정확성은 TLA+·차분 검증·메모리 검사로 확인됐으나, PR이 함께 반영한다고 밝힌 CBRD-28359(병합 입력 수 상향·승자 트리·임시 페이지 감소)는 4로 되돌려 미구현 상태이며 오히려 8만 행 외부 정렬에서 임시 페이지가 +60.2%~+81.7% 늘었다. CBRD-28358의 버퍼 안 정렬도 기수 분배가 키 앞부분 캐시를 쓰지 않고 `<`/`>` 구간의 공통 접두 추적·상호 전환이 빠져 INT 정렬 몫이 -1.3%에 그친다.

## Summary

- **변경 요약**: NUMERIC 디스크 바이트 직접 비교(CBRD-28356), 정렬 레코드(`SORT_REC`) 내 정규화 키 생성·`memcmp` 비교(CBRD-28357), 버퍼 내 기수 분배+3갈래 분할 정렬(CBRD-28358)을 구현하고 병합 입력 상한(`SORT_MAX_HALF_FILES`)은 4로 유지(CBRD-28359)한다.
- **주요 이슈**: (1) CBRD-28359 미구현 및 외부 정렬 임시 페이지 +60~82% 증가, (2) CBRD-28358 기수 분배의 포인터 이중 역참조·공통 접두 추적 누락, (3) `sort_nk_sort ()`의 재귀당 4,240바이트 스택 프레임, (4) TC PR #4667의 미해결 리뷰 6건 및 헤더 주석 `;`·구버전 문구.
- **확인 필요 사항**: CBRD-28359를 이 PR 범위에서 분리할지 여부, 다중 런 동률 순서 변경 및 240바이트 절단·부분 정규화 스펙을 JIRA 본문에 반영할지 여부.

---

## Findings

### Blocking (must fix)

1. `src/storage/external_sort.c:81` — `e423ca470c`가 `SORT_MAX_HALF_FILES`(병합 1회당 입력 임시 파일 상한)를 4로 되돌려 CBRD-28359의 입력 수 상향·승자 트리·임시 페이지 감소 스펙이 빠져 있다. 정규화 키와 레코드당 `SORT_NK_RESERVED_SLOTS`(32바이트) 예약이 런을 줄여, 8만 행 외부 정렬(`sort_buffer_size=2M`, 직렬) `SHOW TRACE`(서버 실행 트레이스)의 `ORDERBY page`가 develop 대비 +60.2%~+81.7% 늘었다(`k_int, k_str` 2,660 -> 4,260, `k_num desc, k_str` 2,326 -> 4,226, `DISTINCT k_str` 2,010 -> 3,452). CBRD-28359를 이 PR에서 분리하거나 임시 페이지 증가를 줄이는 대안이 필요하다.
```c
#define SORT_MAX_HALF_FILES      4
static_assert (SORT_PX_MERGE_FILES <= SORT_MAX_HALF_FILES, ...);
```

2. `src/storage/external_sort.c:1404-1474, 1480-1535` — `sort_nk_sort ()`의 `n >= 1024` 기수 분배가 8바이트 키 캐시(`e[i].pfx`)를 버린 채 매 바이트마다 `SORT_NK_KEY (ctx, &e[i])[depth]`로 레코드를 두 번 역참조한다(non-NULL 키는 `depth=0`이 전부 `0x01`이라 전 레코드를 한 바퀴 훑고 버림). 또한 `n < 1024` 3갈래 분할이 `<`/`>` 구간의 공통 접두 길이를 추적하지 않아 공통 접두 증가 시 기수 분배로 전환하지 못한다(CBRD-28358 스펙 미충족; PR 실측 기준 INT 정렬 몫 16.0G -> 15.8G -1.3%, VARCHAR 행당 ~5,032 명령어, 3컬럼 ~6,232 명령어).
```c
for (i = 0; i < n; i++)
  count[(e[i].len > depth) ? 1 + SORT_NK_KEY (ctx, &e[i])[depth] : 0]++;
...
for (i = 0; i < n; i++) {
  b = (e[i].len > depth) ? 1 + SORT_NK_KEY (ctx, &e[i])[depth] : 0;
  ctx->tmp[start[b]++] = e[i];
}
```

### Non-blocking (should consider)

1. `src/storage/external_sort.c:1407` — `long count[257], start[257]`(4,112바이트)이 재귀 함수 `sort_nk_sort ()` 안에 있어 `n < 1024` 분할과 `sort_nk_sort_equal ()` 재귀에서도 프레임마다 스택을 4,240바이트씩 쓴다(`head-release`/`head-debug` `objdump -d`: `sub $0x1058, %rsp`). 240바이트 공통 접두 입력은 `sort_nk_sort_equal` 30단계만으로 127 KB 이상을 쓰므로, 기수 분배를 `noinline` 헬퍼로 분리하고 `int` 배열을 쓰며 `sort_nk_sort_equal`을 루프로 바꾸는 편이 안전하다.
2. `src/base/language_support.c:6798` — `LANG_SORT_KEY_UTF8`의 `for (; zeros > 0; zeros--) pos = lang_sort_key_put_varint (0, dest, pos, cap);` 루프에 `&& pos < limit` 검사가 없다. `ignore_trailing_space = true`에서 긴 공백 뒤에 비공백 문자가 오면 `limit`(241)을 넘긴 뒤에도 남은 공백 수만큼 계속 돈다.
3. `src/query/list_file.c:56-58` — `language_support.h`, `numeric_opfunc.h`, `system_parameter.h`가 `#if defined (SERVER_MODE)` 안에 있으나, `qfile_sort_nk_*`는 `SA_MODE`(단독 실행 빌드 모드)에서도 이 헤더의 심볼을 직접 호출한다. 가드 밖으로 빼야 간접 include 의존이 사라진다.
4. `src/storage/external_sort.c:1407`, `src/query/list_file.c:3599, 3603` — 기수 버킷 수 `257`(4곳), 64비트 10진 자릿수 상한 `19`, NUMERIC 지수 바이어스 `0x8000`이 매직 넘버로 남아 있다(Step 3b).
5. PR Remarks TPC-H Q20 +2.0% — CBRD-28356 AC("TPC-H 22개 질의의 서버 명령어 수가 늘지 않음") 대비 Q20의 +2.0% 원인이 정렬 런 증가인지 확인이 필요하다.

### Questions for the author

1. CBRD-28359: `SORT_MAX_HALF_FILES`를 4로 유지한다면 CBRD-28359를 이 PR과 분리해 후속으로 남길 계획인가요? CBRD-28360 JIRA 코멘트(2026-12-03)의 "입력을 8개까지 받습니다" 문구도 HEAD에 맞춰 정정이 필요합니다.
2. 스펙 정합: CBRD-28360/28357/28358 JIRA 본문은 "동률 행 순서 포함 불변", "정규화 불가 키가 있으면 전체 폴백"을 명시하지만, PR은 다중 런 동률 순서 변경을 수용하고 부분 정규화·240바이트 절단을 택했습니다. JIRA Specification Changes를 PR 동작에 맞춰 갱신할 계획인가요?
3. 버퍼 효율: `sort_nk_run_sort ()`에서 `otherbase`의 `n`슬롯(8바이트/레코드)은 정렬이 끝날 때까지 비어 있습니다. `SORT_NK_RESERVED_SLOTS` 4슬롯 중 1슬롯을 `otherbase`와 공유하면 버퍼 수용량 감소와 임시 페이지 증가를 줄일 수 있지 않나요?

## JIRA -> Engine PR

CBRD-28360 및 하위 4건(CBRD-28356, 28357, 28358, 28359) 전체에 대해 Expected Result, 구현 항목, Acceptance Criteria를 PR HEAD `e423ca470cb6`와 실측으로 대조했다. `design.md`/`test.md` 첨부는 5건 모두 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| CBRD-28356: NUMERIC 디스크 바이트 직접 비교(`mr_data_cmpdisk_numeric`), CBRD-28289 형식 준수 | `object_primitive.c:8886-8905` 구현, 동일 scale 직접 `memcmp`, 600만 행 NUMERIC -45.5%(정렬 몫 ~2,000/행) | 충족 |
| CBRD-28356: TPC-H 22개 질의 명령어 수 증가 없음 | PR 표: Q11 -9.3% ~ Q20 +2.0%(Q20 +2.0% 원인 미기재) | 부분 (Non-blocking #5) |
| CBRD-28357: 타입별 정규화 키 생성 + `memcmp` 비교 + ORDER BY/GROUP BY/DISTINCT/분석 함수 적용 | `list_file.c`, `language_support.c`, `query_executor.c` 구현, 25개 차분 질의 결과 0 diff | 충족 |
| CBRD-28357: 정규화 불가 키 전체 폴백 / 동률 순서 불변 / multi <= 6,000 | PR은 부분 정규화·240B 절단·다중 런 동률 순서 변경 수용; multi 정렬 몫 ~6,232/행 | 부분 (Question #2) |
| CBRD-28358: 키 앞부분 캐시 + 공통 접두 건너뛰기 + 분할·바이트 분배 상호 전환 | 기수 분배가 `pfx` 미사용(이중 역참조), `<`/`>` 구간 공통 접두 미추적·미전환; INT 정렬 몫 -1.3% | 미충족 (Blocking #2) |
| CBRD-28358/28360: 600만 행 비교 함수 호출 수 감소 검증(기준 행당 22번) | PR 본문·JIRA에 비교 호출 수 실측 누락 | 미충족 |
| CBRD-28358: 정렬/역순 입력 O(n) 감지, 단일 런 동률 순서 보존, `SORT_ELIM_DUP` 중복 제거 | `sort_nk_run_sort ()` 구현, TLA+ C1/C3 및 실측 검증 통과 | 충족 |
| CBRD-28359: 병합 단계 정규화 키 비교 | `sort_exphase_merge`가 동일 비교 함수 사용 | 충족 |
| CBRD-28359: 병합 입력 4개 제한 상향 + 승자 트리 + 임시 `page`/`ioread` 감소 + 성능 서버 시간 측정 | `e423ca470c`에서 4로 복귀, 승자 트리 없음, 8만 행 `ORDERBY page` +60~82% 증가, 성능 서버 미측정 | 미충족 (Blocking #1) |
| CBRD-28360: ORDER BY/GROUP BY/DISTINCT/분석 함수 결과 불변 | CI `test_sql`/`test_sql_by_cci`/`test_medium` pass, `test_shell` 2건 실패(정렬 무관 flake), 차분 25질의 0 diff | 부분 (다중 런 동률 순서, `test_shell` 재실행 필요) |

**JIRA -> Engine PR 판정:** 미충족 (CBRD-28356/28357 핵심은 충족이나 CBRD-28359 미구현·임시 페이지 증가, CBRD-28358 기수/분할 캐시·공통 접두 미충족, 비교 호출 수 미측정, 스펙 문구 불일치).

## TC PRs

대상: `CUBRID/cubrid-testcases#4667` (`sql/_36_guava/cbrd_28360/cases/cbrd_28360.sql`, `.answer`, `.answer_cci`), `CUBRID/cubrid-testcases-private-ex#5379` (변경 없음, 빈 draft).

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 지원 타입·콜레이션·NULL·DESC·240B 초과·압축 문자열 정렬 순서 | `cbrd_28360.sql:45-65` (`LAG` 검사) + 차분 25질의 | 부분 (역전 수만 출력; `soheejung-cs` 지적) |
| `ORDER BY` 다중 키, `NULLS FIRST/LAST`, `BIT` 폴백 | `cbrd_28360.sql:68-79` (`LIMIT 40` -> top-N 힙 우회) | 미충족 (새 정렬 미실행; `soheejung-cs` 지적) |
| `DISTINCT`/`GROUP BY` (뒤 공백, 대소문자, 이종 scale NUMERIC) | `cbrd_28360.sql:82-88` (대소문자만 다른 쌍 없음; `soheejung-cs` 지적) | 부분 |
| `ROLLUP`, `ROW_NUMBER`, `RANK`, `MEDIAN` | `cbrd_28360.sql:89-94` (89행 ROLLUP 순서 비결정; `soheejung-cs` 지적) | 부분 |
| `SORT_ELIM_DUP` 버퍼 재사용(`sort_numrecs > 0`), 다중 런 병합, `utf8_tr_cs`/TZ 타입 | TC PR #4667에 없음 (차분 검증에서 별도 확인) | 미충족 |

TC 파일 검토: `.answer`와 `.answer_cci`가 모두 있고 `just ctp sql _36_guava/cbrd_28360`는 통과했다. 그러나 `cbrd_28360.sql:1` 헤더 주석에 `;`가 들어 있고(CTP 문장 분리 유발) `merge up to 8 runs (CBRD-28359)` 문구가 HEAD(4 유지)와 어긋난다. 또한 `soheejung-cs` 리뷰 6건이 아직 미반영이다.
**TC 판정:** 미충족 (수정 필요).

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8906/tla/nk-sort`
- 속성: C1(`NoBufViolation`, safety) TLC 통과 / IndInv 귀납성: Apalache (`BufCap, NkSlots, RecSlots, MaxIn, MaxKeys \in Nat`) (출처: PR #8906 `a1d4298ae7`, `external_sort.c:1675-1676, 2395-2680`); C2(`NoCmpMismatch`, safety) TLC 통과 / IndInv 귀납성: Apalache (출처: CBRD-28357, `list_file.c:3455-3462, 4942-5187`); C3(`NoTieOrderViolation`, safety) TLC 통과 / IndInv 귀납성: Apalache (출처: CBRD-28358, `external_sort.c:1680-1760`); C4(`NoErrSwallowed`, `NoLostRecords`, safety) TLC 통과 / IndInv 귀납성: Apalache (출처: CBRD-28360, `external_sort.c:2468-2741`); TLAPS 요청 없음
- 결함: 없음
- mutant: 8개 모두 위반 검출(`no-nk-slots`, `no-reuse-nk-slots`, `nk-on-partial-nkeys`, `no-trunc-fallback`, `no-nk-limit`, `wrong-asc-tie`, `drop-sort-numrecs`, `swallow-error`) / 살아남은 mutant: 없음
- 경계: `BufCap=24, NkSlots=4, RecSlots=4, MaxIn=4, MaxKeys=2` (13,215/2,718 상태, 깊이 18), scale `BufCap=36, MaxIn=5, MaxKeys=3` (61,682/11,312 상태, 깊이 19); IndInv 귀납성은 Apalache로 정수 상수 전 범위 검증
- trace validation: 수용 4건(`TruncTailRun` 18 ev, `MedianLimitRun` 20 ev, `PresortedRun` 9 ev, `ElimDupReuseRun` 458 ev — HEAD `e423ca470cb6` 계측 optdebug 빌드 `libcubrid.so.11.5` sha256 `3d9eb69cc28f0bb1be6ba6b4d1083befbdbecd52a463760df7623de48686cadd`), 거부 2건(`CorruptLateNkLimit`, `CorruptEmitWithoutSort`)
- 반례: 없음
- 최종 결과: `RESULT: OK` (run dir: `.git_ignored_dir/scratch/tla/nk-sort-20261204-013007-3001362`)

## Runtime Verification

- **gha-ci run `47114526411`** (HEAD `e423ca470cb6`, `tc/pr-8906` `cb2e7d015f0f`): `build (debug)` pass, `build (release)` pass, `test_sql` (17,966건, optdebug) pass, `test_sql_by_cci` (17,966건, release) pass, `test_medium` (975건, optdebug) pass, `test_shell` (3,769건, optdebug) fail 2건(`cbrd_27494.sh` heartbeat gdb / `cbrd_28270.sh` epoll 연결 분배 — 모두 정렬과 무관한 flake, `/run rerun 47114526411` 대상; 이전 런의 temp-volume 2건은 통과).
- **로컬 컨테이너 CTP**: `just ctp sql _36_guava/cbrd_28360` (CI optdebug HEAD `e423ca470cb6`, `libcubrid.so` sha256 `6a474bacd9c8...`, `PR=8906` `cb2e7d015f0f`) -> PASSED (`success=1, fail=0, cores=0`).
- **BASE vs HEAD 차분 + 메모리 검사 (CS optdebug 서버)**: BASE `9f39f237da` (`libcubrid.so` sha256 `83ed91ccf0c1...`) vs HEAD `e423ca470cb6` (`6a474bacd9c8...`)에서 25개 질의(전 타입·콜레이션·240B 초과 ASC/DESC·압축 문자열·`BIT`/`JSON` 폴백·`DISTINCT` 재사용·`ROLLUP`·`MEDIAN`·8만 행 다중 런 스필) 실행 -> 결과 행 diff `0`건. HEAD에 `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`, `parallelism=4` (`SHOW TRACE` `parallel workers: 2` 확인) 재실행 -> 크래시·assert·리소스 누수 없음, 결과 diff `0`건.
- **임시 페이지 실측 (`SHOW TRACE`, 8만 행, `sort_buffer_size=2M`, 직렬)**: BASE -> HEAD `ORDERBY page`가 `k_int, k_str` 2,660 -> 4,260 (+60.2%), `k_num desc, k_str` 2,326 -> 4,226 (+81.7%), `k_str, k_int` 2,326 -> 3,927 (+68.8%), `DISTINCT k_str` 2,010 -> 3,452 (+71.7%).
- **스택 프레임 실측**: `objdump -d` `sort_nk_sort ()` 프롤로그 `sub $0x1058, %rsp` (프레임당 4,240바이트, `head-release` `ea3b09160028...` 및 `head-debug` 동일). 240B 공통 접두 100행 `thread_stacksize=128K` 실행은 크래시 없이 통과.

## Existing Comments

| PR | 작성자 | 위치 | 요지 | 상태 |
|---|---|---|---|---|
| cubrid#8906 | greptile-apps[bot] | `external_sort.c:1560`, `language_support.c:6778` | 버퍼 밖 할당 및 240B 초과 문자열 인코딩 | 작성자 답변·`a1d4298ae7` 반영 완료 |
| cubrid-testcases#4667 | soheejung-cs | 리뷰 본문 (6건) | ROLLUP 비결정 순서, `LIMIT 40` top-N 우회, `_37_huckleberry` 경로, 룰북 형식, 주석-데이터 불일치, 역전 수 외 출력 | 미해결 (답변·수정 없음) |
