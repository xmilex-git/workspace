# PR #8525 코드 리뷰 보고서 (4차, 증분)

**PR:** [CUBRID/cubrid#8525](https://github.com/CUBRID/cubrid/pull/8525)
**제목:** [CBRD-28060] Make hashing follow comparison and remove its inefficiencies
**작성자:** youngjinj
**HEAD SHA:** `318e9bd6ba5502d6c68fa49d0fc27ca5a82a219a` (develop merge-base `1b7415b8ff`, 증분 범위 `2ac2d3e7cc..318e9bd6ba` 7커밋: develop 병합 4, 엔진 수정 3)
**JIRA:** CBRD-28060 (Improve Function/Performance, Develop) / 연관: CBRD-27798 (Duplicate, Closed)
**TC PR:** CUBRID/cubrid-testcases#4190 (`tc/pr-8525` `aa2604e20f`) / CUBRID/cubrid-testcases-private-ex#4897 (`tc/pr-8525` `e808c90b01`)
**리뷰 일시:** 2026-12-02
**리뷰 결정:** (grill 확정 대기)

> **TL;DR** (Blocking): 증분 엔진 수정 3건(`c8bd766284` FLOAT 반올림 overflow 통일, `9594b5cdc1` JSON BIGINT 범위 정수 문자열 비교/해시 일치, `849263bd90` 주석 정리)과 develop 병합 4건의 충돌 해결에서 엔진 결함은 나오지 않았고, CI의 `sql`(18,038건), `sql_by_cci`(18,038건), `medium`(975건)과 포스트-CI `#4190` 445건이 모두 통과했다. 그러나 CI `test_shell`(run `46772477318`, 3,760건)에서 실패한 5건 모두 이 PR 변경의 직접 영향이며 `#4897`이 답지를 갱신하지 않았다.

## Summary

- **변경 요약**: DOUBLE/MONETARY의 FLOAT 변환 overflow를 `isinf ((float) number)`로 통일하고, JSON 정수 문자열(`tp_json_scalar_to_number ()`)을 비교와 해시가 함께 BIGINT로 읽도록 바꿨으며, `1b7415b8ff`까지 develop을 병합했다(CBRD-28181 hash GROUP BY spill, CBRD-28289 고정 NUMERIC 헤더, `memoize` `m_null_ends` 충돌 해결).
- **주요 이슈**: `#4897` 미갱신 shell TC 5건(`cbrd_24501_cubrid`, `cbrd_26659_cs`, `bug_bts_9771`, `cbrd_20510`, `cbrd_27361`). 엔진 PR `#8525`와 공개 TC PR `#4190`은 차단 결함이 없다.
- **확인 필요 사항**: 없음 (엔진 PR의 기존 미응답 코멘트 5개 스레드는 모두 작성자가 코드·PR 본문·JIRA Specification Changes로 응답해 해소했다).

---

## Findings

### Blocking (must fix)

- `CUBRID/cubrid-testcases-private-ex#4897` `shell/_38_fig/cbrd_24501_dblink_dml/cbrd_24501_cubrid` (`_02_cubrid_dblink_dml_type-3`, `_05_cubrid_dblink_ddl-6`): `c8bd766284`가 `tp_numeric_overflow ()` (`src/object/object_domain_convert.cpp:192-195`)에서 `±3.402823467E+38`을 `±FLT_MAX`로 반올림해 허용하면서 `_02_cubrid_dblink_dml_type.sql:54-55`의 두 `INSERT`가 오류 없이 성공한다 -> `dblink` (원격 DB 연결 기능) 오류 2건이 사라지고 `-3.402823e+38`, `3.402823e+38` 두 행이 추가되어 이후 `auto_increment` 번호가 5..9에서 7..11로 밀리며 CI `test_shell` shard 19가 실패한다.
```sql
insert into type_support@srv1 (T_FLOAT) values(-3.402823467E+38);
insert into type_support@srv1 (T_FLOAT) values(3.402823467E+38);
```
- `CUBRID/cubrid-testcases-private-ex#4897` `shell/_40_guava/cbrd_26659/cbrd_26659_cs` (`cbrd_26659_cs-45`, `-46`, `-65`, `-70`): 64비트 값 해시가 HASH 파티션 `s4_hash`의 행 배치를 바꿔 `s4_hash__p__p0`과 `s4_hash__p__p1`의 `OOS` (페이지 외부 저장 객체) 행 수와 크기가 서로 뒤바뀌었다(`1 3 15120` <-> `1 5 25200`) -> CI `test_shell` shard 45가 `cbrd_26659_cs.sh`와 `cbrd_26659_cs_stats.answer`에서 실패한다.
- `CUBRID/cubrid-testcases-private-ex#4897` `shell/_06_issues/_13_1h/bug_bts_9771` (`bug_bts_9771-16`): 3차 리뷰에서 지적한 `insert_with_subquery_level513_err.answer`의 unique 위반 파티션 이름 변경(`foo__p__p0` -> `foo__p__p2`)이 `524301263b`에서 누락됐다 -> CI `test_shell` shard 33이 실패한다.
- `CUBRID/cubrid-testcases-private-ex#4897` `shell/_06_issues/_16_2h/cbrd_20510` (`cbrd_20510-1`, `-2`) 및 `shell/_06_issues/_26_2h/cbrd_27361` (`cbrd_27361-1`, `-2`): 2차·3차 리뷰에서 지적한 두 TC 답지가 아직 갱신되지 않았다 -> `XASL` (실행 계획 트리) 캐시 축소(`Usage Percent: 0.01%` vs `0.02%`)와 `numeric_round_quotient_to_real ()` 1회 반올림(`7001 / 73500527`, `1 / 7000` vs `7000 / 73493527`, `0 / NULL`) 차이로 CI `test_shell` shard 20, 32가 계속 실패한다.

## JIRA -> Engine PR

판정 기준: 3차 리뷰의 보류 조건(develop 병합 충돌 해결 검증 및 `/run all` 확인)과 증분 커밋 3건의 스펙 정합성이 모두 충족돼야 한다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| develop 병합 충돌 해결 (`c75e796936`, `9b68679d27`, `0243b7026e`, `318e9bd6ba`) | `qdata_copy_agg_hkey ()`가 `key->hash`를 복사해 `qexec_gby_spill_group ()`과 `qdata_hash_agg_hkey ()` 단언문 일치; `qexec_sq_batch_add ()` 64비트 결합 일치; CBRD-28289 `digits`·`FIXED_TO_FLOAT_NUMERIC` 및 `memoize` `m_null_ends` 반영 | 충족 (`sql`, `sql_by_cci`, `medium`, `gby_spill_*` PASS) |
| DOUBLE/MONETARY -> FLOAT overflow 통일 (`c8bd766284`) | `tp_numeric_overflow ()`가 `isinf ((float) number)` 사용, `NaN`은 기존과 동일하게 `false` | 충족 (`cbrd_28060_numeric_convert` Case 4 및 CS smoke PASS) |
| JSON BIGINT 범위 문자열 비교/해시 일치 (`9594b5cdc1`) | `mr_cmpval_json_number ()`와 `mht_hash_json ()`이 `tp_json_scalar_to_number ()` 공유, `tp_atobi ()` 에러 미설정 확인 | 충족 (`cbrd_28060_json_integer_compare` 및 CS smoke 15쌍 일치) |
| 기존 리뷰 스레드 5건 해소 | 성능 수치(TPC-H SF10 `instructions:u`), `euckr_bin`·FLOAT·JSON·HASH GROUP BY 스펙 변경을 PR 본문·JIRA에 반영 | 충족 |

- **JIRA 판정**: 충족 (엔진 PR `#8525` 단독으로 승인 가능).

## TC PRs

판정 기준: `#4190`과 `#4897`의 증분 변경이 새 엔진 커밋을 덮고, `sql`, `sql_by_cci`, `medium`, `shell` 전 스위트를 통과해야 한다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| FLOAT 반올림 경계 (`c8bd766284`) | `#4190` `6b541c290d` `cbrd_28060_numeric_convert` Case 4 + `cbrd_25054` 답지 | 충족 |
| JSON BIGINT 범위 문자열 (`9594b5cdc1`) | `#4190` `f446e75fa5` `cbrd_28060_json_integer_compare` 경계 9건 추가 | 충족 |
| 포스트-CI `#4190` 리뷰 반영 (`0d88cea711`..`aa2604e20f`) | `bug_bts_7404`, `bug_bts_8364` 수정 및 develop 통과 중복 TC 2건 제거 | 충족 (로컬 CTP 445/445 PASS) |
| HASH GROUP BY spill 콜레이션/JSON (`c75e796936`) | `#4897` `83d53f4f34`, `e808c90b01` `cbrd_28060_gby_spill_{collation,json}` | 충족 (로컬 CTP 2/2 PASS) |
| 기존 shell TC 갱신 (파티션 13건 외 미갱신 5건) | `#4897` `524301263b`가 13건 갱신했으나 5건 누락 | 미충족 (Blocking 1-4) |

- TC 파일 점검: `#4190` 수정 파일 모두 대응 `.answer`를 갖추며 헤더 `;` 혼입이 없다. `#4897`은 신규 6건과 갱신 13건은 정상이나, PR 본문 3절이 전체 `test_shell`이 아닌 일부 TC 실행 결과만 실어 CI 5건 실패가 드러나지 않았다.
- **TC 판정**: `#4190` 승인 가능, `#4897` 수정 필요 (실패 5건 갱신 후 `/run all` 또는 shell 재실행 필요).

## TLA+ Verification

- **판정**: 생략 (사용자 요청: `tla 없이` 증분 리뷰).
- **RESULT:** SKIPPED (user-requested)

## Runtime Verification

- **CI (`gha-ci` run `46772477318`, engine `318e9bd6ba`, `#4190` `c8bb27ffc1`, `#4897` `83d53f4f34`)**: `build (debug)`/`build (release)`/`code-style`/`cppcheck`/`license`/`memory-monitor-check`/`pr-style` SUCCESS, `test_medium` (975건, optdebug) PASS, `test_sql` (18,038건, optdebug) PASS, `test_sql_by_cci` (18,038건, release) PASS, `test_shell` (3,760건, optdebug) FAIL (5 NOK: `cbrd_24501_cubrid`, `cbrd_20510`, `cbrd_27361`, `bug_bts_9771`, `cbrd_26659_cs` — 최근 타 PR 19건 `failed.list`에 0회 등장, 모두 PR `#8525` 영향으로 확인).
- **로컬 검증 바이너리**: `gha-ci` run `46772477318` optdebug tarball (`318e9bd6ba`, `libcubrid.so` sha256 `a7164fe856a224cf17fab5d3519ad81328272e77d209716be974d34ed3a58821`).
- **컨테이너 CTP 포스트-CI 검증 (`PR=8525`, `pinned=data_buffer_size=512M,parallelism=4,max_parallel_workers=100`)**:
  - `sql _13_issues/_12_2h _36_guava/cbrd_28060` (`#4190` `aa2604e20f11`): 445 OK / 0 NOK / 0 cores.
  - `shell _40_guava/cbrd_28060/cbrd_28060_gby_spill_collation _40_guava/cbrd_28060/cbrd_28060_gby_spill_json` (`#4897` `e808c90b0177`): 2 OK / 0 NOK / 0 cores.
- **CS 모드 optdebug 스모크 (`en_US.utf8`, `data_buffer_size=512M`, `parallelism=4`)**: `c8bd766284` FLOAT 경계 8건(`±3.4028235E38` -> `±3.402823e+38`, 중간값 3건 overflow, `NaN` -> `nan`) 및 `9594b5cdc1` JSON 경계 15쌍(`"9007199254740993"`, `"-9223372036854775809"`, `""`, `"   "`, `"-0"`, 70자리 `"00...01"` 등) `HASHJOIN`(trace `BUILD rows: 8, PROBE rows: 15`) == `NL` 15행 일치. `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 재실행: 통계 밀리초 외 결과 차이 0줄, core 0, 서버 로그 assert 0건.
