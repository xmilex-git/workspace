# PR #8985 post-ready comments

## CUBRID/cubrid#8985 (engine)

- review event: REQUEST_CHANGES
- commit_id: 257f19e567a7a53e4c1a83175e29e1c0f7ecca1b

### top-level body

본문 질의가 번호를 새로 넣은 서브쿼리 엔트리를 쿼리 항목에 기록하고, 쿼리 항목 해제와 커밋 정리(무효화 전)에서 사용을 끝내는 변경으로 읽었습니다. 단일 세션과 CBRD-28638 재현은 이 PR 빌드에서 사용 중 엔트리 0 으로 나오고, `cbrd_28638` 도 develop `cc83b86d2a` optdebug 에서 NOK, 이 PR `257f19e567` optdebug 에서 OK 로 확인했습니다.

그런데 두 세션이 캐시 안 된 같은 QUERY_CACHE 서브쿼리를 동시에 처음 실행하는 경우에 본문 질의의 기록이 해제된 엔트리를 가리키게 되어, 인라인으로 남겼습니다.

greptile 이 지적한 같은 트랜잭션 DDL 경로는 JDBC 열린 결과와 PL/CSQL 커서로 돌려 보았는데, develop 과 이 PR 모두 `xqmgr_end_query` 의 `list_ent` 사용 종료에서 같은 스택으로 죽고, 두 경로 모두 `qmgr_add_sub_list_cache_entry` 가 불리지 않았습니다. 답변하신 대로 CBRD-28701 쪽에서 다루면 될 것 같습니다.

### inline: src/query/query_executor.c:41731 (RIGHT)

`registered` 만으로는 "번호를 넣은 다른 보유자가 없다"가 되지 않는 경우가 있어 보입니다.
서브쿼리 조회가 빗나가 결과를 만든 뒤 `qfile_update_list_cache_entry` 가 같은 키의 엔트리를 다른 트랜잭션이 쓰고 있으면 번호를 넣지 않고 돌려주는데(`if (lent->last_ta_idx > 0) return lent;`), `xqmgr_execute_query` 는 그래도 그 엔트리를 `list_ent` 로 쥡니다. 그 세션의 본문 조회는 번호가 없으니 여기서 새로 넣고 기록합니다. 그 뒤 클라이언트가 본문 뒤로 미룬 서브쿼리 쿼리 종료가 본문이 넣은 번호를 빼고, 그 사이 다른 세션의 커밋이 삭제 표시를 세웠으면 엔트리를 해제합니다. 이어지는 본문 쿼리 항목 해제가 `qmgr_end_use_of_sub_list_cache_entries` 에서 해제된 엔트리의 사용을 다시 끝냅니다.
`max_clients=2000`, `query_cache_size_in_pages=100`, `max_query_cache_entries=100` 에 `MALLOC_PERTURB_=165` 로 띄운 CS optdebug 서버에서 아래 순서로 이 PR 빌드는 5번 모두 SIGSEGV(`qfile_compare_tran_id` <- `lfind` <- `qfile_end_use_of_list_cache_entry` <- `qmgr_end_use_of_sub_list_cache_entries`), develop 빌드는 5번 모두 B 가 8행을 돌려주고 정상이었습니다. perturb 없이 돌려도 같은 주소에 `qfile_delete_list_cache_entry` 가 두 번 불립니다.

```sql
-- t1 8행, t2 500행, big 4000행; 세 세션
-- A: select count(*) from t1 where c1 in (select /*+ QUERY_CACHE */ c2 from t2 where c2 > (select count(*) - 1210000 from big a, big b where a.x <= 1100 and b.x <= 1100 and a.x + b.x > 0)) and sleep(0.4) = 0;
-- B (0.2초 뒤): select c1 from t1 where c1 in (같은 서브쿼리) and sleep(1.5) = 0 order by 1;
-- C (6초 뒤): insert into t2 values (999);
```

사용 중 분기에서도 조회 적중 경로처럼 번호를 넣으면 모든 `list_ent` 보유자가 번호를 쥐게 되어, 본문 조회가 `registered` 를 받지 않고 끝내는 쪽이 하나로 남는데 어떨까요?

## CUBRID/cubrid-testcases-private-ex#5495 (shell TC)

- review event: APPROVE
- commit_id: 0221cd8c2cd0074237a55a37a3bc671603fab60f

### top-level body

`cbrd_28638` 을 로컬 CTP shell 로 돌려 develop `cc83b86d2a` optdebug 에서 NOK, 엔진 PR `257f19e567` optdebug 에서 OK 를 확인했습니다. 두 case 가 세는 값도 본문 표와 같았습니다.

## CUBRID/cubrid-testcases#4765

- 변경 없는 draft: 리뷰하지 않음.
