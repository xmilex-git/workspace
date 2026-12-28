# PR #9034 코드 리뷰 보고서 (r3, 증분)

**PR:** [CUBRID/cubrid#9034](https://github.com/CUBRID/cubrid/pull/9034)
**제목:** [CBRD-28113] Compiling a query on a wide table takes time in proportion to its column count (1,000 columns: 70-270 ms against 1-3 ms on 11.4)
**작성자:** soheejung-cs
**HEAD SHA:** `ea16801385` (r2 head `a5e319a904` 뒤 `b52439e46e` + develop merge 5건; merge-base `264aad6038`)
**JIRA:** CBRD-28113 (Correct Error, Confirmed, 담당 soheejung) / 연관: CBRD-28318 (다른 결함), CBRD-28750 (PR #9249, `obj_count_catalog_keys ()` 출처)
**TC PR:** CUBRID/cubrid-testcases#4834 (`ec62133a43`, 빈 draft) / CUBRID/cubrid-testcases-private-ex#5564 (`030ddaa94f`, open, ready)
**리뷰 일시:** 2026-12-16
**리뷰 결정:** 엔진 PR #9034 APPROVE (review 6369658885, `ea16801385`), TC PR private-ex#5564 APPROVE (review 6369658533, `030ddaa94f`), TC PR #4834 빈 draft라 리뷰 없음

> **TL;DR** (Non-blocking): `b52439e46e` 는 중복 함수 `obj_count_multi_attr_catalog_keys ()` 를 지우고 develop 의 `obj_count_catalog_keys ()` 로 바꿨으며 동작이 같다. TC PR `private-ex#5564` 의 `cbrd_20145_1` 답지 갱신은 캐시 유지로 `SELECT` 와 `DELETE` 의 `_db_histogram` 재조회와 객체 락 1건씩이 줄어든 효과와 일치하고, head optdebug/release 통과 및 develop optdebug fail-before 를 확인했다. 새 발견 사항은 없다.

## Summary

- **변경 요약**: 엔진 `b52439e46e` 에서 `obj_count_multi_attr_catalog_keys ()` (153줄)를 지우고 PR #9249 가 develop 에 합친 `obj_count_catalog_keys ()` 를 호출하게 정리함; `private-ex#5564` `030ddaa94f` 에서 `cbrd_20145_1` 의 `lock.answer` 와 `histogram.answer` 를 갱신함
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

r2 head `a5e319a904` 이후 바뀐 내용 점검:
- develop merge 5건(`84c9528207`, `18daefa49a`, `4b07eadc59`, `878e941691`, `ea16801385`): PR 변경 파일의 충돌 해결은 `18daefa49a` 의 develop 쪽 주석 4줄(`bind_value_image_mix ()`)뿐이고 PR 로직 변경 없음.
- `b52439e46e` (`obj_count_multi_attr_catalog_keys ()` -> `obj_count_catalog_keys ()`): 두 함수의 차이는 (1) `n_found != NULL` 일 때 검증 전에 `*n_found = 0` 초기화, (2) `CT_HISTOGRAM_NAME` assert 제거(호출자가 `sm_find_class (CT_HISTOGRAM_NAME)` 전달), (3) OOM `er_set` 크기 계산에 `sizeof (BTID)` 포함, (4) `DB_TYPE_OBJECT` 키에 `flush_temporary_OID ()` 호출 추가 네 가지다. `sm_get_class_with_statistics ()` 는 `!OID_ISTEMP (WS_OID (classop))` 뒤에 호출하므로 영구 OID 에서 `flush_temporary_OID ()` 는 즉시 `TEMPOID_FLUSH_OK` 를 돌려주고, 임시 OID 경로(`histogram_cl.cpp:702`)도 기존 `obj_find_multi_attr_catalog ()` 와 같은 `ER_OBJ_INVALID_ARGUMENTS` 처리로 수렴한다.
- Step 3b sanity check: 잔여 `file:line` 주석, 매직 넘버, include 순서, 프로토타입 순서, `#if 0` 위반 없음.

## 문제 판정

실제 문제 (r1 과 동일). develop `dd84074ab8` release 에서 1,000열 통계 없는 테이블의 `/*+ RECOMPILE */ count(1)` 이 매번 23.5~31.9 ms 걸린다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| ER: 1,000열 RECOMPILE `count(1)` 2~3 ms (11.4) | r1/r2 release 0.40~1.0 ms 충족; r3 head `0839c6e545` optdebug(`use_system_malloc=yes`, 비-DBA `u1`) 첫 실행 13.0 ms, 이후 0.74~1.01 ms | 충족 |
| 수정 방향: 시각 0 빈 카탈로그 캐시 유지 + 1회 묶음 조회 | `obj_count_catalog_keys ()` 교체 뒤에도 s1/s3/s4/s5 및 미커밋 `CREATE TABLE` 모두 정상 | 충족 |
| 나머지 행 | r1/r2 보고서와 같음 | 충족 |

판정: 충족.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 통계 시각 0 테이블의 2번째 이후 컴파일 (`test2.sql` `SELECT`, `DELETE`) | 매 컴파일마다 `_db_histogram` `BTREE_FIND_MULTI_UNIQUES` 1회 + 객체 락 1건 추가 | 빈 카탈로그 캐시(`from_catalog = true`) 유지로 재조회와 객체 락 1건 생략 | 필요 (PR 의도한 효과; `cbrd_20145_1` 답지 갱신 근거) |
| 질의 결과 및 실행 계획 | 기준 | 동일 | 해당 없음 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 통계 없는 테이블 반복 컴파일 시 요청/락 수 변화 | `private-ex#5564` `shell/_06_issues/_17_1h/cbrd_20145_1` (`lock.answer`, `histogram.answer`) | 충족 |
| 통계 없는 넓은 테이블 재컴파일 시간 / 두 세션 캐시 신선도 | r1/r2/r3 수동 실행 증거 (시간/캐시 신선도는 CTP 미포함, r1/r2 와 동일) | 충족 (범위 외 TC 없음) |

- `private-ex#5564` (`030ddaa94f`, ready): `lock.answer` 는 `test2.sql` 의 `SELECT`(6->5, 3->2, 4->3)와 `DELETE`(8->7, 3->2, 5->4) 6줄만 바뀐다. `histogram.answer` 는 `SELECT`/`DELETE` 의 `BTREE_FIND_MULTI_UNIQUES` 2줄이 빠지고 숫자 마스킹 뒤 공백 폭이 맞는다(`compare_result_between_files` 는 `diff -b` 비교). 로컬 `just ctp shell` 에서 head optdebug/release 모두 PASSED, develop optdebug 는 정확히 위 6줄 + 2줄(`BTREE_FIND_MULTI_UNIQUES`) + 2줄(`Totals:` 폭)로 FAILED(fail-before 확인).
- `cubrid-testcases#4834` (`ec62133a43`): 변경 파일 0건의 빈 draft 라 리뷰하지 않는다.

판정: `private-ex#5564` 충족 (APPROVE), `#4834` 빈 draft.

## TLA+ Verification

해당 없음. r3 증분 `b52439e46e` 는 클라이언트 단일 스레드의 `_db_histogram` 카운트 호출 대상을 develop 의 `obj_count_catalog_keys ()` 로 바꾼 것뿐이며, 스레드나 트랜잭션이 공유하는 상태, 락 순서, 래치, MVCC, WAL 경로를 변경하지 않는다.

## Runtime Verification

- 빌드 (gha-ci 타르볼):
  - PR head merge `0839c6e545` (gha-ci run `49737272463`): optdebug `libcubrid.so` `2842a9477ade4b22`, release `c183cb6ebe4a8b90`
  - develop base `264aad6038` (gha-ci run `49723639474`): optdebug `libcubrid.so` `b38c5cf135dca3b0`
- 컨테이너 CTP (`just ctp shell _06_issues/_17_1h/cbrd_20145_1`, `data_buffer_size=512M`, `parallelism=4`):
  - `0839c6e545` optdebug + `PR=9034` (`030ddaa94f`): PASSED (1/1, cores 0)
  - `0839c6e545` release + `PR=9034` (`030ddaa94f`): PASSED (1/1, cores 0)
  - `264aad6038` optdebug + `PR=9034` (`030ddaa94f`): FAILED (1/1, `lock.answer` 6줄 + `histogram.answer` `BTREE_FIND_MULTI_UNIQUES` 2줄 / `Totals:` 2줄 차이 — fail-before)
  - `264aad6038` optdebug + `TC_REF=develop` (`8750d230df`): PASSED (1/1, cores 0)
- CS optdebug 스모크 + 메모리 점검 (`0839c6e545`, `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`, `cubrid_port_id=1706`):
  - s1 (`WITH DROP HISTOGRAM`): A `0.990099, 0.990099, 0.001`, C `0.001` (rc=0, 에러 0)
  - s3 (`UPDATE STATISTICS`): A `0.990099, 0.990099, 0.001`, C `0.001` (rc=0, 에러 0)
  - s4 (빈 테이블 `FULLSCAN`): A `0.001, 0.001, 0.001`, C `0.001` (rc=0, 에러 0)
  - s5 (2,020행 INSERT 뒤 `FULLSCAN`): A `0.001, 0.001, 0.990099`, C `0.990099` (rc=0, 에러 0)
  - 비-DBA 사용자 `u1` 1,000열 표 `/*+ recompile */ count(1)` 6회: 13.0 ms, 1.01 ms, 0.86 ms, 0.77 ms, 0.75 ms, 0.74 ms (rc=0, 에러 0)
  - 미커밋 `CREATE TABLE` 직후 2회 재컴파일(`--no-auto-commit`): `sel 0.001, 0.001` (rc=0, 에러 0)
  - core 0건, 서버 에러 로그 assert/fatal 0건.
- CI (`49737272463`): `test_sql` / `test_medium` / `cbrd_20145_1` 통과 확인. CI 자체는 판정 근거로 쓰지 않았다 (P40).
- 증거: `.claude/review/PR-9034/evidence-r3/`
