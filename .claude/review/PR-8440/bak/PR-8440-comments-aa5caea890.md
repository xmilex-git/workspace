# PR-8440 post-ready comments (4th round, 2026-11-30)

이전(11-26) 3차 코멘트 초안은 [PR-8440-comments-14b4f25b52.md](file:///home/cubrid/dev/workspace/.claude/review/PR-8440/bak/PR-8440-comments-14b4f25b52.md).

## CUBRID/cubrid#8440 -- 엔진 PR

commit_id: `aa5caea89065a0823498a26be4dfeee7d5464926`
event: `REQUEST_CHANGES`

### Top-level body

`98277d3397` 이후 사후 묶기와 XASL 생성 시점 producer 분리로 바꾸면서 이전 리뷰의 `QUERY_CACHE` 부질의·`COUNT(*)` 크래시와 `sizeof(PT_NODE)` 증가가 모두 사라졌습니다. `aa5caea890` optdebug CS 빌드에서 `QUERY_CACHE`·`PREPARE`(DML/트리거 포함)·`UNION ALL` 우측 `WITH` CTE + `PARALLEL(4)`(`200000`, `9599502`)·`MALLOC_CHECK_=3` 실행까지 모두 이상 없었습니다. 다만 `PT_TYPE_OBJECT` 컬럼을 첫 컬럼으로 뽑는 뷰에 analytic 함수가 함께 있으면 오답이나 의미 오류가 나는 문제가 새로 생겼고, `mq_share_text_drop_lists ()`가 `item->next`를 끊지 않아 `ORDER BY` 뷰 공유가 빠지는 경우도 있어 아래에 남겼습니다.

확인 부탁드립니다:
- CI(`46291869947`) `test_shell` 24번 shard의 `cbrd_23338_monetary.sh` 실패는 `loaddb -C` 쪽 무관한 실패로 보입니다. 다음 push나 재실행으로 통과 확인해 주시면 좋겠습니다.
- `px_scan_task.cpp`의 `soheejung-cs`님 코멘트(`#discussion_r4705544713`)에 아직 답글이 없는데, 이 PR에서 같이 정리할지 별도 이슈로 넘길지 회신해 주시면 좋겠습니다.

### Inline 1 (Blocking -- F1)

target: `src/parser/view_transform.c:18180` (`side: RIGHT`)

`mq_rewrite_vclass_spec_as_derived ()`가 파생 테이블 변환 때 암묵적 OID 컬럼을 이미 빼므로, `mq_share_make_producer ()`가 받는 `old_list`와 `member_list`의 analytic 정렬 키 위치는 항상 1-based입니다. 그런데 `mq_share_analytic_keys_pre ()`와 여기서 부르는 `mq_update_analytic_pos ()`(`17499`, `17522`행; 호출부 `18373`, `18438`행)가 `type_enum == PT_TYPE_OBJECT`인 첫 컬럼을 암묵적 OID로 보고 `pos -= 1`을 건너뜁니다. 사용자가 `DONT_REUSE_OID` 클래스 타입 컬럼을 첫 컬럼으로 뽑고 analytic 함수를 함께 쓰면 키 위치가 한 칸 밀려 다른 컬럼 기준으로 정렬하거나 `Semantic: N in sort spec is out of range` 에러를 냅니다.

```sql
create table o_cls (id int) dont_reuse_oid;
insert into o_cls values (1), (2), (3), (4);
create table t_obj (obj o_cls, k int, x int) dont_reuse_oid;
insert into t_obj select o_cls, id, 100 - id * 10 from o_cls;
create view v_obj_an (obj, k, x, rn) as
  select obj, k, x, row_number() over (order by k) from t_obj group by obj, k, x;

select /*+ recompile */
  (select count(obj) + max(k) + max(x) from v_obj_an v1),
  (select group_concat(cast(k as varchar) || ':' || cast(rn as varchar) order by 1) from v_obj_an v2);
```

develop(`ba4bddb8d4`) optdebug CS는 `98, '1:1,2:2,3:3,4:4'`를 내지만 `aa5caea890` optdebug CS는 `98, '1:4,2:3,3:2,4:1'`(`x` 기준 역순)로 오답을 냅니다(`v1`이 `obj, k`만, `v2`가 `rn`만 읽으면 `Semantic: 2 in sort spec is out of range`로 실패하고, `old_list`/`member_list` 양쪽과 `LIMIT` 뷰에서도 재현합니다). `mq_share_analytic_keys_pre ()`는 항상 `pos -= 1`로 두고, `mq_update_analytic_pos ()`에 암묵적 OID 건너뛰기 여부를 넘겨 `mq_share_make_producer ()`에서는 사용자 `PT_TYPE_OBJECT` 컬럼을 건너뛰지 않게 고쳐야 하는 것으로 보입니다.

### Inline 2 (Non-blocking -- F2)

target: `src/parser/view_transform.c:17927` (`side: RIGHT`)

`mq_share_text_drop_lists ()`는 `ORDER BY` 위치 키를 해당 select 식 노드 하나로 치환한 뒤 `select.list`를 비워, 이후 `mq_share_text ()`가 select 목록 없이 본문만 비교하도록 만듭니다. 그런데 `sort->info.sort_spec.expr = item;`이 `item->next`를 끊지 않은 채 대입해, `pt_apply_sort_spec ()`의 `PT_APPLY_WALK`가 버린 `select.list` 뒤쪽 항목까지 같이 순회합니다. 그 결과 select 목록 뒤쪽 컬럼에 자동 파라미터로 바뀐 상수나 부질의가 있으면 참조마다 `mq_share_text_hvars_pre ()`가 모으는 호스트 변수 개수·번호가 달라져 공유가 빠집니다.

```sql
create table t_ob_hv (k int, x int);
insert into t_ob_hv values (1, 10), (2, 20), (3, 30);
create view v_ob_hv (k, a, b) as
  select k, (select count(*) from t_ob_hv u where u.k = 1),
            (select count(*) from t_ob_hv u where u.k = 2)
  from t_ob_hv group by k order by 1 desc limit 10;

select /*+ recompile */ (select max(k) + max(a) from v_ob_hv v1), (select max(k) + max(b) from v_ob_hv v2);
```

`aa5caea890` optdebug CS에서 위 질의를 실행하면 두 참조의 `ORDER BY`와 본문이 같은데도 `SHOW TRACE`에 `CTE`가 잡히지 않고 `v_ob_hv`를 두 번 실행합니다. 같은 루프 뒤의 `pt_get_node_from_list ()` 조회를 깨지 않으면서 `next`를 끊으려면 `parser_copy_tree (parser, item)`으로 복사해 넣는 것은 어떨까요?

---

## CUBRID/cubrid-testcases#4075 -- TC PR

commit_id: `750395e3da0bc8ee0ed9930db3bcec758769a1c6`
event: `COMMENT`

### Top-level body

CI(`46291869947`) `test_sql` 17,937건 통과와 이전 리뷰에서 요청드린 `ORDER BY` + `COUNT(*)`(`R10`)·`PREPARE`(`S23`)·`/*+ INLINE */` CTE(`N10`)·analytic 정렬 키(`R14`) 반영을 확인했습니다.

엔진 PR #8440에서 `PT_TYPE_OBJECT` 첫 컬럼 + analytic 함수 오답과 `ORDER BY` 뷰의 `item->next` 잔존 문제를 고친 뒤 `sql/_36_guava/cbrd_27351/cases/cbrd_27351_wrong_result.sql`(또는 `cbrd_27351_shared.sql`)에 아래 두 케이스도 같이 추가해 주실 수 있을까요?
- `DONT_REUSE_OID` 클래스 타입 컬럼을 첫 컬럼으로 뽑는 뷰에 `row_number() over (order by ...)`가 같이 있고 두 참조가 서로 다른 컬럼을 읽는 모양(오답 및 `sort spec is out of range` 회귀)
- `ORDER BY 1 DESC LIMIT ...` 뷰의 select 목록 뒤쪽에 상수 조건 스칼라 부질의가 있을 때 두 참조가 다른 컬럼을 읽어도 한 번만 구체화하는 모양

---

## CUBRID/cubrid-testcases-private-ex#4781 -- TC PR (Private)

commit_id: `7e1bbe567b41217d924a6bac52de893f90cdc62f`
event: `APPROVE`

### Top-level body

`shell/_40_guava/cbrd_27351/cases/cbrd_27351.sh`에서 `max_query_cache_entries=100`, `query_cache_size_in_pages=1000`을 켠 상태로 `/*+ query_cache */` 부질의 결과(`0 5050`), 두 번째 실행의 `RESULT CACHE` 트레이스 히트, `/*+ recompile */` 결과, core·assert 0건과 DB 정리까지 확인했습니다. CI(`46291869947`) `test_shell` shard 13 통과(`6.155s`)도 확인했습니다.
