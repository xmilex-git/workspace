# PR #8525 코드 리뷰 보고서 (4차, 증분)

**PR:** [CUBRID/cubrid#8525](https://github.com/CUBRID/cubrid/pull/8525)
**제목:** [CBRD-28060] Make hashing follow comparison and remove its inefficiencies
**작성자:** youngjinj
**HEAD SHA:** `dc8165cb13b76352e2f1cc736ecc580910f2ee13` (develop merge-base `19d436cc48`, 증분 범위 `2ac2d3e7cc..dc8165cb13` 14커밋: develop 병합 7, 엔진 7. 게시하지 않은 4차 초안 `318e9bd6ba`는 `PR-8525-report-r4-draft.md`)
**JIRA:** CBRD-28060 (Improve Function/Performance, Develop, 본문 2026-12-03 개정) / 연관: CBRD-27798 (Duplicate, Closed)
**TC PR:** CUBRID/cubrid-testcases#4190 (`tc/pr-8525` `d792331598`) / CUBRID/cubrid-testcases-private-ex#4897 (`tc/pr-8525` `41a13f7e03`)
**리뷰 일시:** 2026-12-05
**리뷰 결정:** 엔진 `#8525` Approve (2차 Request changes 해제, 본문에 이 PR 탓이 아닌 CI 실패 설명) / `#4897` Request changes (본문 1건: `_05` 답지) / `#4190` 새 리뷰 없음 (3차 Approve 유지)

> **TL;DR** (Blocking): 증분 엔진 커밋 7개와 develop 병합 7개에서 엔진 결함은 나오지 않았다. develop이 해시 조인을 새로 짠 CBRD-28345를 병합하면서 64비트 해시를 옮겨 심은 부분도 행 경로, batch 경로, runtime filter가 같은 해시를 낸다(CS 스모크 13쌍이 NL과 일치). 남은 차단 항목은 `#4897`의 shell 답지 1개(`cbrd_24501_cubrid` `_05_cubrid_dblink_ddl.answer`)다.

## Summary

- **변경 요약**: FLOAT 변환 overflow 통일(`c8bd766284`), JSON BIGINT 범위 문자열 비교/해시 일치(`9594b5cdc1`), 해시 조인 재작성(CBRD-28345)과의 병합(`bf34da9128`), 그 뒤 리팩터 4개(`8e1c1624c0` 단위 테스트 제거 + `mht_hash_double ()` 단언문, `f6ec2eb3bb` 미사용 `UINT_MAX` 분기 제거, `f4f3549879` probe/build 키 비교 분리, `dc8165cb13` batch 해시를 행 경로 inline 함수로 통일).
- **주요 이슈**: `#4897`이 `c8bd766284`로 바뀐 `cbrd_24501_cubrid`의 답지 두 개 중 `_02`만 고쳐 CI `test_shell`이 계속 실패한다.
- **확인 필요 사항**: 없음.

---

## Findings

### Blocking (must fix)

- `CUBRID/cubrid-testcases-private-ex#4897` `shell/_38_fig/cbrd_24501_dblink_dml/cbrd_24501_cubrid/cases/sql/_05_cubrid_dblink_ddl.answer`: `c8bd766284` 이후 `_02_cubrid_dblink_dml_type.sql`의 `±3.402823467E+38` 두 `INSERT`가 `±FLT_MAX`로 성공해 `type_support`에 행 2개가 늘어난다. `58773441ba`는 `_02` 답지만 고쳤다 -> 이 테이블을 복사하는 `_05`의 `new_new_type_support` 조회가 id 5..9 대신 5..11을 내고 `X'bb'` 행이 id 8에서 10으로 밀려, CI `test_shell`(run `47330389538` shard 13, run `47272606453` shard 15)이 `_05_cubrid_dblink_ddl-6`에서 실패한다.
```
답지   8  X'80'  X'bb'   9  X'80'  X'aa'
결과   8  X'80'  X'aa'   9  X'80'  X'aa'  10  X'80'  X'bb'  11  X'80'  X'aa'
```

## JIRA -> Engine PR

판정 기준: 3차 리뷰의 보류 조건(develop 병합과 `/run all`)이 풀리고, 증분 커밋이 12-03 개정 본문의 Specification Changes와 A/C를 지키는지.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| develop 병합 4개 (`c75e796936`..`318e9bd6ba`) | `qdata_copy_agg_hkey ()`가 `key->hash` 복사, CBRD-28289 고정 NUMERIC 헤더와 `memoize` `m_null_ends` 반영 (4차 초안) | 충족 |
| CBRD-28345 해시 조인 재작성 병합 (`bf34da9128`) | `hjoin_hash_key_values ()`가 64비트로 결합 후 32비트로 접기; runtime filter의 outer 키가 `mht_valhash64 ()`; build lane dedup이 두 build 키를 값으로 비교(한 해시 타입 쌍은 각자 도메인을 유지하므로 probe-build 비교 함수를 쓰면 BIGINT를 INT로 읽음); batch 해시가 타입별로 `mht_valhash64 ()`와 같음 | 충족 (CI `sql`, `medium` PASS, 스모크 13쌍 HJ == NL) |
| A/C "파티션으로 나뉘는 HASH JOIN: 직렬 split, 병렬 split" | 새 해시 조인의 spill 경로로 바뀜. `cbrd_28060_hash_join_split` 답지에 `method: hybrid` 28개, 직렬 spill 14개, 병렬 spill 14개 | 충족 (CI `sql` PASS) |
| DOUBLE/MONETARY -> FLOAT overflow (`c8bd766284`) | `tp_numeric_overflow ()`가 `isinf ((float) number)` | 충족 |
| JSON BIGINT 범위 문자열 (`9594b5cdc1`) | `mr_cmpval_json_number ()`와 `mht_hash_json ()`이 `tp_json_scalar_to_number ()` 공유 | 충족 |
| 리팩터 4개 (`8e1c1624c0`, `f6ec2eb3bb`, `f4f3549879`, `dc8165cb13`) | 계산 결과 동일. 새 단언문 2개는 호출처 3곳(FLOAT, DOUBLE, MONETARY)에서 성립(`fesetround`, `-ffast-math` 없음); `mht_valhash ()`를 `UINT_MAX`로 부르는 곳 0 (`ws_vmop ()`, `partition_prune_hash ()`만 호출) | 충족 |

- **JIRA 판정**: 충족.

## TC PRs

판정 기준: 두 TC PR의 증분이 새 엔진 커밋과 develop 병합이 바꾼 출력을 덮고, `sql`, `sql_by_cci`, `medium`, `shell`이 이 PR 때문에 실패하지 않을 것.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| FLOAT 반올림 경계 (`c8bd766284`) | `#4190` `6b541c290d` `cbrd_28060_numeric_convert`, `ae450cfd64` `cbrd_25054`(`±3.5E+38` overflow 유지) | 충족 |
| JSON BIGINT 범위 문자열 (`9594b5cdc1`) | `#4190` `f446e75fa5` `cbrd_28060_json_integer_compare` | 충족 |
| 해시 조인 재작성 뒤 trace (`bf34da9128`) | `#4190` `d792331598` 답지 43개, `#4897` `41a13f7e03` 답지 6개: trace 줄만 바뀜, 결과 행 변경 0 | 충족 |
| HASH GROUP BY spill 콜레이션/JSON | `#4897` `83d53f4f34`, `e808c90b01` | 충족 |
| 64비트 해시와 FLOAT 변환이 바꾼 기존 shell 답지 (4차 초안 5건) | `#4897` `58773441ba`가 `cbrd_26659_cs`, `bug_bts_9771`, `cbrd_20510`, `cbrd_27361`, `cbrd_24501_cubrid` `_02` 갱신; `_05` 누락 | 부분 (Blocking 1) |

- TC 파일 점검: `;`이 든 새 주석은 `--` 줄이라 CTP가 문장을 자르지 않는다(`ae450cfd64`가 답지 변경 없이 주석만 바꾸고 CI `sql` PASS).
- **TC 판정**: `#4190` 승인 유지(3차 Approve 뒤 증분은 trace, 주석, `cbrd_25054`). `#4897` 수정 필요(`_05_cubrid_dblink_ddl.answer` 1개).

## TLA+ Verification

- **판정**: 생략 (사용자 요청: `tla 없이` 증분 리뷰).
- **RESULT:** SKIPPED (user-requested)

## Runtime Verification

- **CI (`gha-ci` run `47330389538`, engine `dc8165cb13`, `#4190` `d792331598`, `#4897` `41a13f7e03`)**: `build (debug|release)`, `code-style`, `cppcheck`, `license`, `memory-monitor-check`, `pr-style` SUCCESS. `test_sql` 18,039건 PASS (optdebug), `test_medium` 975건 PASS.
  - `test_sql_by_cci` 18,039건 중 1 NOK `_36_guava/cbrd_26258/join_orderby_skip.sql`(spill trace에 `reversed: true` 4줄): 12-03 이후 207개 run 중 38개에서 같은 case 실패(develop TC 브랜치 run 3개 포함) -> develop flake.
  - `test_shell` 3,787건 중 2 NOK: `cbrd_24501_cubrid`(Blocking 1), `cbrd_28491`(skew: 엔진 수정 `2e2092fc5d` (CBRD-28491)가 merge-base `19d436cc48`보다 18분 늦게 develop에 들어가 head에 없음, TC는 `tc/pr-8525`에 있음, core는 `pt_convert_dblink_merge_query ()`).
- **4차 초안 증거 (`318e9bd6ba`)**: CI run `46772477318`(`sql`, `sql_by_cci`, `medium` PASS), 로컬 CTP `sql` 445/445, `shell` 2/2, CS 스모크 FLOAT 경계 8건, JSON 경계 15쌍.
- **CS 모드 optdebug 스모크 (CI tarball `dc8165cb13`, `libcubrid.so` sha256 `c5a15e0f6895a6e9...`, `en_US.utf8`, `data_buffer_size=512M`, `parallelism=4`)**: probe `tb` 120,000행, build `ts` 51행. 키 쌍 13개(INT=INT, SMALLINT=BIGINT, BIGINT=NUMERIC(20,2), INT=DOUBLE, FLOAT=DOUBLE, NUMERIC(12,3)=INT, `utf8_en_ci` 대소문자, CHAR=VARCHAR, 두 키, DOUBLE `-0.0`/`0.0`, build 쪽 3개)에서 `USE_HASH`와 `USE_NL`의 `COUNT`, `SUM`이 모두 같다.
  - 병렬 probe(`parallel workers: 4`)와 직렬 probe(`PARALLEL(0)`, 8쌍) 모두 일치. 직렬에서 `tb`가 `batch pages: 1625 (row path: 0)`, `ts`가 `batch pages: 1 (row path: 0)`이고 `RUNTIME FILTER (keys: 51, rows: 120000, dropped: 114000)`가 NL의 6,120행을 그대로 남긴다(J1).
  - `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 재실행: 결과 줄 차이 0줄, 서버 로그 assert 0건.
- **develop drift**: develop `7c02f03bcb`가 merge-base보다 25커밋 앞서고 같은 파일을 건드린 5커밋에 새 해시 계산이 없다. `git merge-tree` 충돌 0.
