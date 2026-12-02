# PR #8525 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8525](https://github.com/CUBRID/cubrid/pull/8525)
**제목:** [CBRD-28060] Make hashing follow comparison and remove its inefficiencies
**작성자:** youngjinj
**HEAD SHA:** `24facb184d398f8bc8226f5c158de879443924b3` (develop merge-base `4ebd7020f0f6533eb982cfd9d36bf2d6e645ddc4`)
**JIRA:** CBRD-28060 (Improve Function/Performance, Develop) / 연관: CBRD-27798 (Duplicate, Closed)
**TC PR:** CUBRID/cubrid-testcases#4190 (`tc/pr-8525` `f3c2d655cdba`) / CUBRID/cubrid-testcases-private-ex#4897 (`tc/pr-8525` `f7edad160aa5`)
**리뷰 일시:** 2026-11-26
**리뷰 결정:** 엔진 PR #8525 Request changes / TC PR #4190 Comment (1차 수정 확인, #8525 수정 후 COALESCE/NVL 회귀 TC 추가 요청) / TC PR #4897 Request changes

> **TL;DR** (Blocking): 1차 리뷰의 파티션 프루닝(조건절 값으로 불필요한 파티션을 실행 전에 제외하는 최적화), `lang_mht2str_utf8_exp ()`, `mht_valhash ()` 및 `#4190` 수정은 모두 정상 동작을 되찾았다. 그러나 `domain_hashable_resolve ()`가 `COALESCE`/`NVL` 컬렉션-스칼라 바인드 조합에서 `optdebug`(단언문이 켜진 디버그 빌드) 클라이언트를 `SIGABRT`로 종료하고, TC PR `#4897`은 `cbrd_27361`과 `cbrd_20510` 답지를 갱신하지 않아 `test_shell`이 실패한다.

## Summary

- **변경 요약**: `mht_valhash ()` 해시 통합 위에 무손실 정수 파티션 프루닝(`pt_comparison_keeps_key ()`), 역방향 2차 가중치 후행 공백 제거(`lang_mht2str_utf8_exp ()`), JSON/VOBJ/MIDXKEY 이중 혼합 제거(`is_mixed`)를 추가했다.
- **주요 이슈**: `src/query/domain_rules.c:3327` 단언문이 `COALESCE(b.s, ?)`/`NVL(b.s, ?)` 스칼라 바인드에서 실패하며, `#4897`의 `cbrd_27361`/`cbrd_20510` 답지가 `numeric_round_quotient_to_real ()`과 `XASL`(실행 계획 트리) 캐시 엔트리 축소를 반영하지 않았다.
- **확인 필요 사항**: 없음 (차단 결함 3건 모두 CS optdebug 프로브와 컨테이너 CTP로 재현했다).

---

## Findings

### Blocking (must fix)

