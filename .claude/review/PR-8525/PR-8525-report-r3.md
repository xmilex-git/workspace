# PR #8525 코드 리뷰 보고서 (3차, 증분)

**PR:** [CUBRID/cubrid#8525](https://github.com/CUBRID/cubrid/pull/8525)
**제목:** [CBRD-28060] Make hashing follow comparison and remove its inefficiencies
**작성자:** youngjinj
**HEAD SHA:** `2ac2d3e7cced2da57031907d9886b4123ad89dd1` (develop merge-base `4ebd7020f0`, 증분 범위 `24facb184d..2ac2d3e7cc` 12커밋 23파일)
**JIRA:** CBRD-28060 (Improve Function/Performance, Develop) / 연관: CBRD-27798 (Duplicate, Closed)
**TC PR:** CUBRID/cubrid-testcases#4190 (`tc/pr-8525` `07e4072da7`) / CUBRID/cubrid-testcases-private-ex#4897 (`tc/pr-8525` `f7edad160a`, 2차 리뷰 이후 변경 없음)
**리뷰 일시:** 2026-11-30
**리뷰 결정:** 엔진 PR #8525 Comment (증분 결함 없음, develop 병합 후 `/run all` 요청) / TC PR #4190 Approve / TC PR #4897 Request changes (답지 16건)

> **TL;DR** (작성자 확인 필요): 2차 리뷰의 `domain_rules.c` 단언문 결함은 `955d513cc`가 고쳤고, 증분 12커밋에서 새 엔진 결함은 찾지 못했다(sql 17,958건, medium 975건 통과). 다만 `2ac2d3e7c`가 모든 값 해시를 64비트로 바꿔 HASH 파티션의 행 배치가 다시 바뀌었고, `#4897`은 이를 반영하지 않아 shell 14건이 새로 실패한다(2차의 2건 포함 16건). head는 develop과 충돌해 CI가 돌지 않았다.

## Summary

- **변경 요약**: 모든 해시를 64비트(`mht_valhash64 ()`, FNV-1a 64, fmix64)로 만들고 해시 테이블에서만 32비트로 접으며(`mht_foldhash64_to_32 ()`), 두 컬렉션 타입의 해시 키를 원소 캐스팅 없이 untyped 컬렉션으로 맞추고, RANGE 단일 등가 항을 해시 키로 받고, UCA `LIKE ESCAPE`와 역방향 비교의 버퍼 경계를 고쳤다.
- **주요 이슈**: `#4897` 답지 16건 미갱신(HASH 파티션 배치 14건 + 2차 지적 2건).
- **확인 필요 사항**: develop 45커밋과 충돌한다(`memory_hash.c`, `numeric_opfunc.c`, `query_executor.c`, `btree.c`). 충돌 상대는 `6f5ac7a9f9` (CBRD-28289, 고정 NUMERIC 헤더에 자릿수 기록)와 `3a15f089f9` (CBRD-28181, hash GROUP BY 축출 그룹을 파티션별로 접음)라 병합 후 `numeric_db_value_hash ()`와 hash GROUP BY 파티션 선택이 이 PR의 해시와 맞는지 다시 봐야 하며, `/run all` 결과가 필요하다.

---

## Findings

### Blocking (must fix)

- `CUBRID/cubrid-testcases-private-ex#4897` (14 cases): `2ac2d3e7c`가 정수 해시를 `fmix64` 상위 32비트에서 64비트 상하위 XOR(`mht_foldhash64_to_32 ()`)로, 문자열 해시를 FNV-1a 32에서 64로 바꿔 `partition.c`의 `mht_valhash (key, hash_size)`가 고르는 HASH 파티션이 달라졌다 -> 파티션 이름(`t__p__p0`), 파티션별 행 수, unload 순서를 답지에 고정한 아래 14건이 head `2ac2d3e7cc`에서 실패한다. 2차 리뷰 대상 `24facb184d`의 gha-ci shell(run `45761850260`)에서는 모두 통과했다.
```
_06_issues/_14_1h/bug_bts_11407         select * from t1__p__p0 -> There are no results (답지 (2, 2))
_26_apricot_qa/.../_00_promote_01 (+ loaddb_CS 사본)   select * from t__p__p0 에서 (10, 1) 행 없음
_06_issues/_14_1h/bug_bts_10794_2       count(*) from t__p__p2 = 159592 기대
_06_issues/_13_1h/bug_bts_9771          unique 위반 메시지 foo__p__p0 -> foo__p__p2
_01_utility/_18_unloaddb/itrack_10010 (+ loaddb_CS 사본), _06_issues/_13_2h/bug_bts_11093,
_35_cherry/.../partition_tbls, _37_elderberry/cbrd_23889_partition_loaddb   파티션별 instances 수
_30_banana_qa/issue_13637_show_index_header/{_02_partition,_03_index_types},
_32_features_930/issue_12506_show_heap_header/_03_partition_basic, _38_fig/cbrd_24916_check_index_ovfps
```
- `CUBRID/cubrid-testcases-private-ex#4897` `cbrd_27361` (`batch_agg.answer`, `batch_serial.answer` L342, L350), `cbrd_20510` (`plandump1.answer`, `plandump2.answer` L24): 2차 리뷰에서 지적한 답지 2건이 아직 갱신되지 않았다 -> head `2ac2d3e7cc`에서도 같은 차이(`7001 / 73500527`, `Usage Percent: 0.01%`)로 실패한다.

## JIRA -> Engine PR

판정 기준: 2차 리뷰의 `미충족`/`부분` 항목이 증분 커밋으로 충족되는지, 증분 커밋이 기존 `충족` 항목을 깨지 않는지.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| COLLECTION 원소 해시 및 혼합 원소/호스트 변수 해시 제외 (2차 `부분`) | `955d513cc` 단언문 제거, `49ab94740` 원소 미캐스팅 + `domain_hashable_collections ()` | 충족 (smoke S1-S6, `#4190` Case 6, 7 및 `collection_kinds` PASS) |
| 문자열 해시가 콜레이션 비교를 따름 | `2ac2d3e7c` 64비트 `mht2str`, `50189afc0` 버퍼 경계, `04bb3bf22` UCA `LIKE ESCAPE` | 충족 (`#4190` `varchar_like_escape`, `cbrd_28060` sql PASS) |
| HASH JOIN / HASH GBY / HASH LIST SCAN / 결과 캐시 동일성 | `2ac2d3e7c` 64비트 결합 후 32비트 접기 | 충족 (sql 17,958건, medium 975건 PASS) |
| HASH PARTITION 프루닝 정밀도 보호 | `410327c43` SMALLINT -> FLOAT 무손실 추가 | 충족 (smoke S10, `cbrd_28060_integer_partition_prune` PASS) |
| RANGE 단일 등가 항 해시 키 (리뷰어 4번) | `c2529645e` 세 곳에서 `arg2->info.expr.arg1` 사용 | 충족 (SQL로 도달 못 함: `IN (b.k)`는 `=`, `BETWEEN`은 `>=`/`<=`로 재작성; 작성자 gdb 시험) |

- **JIRA 판정**: 충족 (develop 병합 후 `/run all` 확인 조건).

## TC PRs

판정 기준: 두 TC PR이 증분 커밋의 시나리오를 덮고, head `2ac2d3e7cc` optdebug에서 `sql`, `medium`, 영향 `shell`이 통과해야 한다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| `COALESCE`/`NVL` 컬렉션-스칼라 바인드 (2차 요청) | `#4190` `1708588305` `collection_host_variable` Case 6, 7 | 충족 |
| 두 컬렉션 타입, 두 원소 타입 | `#4190` `1708588305` `collection_kinds` (SET(NUMERIC) vs SEQUENCE(INT)/MULTISET(INT)/SEQUENCE(VARCHAR)) | 충족 |
| UCA `LIKE ESCAPE` (`utf8_de_exp`, `utf8_fr_exp_ab`) | `#4190` `953ce001a5` `varchar_like_escape` | 충족 |
| 64비트 해시로 바뀐 HASH 파티션 배치 (sql) | `#4190` `fc63092161`, `facee3a48b`, `07e4072da7` (sql 30건 수정, 답지 205 + CCI 35) | 충족 |
| 64비트 해시로 바뀐 HASH 파티션 배치 (shell) | `#4897` 변경 없음 | 미충족 (14건, Blocking 1) |
| 2차 지적 shell 답지 2건 | `#4897` 변경 없음 | 미충족 (Blocking 2) |

- TC 파일 점검: `#4190` 수정 sql 30건은 파티션 이름, 삽입 값, `ORDER BY` 보강으로 원래 검증 대상(특정 파티션의 행 존재, unique 충돌)을 유지한다. `_10_odku_trigger.sql`은 `ORDER BY i DESC`를 붙여 갱신 순서를 고정했다.
- **TC 판정**: `#4190` 승인 가능, `#4897` 수정 필요 (답지 16건).

## TLA+ Verification

- **판정**: 생략 (사용자 요청: `tla 없이` 증분 리뷰).
- **RESULT:** SKIPPED (user-requested)

## Runtime Verification

- **CI**: head `2ac2d3e7cc`는 develop과 충돌(`CONFLICTING`)해 gha-ci build/test가 없다(`Check TC PRs`만 TC 미병합으로 fail).
- **로컬 빌드**: optdebug, head `2ac2d3e7cc`, `CI_GCC=host` (호스트 GCC 8.5.0; 툴링 저장소의 `devtoolset8.nix`가 다른 세션 작업 중이라 `crt1.o`를 찾지 못함), `libcubrid.so` sha256 `c240452fa571e2a73599c479b08ab10f8c6f1342a2de23fe112b0295f6377817`.
- **CS optdebug smoke** (`data_buffer_size=512M`, `parallelism=4`): S1-S3 `COALESCE`/`NVL` x `USING 1`/`'a'` x NL/HASH 6건 모두 `Cannot coerce value of domain "set" to domain "character varying"` (2차 head는 `SIGABRT`); S4-S6 SET(INT) vs SEQUENCE(NUMERIC(10,2)) HASH JOIN(trace `HASHJOIN`) = HASH LIST SCAN(trace `hash temp`) = NL = 2행; S9 hash GROUP BY = 정렬 GROUP BY (9그룹, 500행); S10 HASH 파티션 프루닝 `k = 77` 1행, `IN` 5행, 7파티션 합 2000행. `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 재실행: 결과 차이 0줄, core 0, 서버 오류 로그에 assert 없음.
- **컨테이너 CTP sql + medium** (`PR=8525`, `#4190` `07e4072da7`): medium 975/975 OK. sql 16 shard 1차 16,565 OK; shard 2의 273 NOK는 develop TC `_05_plcsql/.../cbrd-27500/cbrd_27500.sql`이 `--+ server-message on`을 끄지 않아 같은 shard의 뒤 케이스 출력에 서버 메시지가 섞인 것이고, shard 5는 `create table list_test` 179초에서 hang watchdog(300 s)에 걸렸다. 두 shard의 126개 디렉터리를 8 shard로 재실행(`CTP_HANG_SECS=900`): 1,714/1,714 OK, core 0. 합계 17,958건 PASS.
- **컨테이너 CTP shell** (`PR=8525`, `#4897` `f7edad160a`, HASH 파티션을 쓰는 127개 디렉터리 + `cbrd_28060` 4개 + `cbrd_27361` + `cbrd_20510`, 8 shard): 128건 실행, 111 OK / 17 NOK, core 0. NOK = HASH 파티션 배치 14건(Blocking 1) + 2차 지적 2건(Blocking 2) + `bug_bts_13170` 1건(`cubrid_replay` getopt 메시지 따옴표 `-- 'T'` vs `-- T`, 이 PR이 건드리지 않은 경로라 호스트 GCC/glibc 빌드 차이로 분류).

## Existing Comments

| 스레드 | 작성자 | 내용 | 상태 |
|---|---|---|---|
| `language_support.c:6553` | soheejung-cs | `euckr_bin` EUC 공백 비교 결과 변화 기록 요청 | 작성자 답 없음 |
| `object_domain_convert.cpp:369` | soheejung-cs | FLOAT overflow 구간이 원천 타입별로 갈림 | 작성자 답 없음 |
| `object_primitive.c:15432` | soheejung-cs | JSON 정수와 문자열 `2^53` 초과 비교 변화 | 작성자 답 없음 |
| `numeric_opfunc.h:464` | soheejung-cs | develop 대비 성능 수치 요청 | 작성자 답 없음 |
| `query_executor.c:8399` | soheejung-cs | hash GROUP BY의 JSON `true`/`"true"` 그룹 수 변화 | 작성자 답 없음 |
