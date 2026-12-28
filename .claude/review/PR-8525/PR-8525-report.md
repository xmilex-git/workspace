# PR #8525 코드 리뷰 보고서 (5차, 증분)

**PR:** [CUBRID/cubrid#8525](https://github.com/CUBRID/cubrid/pull/8525)
**제목:** [CBRD-28060] Make hashing follow comparison and remove its inefficiencies
**작성자:** youngjinj
**HEAD SHA:** `6ce3caf567ec1cc09bfa17a614ab819f373bd37d` (develop merge-base `d4aef363ca`, 증분 `dc8165cb13..6ce3caf567` = develop 병합 3개 `4e51bd0ac1`, `704d1d6e1c`, `6ce3caf567`. 4차 보고서는 `PR-8525-report-r4.md`)
**JIRA:** CBRD-28060 (Improve Function/Performance, Develop, 본문 2026-12-07 한 줄 추가) / 연관: CBRD-27798 (Duplicate, Closed)
**TC PR:** CUBRID/cubrid-testcases#4190 (`tc/pr-8525` `8a60aede59`) / CUBRID/cubrid-testcases-private-ex#4897 (`tc/pr-8525` `f2b5c7aef4`)
**리뷰 일시:** 2026-12-07
**리뷰 결정:** 엔진 `#8525` 새 리뷰 없음 (4차 Approve 유지, 패치 동일) / `#4897` Approve 게시 (review `6220036741` @ `f2b5c7aef4`, 4차 Request changes 해제) / `#4190` 새 리뷰 없음 (3차 Approve 유지) (오케스트레이터 지시로 grill 없이 P41로 결정)

> **TL;DR** (Non-blocking): 엔진 head 이동분은 develop 병합 3개뿐이고 PR 자체 패치는 내용 차이 0줄이다. `#4897`이 4차 Blocking(`_05_cubrid_dblink_ddl.answer`)을 고쳤고, 그 뒤 커밋(`_02` 오류 케이스, trailing_space 축소, `bug_bts_11093` 병합 해소)도 head 빌드 shell CTP에서 답지와 같다(변경 dir 23개 모두 OK).

## Summary

- **변경 요약**: 엔진은 develop `19d436cc48..d4aef363ca`(50커밋) 병합만. `#4897` = `_05` 답지(`38626e41f7`), `_02`에 `±3.5E+38` 오류 케이스(`b264ebac83`), `cbrd_28060_trailing_space` `_03`/`_05` 축소(`52cd9476da`, `52dd6b9d6e`), `cbrd_27361` 주석(`9f01b043af`), develop 병합 3개(`f2b5c7aef4`가 `bug_bts_11093` 답지 2개 충돌 해소). `#4190` = en_cs TC 4개 삭제(`02b9d872b3`), develop 병합 3개.
- **주요 이슈**: 없음.
- **확인 필요 사항**: 없음.

---

## Findings

없음

## JIRA -> Engine PR

판정 기준: 4차에서 충족으로 본 항목이 새 head에서도 그대로인지, 12-07 본문 추가분이 PR과 맞는지.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| PR 고유 패치 (`git diff d4aef363ca 6ce3caf567` vs 4차 `git diff 19d436cc48 dc8165cb13`) | 9,413줄 대 9,413줄, `index`/`@@` 줄을 빼면 `query_planner.c` 한 hunk의 diff 정렬 차이 6줄뿐. head 이동분(`git diff dc8165cb13 6ce3caf567`)과 develop 이동분(`git diff 19d436cc48 d4aef363ca`)의 내용 차이 0줄, 병합 3개의 `--remerge-diff` 0줄 | 충족 (4차 판정 유지) |
| develop이 새로 가져온 해시 경로 변경 | `087079f43b` (CBRD-28634)는 batch hash build의 압축 버퍼 해제, `9506a1b8e2` (CBRD-28429)와 `eb_load_leaf_constants ()` 변경은 page batch 입력 처리. 새 해시 계산(`mht_valhash*`, `hjoin_hash_*`) 추가 0줄 | 충족 |
| 12-07 본문: 이 변경 전 11.5 개발 빌드로 만든 DB의 HASH PARTITION 표는 unload/load로 다시 적재 | 해시 배치가 바뀌는 PR의 동작을 JIRA가 제약으로 적음. 코드 변경 대상 아님 | 충족 (문서화된 제약) |

- **JIRA 판정**: 충족.

## TC PRs

판정 기준: 4차 이후 TC 커밋이 답지와 맞고, 주석과 PR 본문이 실행 결과와 맞을 것.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| `cbrd_24501_cubrid` `_05` 답지 (4차 Blocking) | `38626e41f7`가 `type_support`, `new_new_type_support` 두 결과를 id 5..11로 고침. CI run `47708751402`(엔진 `4e51bd0ac1`, TC `38626e41f7`) shell에서 `cbrd_24501_cubrid` 통과 | 충족 |
| `_02`의 FLOAT 범위 밖 오류 케이스 (`b264ebac83`) | `insert ... values(-3.5E+38)`, `values(3.5E+38)` 두 줄 추가. head 로컬 shell에서 `_02`, `_05` OK이고 `_05`의 행 수가 5..11 그대로라 두 문장이 행을 넣지 않음(오류) | 충족 |
| trailing_space 대조군 축소 (`52cd9476da`, `52dd6b9d6e`) | head에서 OK. develop `d4aef363ca`에 같은 TC를 돌리면 대조군 `_03` Case 1, 2, 4, 5, `_05` Case 1-5, 8, 9가 모두 `FAIL`을 내 주석의 "on develop they differ"와 맞음 | 충족 |
| `bug_bts_11093` 답지 2개 병합 해소 (`f2b5c7aef4`) | develop CBRD-28469(`a098d3eed`)와 PR의 파티션 배치 변경을 합침 (develop 대비 340줄, 병합 전 PR 대비 565줄). head 로컬 shell에서 `bug_bts_11093`, `partition_tbls` OK | 충족 |
| en_cs TC 4개 삭제 (`02b9d872b3`) | `coll_Utf8_en_cs`와 `coll_Utf8_binary`, `coll_Iso88591_en_cs`와 `coll_Iso_binary`가 `lang_fastcmp_byte`, `lang_mht2str_byte_en_cs`, `lang_Weight_EN_cs`를 같이 씀(`language_support.c`). 남은 참조 0 | 충족 |

- TC 파일 점검: 바뀐 주석에 `;` 없음. 삭제한 TC의 `.answer`도 함께 삭제됨.
- **TC 판정**: `#4897` 승인. `#4190` 3차 승인 유지(head 빌드에서 변경 dir 78개 5,153/5,154 OK, NOK 1건은 이 PR과 무관한 `cbrd_28239`).

## TLA+ Verification

- **판정**: 해당 없음. 이번 증분의 엔진 변경은 develop 병합뿐이고 PR 고유 hunk가 4차와 같다(이전 라운드는 사용자 요청으로 생략).
- **RESULT:** N/A (no engine change in the increment)

## Runtime Verification

- **CI 재사용**: run `47689723571`(엔진 `4e51bd0ac1`, `#4897` `f57ab32b7b`) shell NOK `cbrd_24501_cubrid`(4차 Blocking), `bug_bts_12516`(CBRD-28520 지연), `bug_bts_14565`(CBRD-28653). run `47708751402`(엔진 `4e51bd0ac1`, `#4897` `38626e41f7`, `#4190` `0e425e643f`) shell NOK `bug_bts_14565` 1건, sql/sql_by_cci NOK `cbrd_28239`(TC #4755 대기), medium PASS. head `6ce3caf567`의 run `47801668497`은 진행 중이라 쓰지 않음(P40).
- **로컬 shell CTP (CI debug 빌드 `6ce3caf567`, `libcubrid.so` sha256 `61f1d51e4829ad81...`, cubridci 컨테이너, `tc/pr-8525` `f2b5c7aef4`)**: `cbrd_24501_cubrid`, `cbrd_28060_trailing_space` 2/2 OK. `#4897` 나머지 변경 dir 21개: 21/21 OK, core 0 (`bug_bts_11093`, `partition_tbls` 포함). `#4897` 변경 dir 23개 전부 통과.
- **develop 대조 (CI debug 빌드 `d4aef363ca`, `libcubrid.so` sha256 `3afddb61fe2c0a81...`)**: develop TC(`0b75fa1eb6`)로 `cbrd_24501_cubrid` OK (`_02`..`_09` 전부 OK). 작성자가 적은 `_03`, `_05`, `_06`, `_07`의 t1 16, 17 `upd3` 행 차이는 head, develop 어느 쪽에서도 나오지 않음. PR TC로 `cbrd_28060_trailing_space`는 NOK(대조군 포함 FAIL, 예상대로).
- **로컬 sql CTP (`6ce3caf567`, `tc/pr-8525` `8a60aede59`)**: `#4190` 변경 dir 78개 5,154건 중 5,153 OK, core 0. NOK 1건 `_13_issues/_26_2h/cbrd_28239`는 CBRD-28345 해시 조인 trace(`HASH BUILD`, `hash_probe`)와 develop 답지(`HASHJOIN`/`BUILD`/`PROBE`)의 차이 45줄로, `#4190`이 건드리지 않는 파일이며 TC #4755(OPEN)가 고칠 develop 쪽 답지다. CI run `47689723571`, `47708751402`에서도 같은 case가 실패.