- `src/query/domain_rules.c:3325-3329` (`domain_hashable_resolve ()`): `37d85cef35`가 `assert (false)`를 `DB_TYPE_NULL` 단언문으로 바꿨으나, 비병합 파생 테이블의 컬렉션(`SET`/`MULTISET`/`SEQUENCE`) 열을 `COALESCE(b.s, ?)` 또는 `NVL(b.s, ?)`와 스칼라 호스트 변수(`USING 1`, `USING 'a'`)로 조인하면 식이 `DB_TYPE_VARCHAR`로 결정돼 `qo_can_hash_terms ()` (`src/optimizer/query_planner.c:12240`)와 `pt_decide_hash_list_keys ()` (`src/parser/xasl_generation.c:7871`)가 `(SET/MULTISET/SEQUENCE, VARCHAR)`를 넘긴다 -> `optdebug` 빌드 `csql`은 시험한 10개 조합(`SET`/`MULTISET`/`SEQUENCE`, `USE_HASH`/`USE_NL`, `1`/`'a'`) 모두 L3327 단언문 실패(`rc=134`, `SIGABRT`)로 종료하고(merge-base `4ebd7020f0` 10건 모두 `rc=0`, `"Cannot coerce value of domain ... to domain \"character varying\"."`), `release` 빌드는 단언문을 건너뛰고 `false`를 반환해 정상 오류로 내려가므로 L3327 단언문을 지우고 `false`만 반환해야 한다.
```c
  if (unlikely (TP_IS_SET_TYPE (TP_DOMAIN_TYPE (first)) != TP_IS_SET_TYPE (TP_DOMAIN_TYPE (second))))
    {
      assert (TP_DOMAIN_TYPE (first) == DB_TYPE_NULL || TP_DOMAIN_TYPE (second) == DB_TYPE_NULL);
      return false;
    }
```
- `CUBRID/cubrid-testcases-private-ex#4897` `shell/_06_issues/_26_2h/cbrd_27361/cases/{batch_agg.answer,batch_serial.answer}` (L342, L350): `numeric_round_quotient_to_real ()` (`src/query/numeric_opfunc.c:7914`)가 `7000 / 7.0` (`NUMERIC -> DOUBLE`)을 1회 반올림해 `1.000000000000000e+03`(merge-base `9.999999999999999e+02`)으로 계산하면서 `batch_agg.sql` L85-86 결과가 `7000 / 73493527`, `0 / NULL`에서 `7001 / 73500527`, `1 / 7000`으로 바뀌었다 -> `just ctp shell` A/B에서 merge-base `4ebd7020f0`은 통과(5/5)하고 head `24facb184d`는 실패(`cbrd_27361-1`, `-2`)하므로 두 답지를 갱신해야 한다.
- `CUBRID/cubrid-testcases-private-ex#4897` `shell/_06_issues/_16_2h/cbrd_20510/cases/{plandump1.answer,plandump2.answer}` (L24): `XASL_CACHE_ENTRY`에서 `param_compares`와 `n_param_compares`를 제거해(`src/query/xasl_cache.h`, merge-base L122-123) `Usage Percent`가 `0.02%`에서 `0.01%`로 줄었다 -> `just ctp shell` A/B에서 merge-base `4ebd7020f0`은 통과(3/3)하고 head `24facb184d`는 실패(`cbrd_20510-1`, `-2`)하므로 답지를 갱신해야 하며, 최신 `develop`의 `59e357e086` (`CBRD-28032`)가 `src/query/xasl.h`에 필드를 추가했으므로 `develop` 병합 시 `0.01%` 유지 여부를 다시 확인해야 한다.

## JIRA -> Engine PR

판정 기준: JIRA `CBRD-28060` A/C와 중복 이슈 `CBRD-27798`의 모든 요구사항이 엔진 PR에서 회귀 없이 충족돼야 한다.

| 항목 | 상태 | 근거 |
|---|---|---|
| 문자열 8바이트/콜레이션 일치 해시 및 `euckr_bin` 비교 수정 | 충족 | `language_support.c:4659-4678` 공백 가드 확인, CS `head`/`malloc` Probe C (`utf8_fr_exp_ab`) 통과, `#4190` 30건 + `#4897` 2건(`trailing_space`, `locale`) CI PASS |
| NUMERIC `mod (2^61-1)` 해시 및 `CBRD-27798` 16자리/scale 불일치 해소 | 충족 | `numeric_opfunc.c` 구현, `#4190` `cbrd_28060_numeric_hash_list_scan.sql` CI `sql`/`sql_by_cci` PASS |
| JSON 값 비교/해시 및 `2^53` 초과 정수 비교 | 충족 | `object_primitive.c:15296`, `memory_hash.c:948` `is_mixed = true`, `#4190` JSON 4건 CI PASS |
| COLLECTION 원소 해시 및 혼합 원소/호스트 변수 해시 제외 | 부분 | `#4190` `collection_host_variable.sql` Case 1-5 CI PASS이나 `COALESCE(b.s, ?)`/`NVL(b.s, ?)` 스칼라 바인드가 `domain_rules.c:3327`에서 `SIGABRT` (Blocking 1) |
| HASH PARTITION 프루닝 정밀도 보호 | 충족 | `pt_comparison_keeps_key ()` (`xasl_generation.c:16913`) `domain_key_converts_losslessly ()` 전환, CS Probe A/A2 및 `#4190` `integer_partition_prune`/`datetime_partition_prune` PASS |
| 결과 캐시(MEMOIZE (중첩 루프 내부 스캔 결과를 외부 키별로 기억하는 캐시)/SUBQUERY CACHE/QUERY RESULT CACHE) 동일성 키 비교 | 충족 | `domain_key_values_identical ()` 구현, `#4190` `memoize.sql` `MEMOIZE` trace + `subquery_cache_collection.answer_cci` 및 `#4897` `result_cache` CI PASS |
| NUMERIC/문자열 1회 반올림 실수 변환 및 subnormal 수용 | 충족 | `numeric_round_quotient_to_real ()` (`numeric_opfunc.c:7914`) 구현, Probe D-sql `7000 / 7.0 -> 1.0e+03` 확인, `#4190` `numeric_convert` 및 `#4897` `float_loaddb` CI PASS |
| HASH JOIN 상위 비트 파티션 선택 / HASH GBY 1회 해시 및 컬렉션 샘플링 | 충족 | `query_hash_join.c`, `query_aggregate.cpp`, `query_executor.c` 구현, `#4190` `hash_join_split`/`hash_gby` CI PASS |

