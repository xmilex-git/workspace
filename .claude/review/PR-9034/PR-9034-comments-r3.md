# PR #9034 post-ready comments (r3)

## CUBRID/cubrid#9034 (engine)

- review event: APPROVE
- head: ea16801385f11e99c3c21bf22dd93e1bbc6d6452

### top-level body

`b52439e46e` 에서 `obj_count_multi_attr_catalog_keys ()` 를 지우고 develop 의 `obj_count_catalog_keys ()` 를 부르게 정리한 부분과 develop merge 커밋들을 확인했습니다.

`obj_count_catalog_keys ()` 는 기존 `obj_count_multi_attr_catalog_keys ()` 와 같은 `S_SELECT` 조회에 `flush_temporary_OID ()` 만 더 들어가 있어 동작이 같습니다. `0839c6e545` optdebug 빌드(`use_system_malloc=yes`, `MALLOC_CHECK_=3`)에서 r2 의 네 시나리오(s1/s3 `sel 0.990099 -> 0.001`, s4/s5 기대값), 비-DBA 1,000열 표 6회 재컴파일(첫 실행 13.0 ms -> 이후 0.74~1.01 ms), 미커밋 `CREATE TABLE` 직후 재컴파일까지 에러와 core 없이 통과했습니다.

`cbrd_20145_1` 답지는 private-ex#5564 에서 확인해 승인했습니다.

## CUBRID/cubrid-testcases-private-ex#5564 (TC)

- review event: APPROVE
- head: 030ddaa94ffff9478182f35203db1b5a45b4262c

### top-level body

`cbrd_20145_1` 의 `lock.answer` 와 `histogram.answer` 변경을 확인했습니다.

`test2.sql` 에서 `UPDATE` 가 빈 히스토그램 캐시(`from_catalog = true`)를 채운 뒤, 뒤이은 `SELECT` 와 `DELETE` 가 캐시를 유지하면서 `_db_histogram` 재조회(`BTREE_FIND_MULTI_UNIQUES`)와 객체 락 1건씩(acquired 6 -> 5 / 8 -> 7, converted 3 -> 2, re-requested 4 -> 3 / 5 -> 4)이 줄어든 차이와 일치합니다.

로컬 컨테이너 CTP(`just ctp shell _06_issues/_17_1h/cbrd_20145_1`)로 `0839c6e545` optdebug, release 빌드에서 `tc/pr-9034` (`030ddaa94f`) 모두 통과, develop `264aad6038` optdebug 빌드에서 `tc/pr-9034` 는 위 6줄, 2줄 차이로 실패(develop TC 는 통과)하는 것을 확인했습니다.

## CUBRID/cubrid-testcases#4834 (TC)

빈 draft 라 리뷰를 올리지 않습니다.
