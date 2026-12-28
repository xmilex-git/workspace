# PR #9034 post-ready comments (draft, 게시 전 확인 대기)

## CUBRID/cubrid#9034 (engine)

- review event: APPROVE
- commit_id: 2b1303dad3307bd0424c7c44dd91be7ed6a99749

### top-level body

통계 없는 1,000열 테이블에서 `/*+ RECOMPILE */ count(1)` 을 release 빌드로 재 봤습니다. develop(dd84074ab8)은 매번 23.5~31.9 ms 이고, 이 PR 은 세션의 첫 실행이 5.4~5.6 ms, 그 뒤는 0.40~0.59 ms 입니다. `select c0001 ... limit 1` 과 최적화 수준 2 의 `count(1)` 도 첫 실행 뒤에는 1.3 ms 이하로 내려갑니다. 통계를 갱신한 테이블의 첫 컴파일은 두 빌드 모두 61~73 ms 로 같습니다.
캐시가 시각 0 에서 계속 남는 경우 하나를 아래에 적었습니다.

### inline: src/optimizer/histogram/histogram_cl.cpp:3834 (RIGHT)

`stats_client_unpack_statistics ()` 는 `heap_num_objects` 가 0 인 통계의 시각을 0 으로 지웁니다. 그래서 행을 지운 뒤 분석한 클래스는 히스토그램이 남아 있어도 시각이 0 이고, 다른 세션이 히스토그램을 지우거나 다시 써도 0 == 0 이라 이 캐시가 남습니다.
아래 준비 뒤 세션 A 가 `;plan detail` 로 `select /*+ recompile */ count(*) from t where k = 1` 을 반복하는 사이 세션 B 가 마지막 문장을 실행하면, optdebug CS 에서 develop 의 A 는 `sel 0.990099 -> 0.001`, 이 PR 의 A 는 `0.990099` 그대로입니다(새 세션 `0.001`, B 가 `update statistics on t` 여도 같음).

```sql
create table t (k int, v int);
insert into t select 1, rownum from db_class a, db_class b limit 2000;
insert into t select 2, rownum from db_class a limit 20;
update statistics on t with fullscan;
delete from t;
update statistics on t with no histogram;
-- 세션 B
update statistics on t with drop histogram;
```

card 는 두 빌드 모두 0 이었습니다. 시각 0 에서 남기는 캐시를 항목이 없던 캐시로 좁혀, 센 뒤에 `hist->from_catalog = (n_entries == 0);` 로 두는 것은 어떨까요? 통계 없는 테이블은 `n_entries` 가 0 이라 이슈의 이득은 남을 것으로 보입니다(이 수정은 빌드해 보지 않았습니다).

### inline: src/object/object_accessor.c:4054 (RIGHT)

NIT: `free (keys)`, `free (btids)` 도 아래 `found_oids` 처럼 `free_and_init ()` 을 쓰는 것이 좋겠습니다.

## CUBRID/cubrid-testcases#4834, CUBRID/cubrid-testcases-private-ex#5564

빈 draft 라 리뷰를 올리지 않습니다. TC 가 없다는 점은 게시하지 않습니다 (보고서 표에만 기록).