- **JIRA 판정**: 미충족 (`CBRD-28060`과 중복 `CBRD-27798`의 나머지 항목은 충족하나 COLLECTION 경로 Blocking 결함 `domain_rules.c:3327` 수정 필요).

## TC PRs

판정 기준: 공개 SQL PR `#4190`과 비공개 Shell PR `#4897`이 모든 A/C와 `CBRD-27798` 4개 재현 질의를 포함하고 `sql`, `sql_by_cci`, `medium`, `shell` 전 스위트에서 오류 없이 통과해야 한다.

| 시나리오 | PR / 위치 | 상태 | 근거 |
|---|---|---|---|
| 문자열/숫자/JSON/COLLECTION/HASH JOIN/HASH GBY | `#4190` `sql/_36_guava/cbrd_28060/` (50건: 문자열 30, 숫자 4, JSON 4, 컬렉션 9, BIT/HJ/GBY 3) | 충족 | CI `test_sql` (17,967건), `test_sql_by_cci` (17,967건), `test_medium` (975건) PASS (`f3c2d655cdba`) |
| 결과 캐시(MEMOIZE/SUBQUERY CACHE) | `#4190` `cbrd_28060_{memoize,subquery_cache_*}` (6건) | 충족 | `subquery_cache_collection.answer_cci` 재생성(`9db8e38df5`), `memoize.sql` `SHOW TRACE` 검증 추가(`71f48001f4`), `sql`/`sql_by_cci` PASS |
| 숫자/날짜 파티션 프루닝 및 컬렉션-NULL 바인드 | `#4190` `cbrd_28060_{integer,datetime}_partition_prune` (2건) + `collection_host_variable` Case 4-5 | 부분 | 1차 결함 2건 회귀 케이스 추가로 CI PASS, 신규 `COALESCE(b.s, ?)`/`NVL(b.s, ?)` 스칼라 바인드 케이스 미포함 |
| 1차 이후 수정 기존 SQL TC 304건 | `#4190` 파티션/DML/타임존 등 304개 파일 | 충족 | CI `test_sql`, `test_sql_by_cci`, `test_medium` 전수 PASS |
| `ignore_trailing_space=yes`, loaddb, locale, result cache | `#4897` `shell/_40_guava/cbrd_28060/` (4 디렉터리, 23파일) | 충족 | CI `test_shell` shards 15, 19, 20, 24에서 4건 모두 OK (`f7edad160aa5`) |
| 기존 Shell TC 갱신 및 영향 TC 26건 (`cbrd_27361`, `cbrd_20510` 포함) | `#4897` 기존 24파일 + 미갱신 2건 | 미충족 | CI `test_shell` 3,711건 중 4 NOK -> `cbrd_27744_sa`(타 PR/develop 61건 중 30회 실패)와 `apis_1125`(타 PR/develop 61건 중 4회 실패)는 flake 제외, `cbrd_27361`/`cbrd_20510` 2건은 CTP A/B로 PR `#8525` 변경 확인 |

- TC 파일 점검: `#4190` `cbrd_28060/` 58개 `.sql` 모두 대응 `.answer`(및 `.answer_cci` 1개)를 갖추며 `MERGEABLE` 상태다. `#4897`도 `MERGEABLE`이며 헤더 `;` 혼입 없이 신규 4건을 통과했으나 `cbrd_27361`, `cbrd_20510` 2건 답지가 누락됐다.
- **TC 판정**: `#4190` 현재 변경분은 전수 PASS (`#8525` 수정과 함께 `COALESCE`/`NVL` 회귀 TC 추가 권고), `#4897` 수정 필요 (`cbrd_27361`, `cbrd_20510` 답지 갱신 필수).

