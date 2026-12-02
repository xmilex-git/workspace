# PR-8440 post-ready comments (3rd round, 2026-11-26)

이전(11-25) 2차 코멘트 초안은 [PR-8440-comments-351a5892ed.md](file:///home/cubrid/dev/workspace/.claude/review/PR-8440/bak/PR-8440-comments-351a5892ed.md).

## CUBRID/cubrid#8440 -- 엔진 PR

commit_id: `14b4f25b52052a4e52110d383a293959e854aa8b`
event: `REQUEST_CHANGES`

### Top-level body

`14b4f25b5` optdebug 빌드에서 변경 TC 5개 디렉터리 178건 CTP(`fail=0`)가 모두 통과했고, `UNION ALL` 좌측 arm 내부 `WITH` CTE + `PARALLEL(4)` 질의(`4-F4A`)도 `714ae28b7` optdebug의 `0`행에서 `14b4f25b5`의 `200000`행(`parallel workers: 4`)으로 바로잡힌 것을 확인했습니다. 다만 `ORDER BY`가 남는 뷰를 `COUNT(*)`만 읽는 참조들이 공유하면 `csql`이 `SIGABRT`로 종료하고, 아래 기존 스레드 `#discussion_r4705544420`의 `QUERY_CACHE` 부질의 모양은 실제 서버에서도 `cub_server` `SIGABRT`로 이어집니다.

확인 부탁드립니다:
- `soheejung-cs`님이 `2472da664` 기준으로 남기신 `/*+ INLINE */` CTE 뷰 참조 오류(`#discussion_r4705544134`)와 `PREPARE` 플랜 캐시 미스(`#discussion_r4705544406`)가 `14b4f25b5`에서도 그대로 재현되는지 확인해 주시면 좋겠습니다.
- `CBRD-28390` 병렬 스캔 CTE 수정의 별도 이슈/커밋 분리 여부(`#discussion_r4693678971`)와 머지 단계 `TC Merge Gate`(#4075, #4781 동시 머지)도 함께 챙겨 봐 주시기 바랍니다.

### Inline 1 (Blocking -- F3 신규)

target: `src/parser/view_transform.c:17393` (`side: RIGHT`)

`mq_share_select_list ()`(`view_transform.c:17244`)는 그룹 참조들이 컬럼을 하나도 읽지 않으면(`COUNT(*)`) `as_attr_list`에 더미 상수 `PT_VALUE(1)`을 넣습니다. 그런데 `mq_share_narrow_cols ()`는 `attr->node_type != PT_NAME`에서 루프를 멈춘 뒤 조기 반환을 타지 않고 `mq_remove_select_list_for_inline_view ()`를 부릅니다. 그 안의 `attr->info.name.spec_id = spec->info.spec.id`(`1683`행)가 `PT_VALUE` 노드 위에 union을 덮어쓰고, 뷰에 `ORDER BY`가 남아 있으면 이어지는 `mq_update_order_by ()`(`2674`행)의 `assert (attr != NULL && attr->node_type == PT_NAME)`에서 `csql`이 `SIGABRT`(RC=134)로 종료합니다.

```sql
create table t (id int, a int, b int);
insert into t values (1, 10, 100), (2, 20, 200);
create view v as select id, max(a) as a, max(b) as b from t group by id order by 2 desc;

select /*+ recompile */
  (select count(*) from v v1) as c1,
  (select count(*) from v v2) as c2;
```

develop(`714ae28b7`) optdebug는 `2, 2`를 반환하지만 `14b4f25b5` optdebug는 위 assert로 종료합니다. `list == NULL`이고 `spec->info.spec.as_attr_list` 첫 노드가 `PT_VALUE`이면 `mq_remove_select_list_for_inline_view ()`를 부르기 전에 바로 반환하고, `1683`행 대입 앞에도 `attr->node_type == PT_NAME` 가드를 두어야 하는 것으로 보입니다.

### Inline 2 (Nit -- N1)

target: `src/parser/view_transform.c:484` (`side: RIGHT`)

`NIT:` `mq_vspec_select_list ()` 정의가 인라인 뷰 변환(`mq_rewrite_vclass_spec_as_derived ()`) 쪽에 있으니 전방 선언도 상단 해당 선언 블록(294행 부근)으로 옮기는 편이 파일 내 순서와 맞습니다.

### Inline 3 (Nit -- N2)

target: `src/parser/view_transform.c:16884` (`side: RIGHT`)

`NIT:` `mq_share_collect_post ()` `static` 전방 선언도 파일 상단 `mq_share_*` 선언 블록(482행 부근)으로 모으는 것은 어떨까요?

### Reply on Existing Thread (Blocking -- F1, 중복 스레드 생성 안 함)

in_reply_to_id: `4705544420` (`src/query/execute_statement.c:16525`, [#discussion_r4705544420](https://github.com/CUBRID/cubrid/pull/8440#discussion_r4705544420))

`14b4f25b5` optdebug CS 빌드에서 같은 모양을 실행해 보니 오답에 그치지 않고 `cub_server`가 `fetch_peek_dbval_pos ()`(`src/query/fetch.c:2230`)의 `assert (pos_descr->pos_no >= prev_pos)`에서 `SIGABRT`로 종료합니다.

```sql
create table t (id int, a int, b int, c int);
insert into t values (1, 10, 200, 3000), (2, 11, 201, 3001);
create view v as select id, max(a) a, max(b) b, max(c) c from t group by id;

select /*+ recompile */
  (select /*+ query_cache */ max(va.a) + max(vb.c) from v va, v vb) as sub_sum,
  (select max(vc.b) from v vc) as outer_max_b;
```

develop(`714ae28b7`) optdebug는 `3012, 201`을 반환하지만 `14b4f25b5` optdebug는 서버가 내려갑니다(유사 질의 3건 모두 coredump). `do_prepare_select ()`에서 부질의 settle만 건너뛰어도 `parser_generate_xasl ()`(`xasl_generation.c:29543`)이 부질의 노드로 다시 settle 하므로, 제안하신 대로 `mq_share_collect_pre ()`(`view_transform.c:16914`)에서 `PT_HINT_QUERY_CACHE` 부질의 안의 참조를 상관 부질의처럼 수집 대상에서 빼는 쪽이 안전해 보입니다.

---

## CUBRID/cubrid-testcases#4075 -- TC PR

commit_id: `c1dc5a81c7ab178036e8baaa34a4d8b3c010594a`
event: `COMMENT`

### Top-level body

`14b4f25b5` optdebug 빌드에서 변경된 5개 디렉터리 178건 CTP가 `fail=0`, `cores=0`으로 통과했고, `cbrd_28126`, `cbrd_28247`, `cbrd_28390` 반영도 확인했습니다.

엔진 PR에서 두 크래시를 고친 뒤 `sql/_36_guava/cbrd_27351/cases/cbrd_27351_wrong_result.sql`에 아래 두 회귀 케이스도 함께 넣어 주실 수 있을까요?
- `ORDER BY`가 남는 뷰를 `COUNT(*)`만 읽는 부질의 둘이 공유하는 모양(`14b4f25b5` optdebug `csql` `SIGABRT`, RC=134)
- `/*+ QUERY_CACHE */` 비상관 부질의 안의 참조 둘과 바깥 참조 하나가 서로 다른 컬럼을 읽는 모양(`14b4f25b5` optdebug `cub_server` `SIGABRT`, coredump)

`mq_share_collect_pre ()`가 힌트만으로 `QUERY_CACHE` 부질의 참조를 수집 제외하면 결과 캐시를 끈 SQL CTP에서도 플랜 분리와 결과를 함께 검증할 수 있습니다.

---

## CUBRID/cubrid-testcases-private-ex#4781 -- TC PR (Private)

commit_id: `643e8c8b464d3cf8e52549512eb5ddb2fc5e28aa` (OPEN draft, 변경 없음 -- 별도 리뷰 게시 없음)