## TLA+ Verification

- **판정**: 생략 (사용자 요청: 1차 리뷰에서 `tla 단계는 스킵하고 진행 ㄱㄱ`).
- **RESULT:** SKIPPED (user-requested)

## Runtime Verification

- **CI (`gha-ci` run `45761850260`, engine `24facb184d`, `#4190` `f3c2d655cdba`, `#4897` `f7edad160aa5`)**: `build (debug)`/`build (release)`/`code-style`/`license`/`memory-monitor-check`/`cppcheck`/`pr-style` SUCCESS, `test_sql` (17,967건, optdebug) PASS, `test_sql_by_cci` (17,967건, release) PASS, `test_medium` (975건, optdebug) PASS, `test_shell` (3,711건, optdebug) FAIL (4 NOK: `cbrd_27361`, `cbrd_20510`, flake `cbrd_27744_sa`, flake `apis_1125`; `#4897` 신규 4건 OK).
- **로컬 optdebug 바이너리 (CI tarball)**: head `24facb184d` (`libcubrid.so` sha256 `28fc7bda97a4f14936d38f4a729d820c5ee047a9e3930d07ca74a362b3dad5bf`), merge-base `4ebd7020f0` (`libcubrid.so` sha256 `2a3379289ce056dfa49f8532821ca1b43989fc89e4e282db289962c996e36095`).
- **CS 모드 optdebug 대조 프로브 (`en_US.utf8`, `data_buffer_size=512M`, `parallelism=4`)**:
  - Probe A/A2 (파티션 프루닝): `tp_small` `= 1`/`IN(1,2)`/`? = k`, `tp_int` `= CAST(1 AS BIGINT)`, `RANGE(k+0)` `= 5`, `RANGE(TO_DAYS(d))` 모두 `head`와 `malloc`에서 1파티션으로 프루닝해 `base`와 같고, `k = 70000`은 `base` overflow 오류 대신 전 파티션을 읽어 비파티션과 같은 행을 반환한다.
  - Probe B/B2 (`domain_hashable_resolve ()` 스트레스): 기존 `b.s - ?`/`+ ?`/`CONNECT BY` `USING NULL`과 산술 식은 통과(`rc=0`)했으나 `COALESCE(b.s, ?)`/`NVL(b.s, ?)` `USING 1`/`USING 'a'` 10개 조합이 `head` `domain_rules.c:3327`에서 `SIGABRT`(`rc=134`) vs `base` `rc=0`. Probe B2 비컬렉션 58건(`DONT_REUSE_OID` (객체 식별자 재사용을 막는 테이블 옵션) 포함 `DB_TYPE_OBJECT`, `BLOB`, `CLOB`, `JSON`, `BIT`, `BIT VARYING`, `DATE`, `ENUM`, `COLLATE`)은 모두 `rc=0`이며 서버가 살아남았다.
  - Probe C (`utf8_fr_exp_ab`, `fr_FR` 활성화 + `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`): `head`와 `malloc` 모두 `rc=0` (`UPDATE STATISTICS WITH FULLSCAN` `3 tables, 6 columns`, `HASH JOIN` 10행 == `NO_HASH_JOIN`, `GROUP BY s` `hash: true` 11그룹 == `NO_HASH_AGGREGATE`, `PARTITION BY HASH(s)` 5건 각 1파티션 프루닝).
  - Probe D-sql (`numeric_round_quotient_to_real ()`): `SELECT CAST(7000 / 7.0 AS DOUBLE), (CAST(7000 / 7.0 AS DOUBLE) = 1000)` -> `base` `9.999999999999999e+02` / `0`, `head` `1.000000000000000e+03` / `1`.
- **컨테이너 CTP `shell` A/B (`PR=8525` `f7edad160aa5`, `_06_issues/_16_2h/cbrd_20510` `_06_issues/_26_2h/cbrd_27361`)**: `head-debug` (`24facb184d`) 0 OK / 2 NOK / 0 cores (`cbrd_20510-1,-2` `Usage Percent: 0.01%` vs `0.02%`, `cbrd_27361-1,-2` `7001 / 73500527`, `1 / 7000` vs `7000 / 73493527`, `0 / NULL`) vs `base-debug` (`4ebd7020f0`) 2 OK / 0 NOK / 0 cores.
