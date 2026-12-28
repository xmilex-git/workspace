# PR #8968 post-ready comments

## CUBRID/cubrid#8968 (engine)

- review event: APPROVE
- commit_id: 4cdc9ff55329cab268057ae301d9de68b35f735a

### top-level

병렬 워커가 XASL 을 복제할 원본을 메인 스레드의 스레드별 포인터나 XASL_ID 재조회 대신 질의 엔트리(`xasl_unpack_info`, `xasl_ent`)에서 가져오도록 바꾼 변경으로 이해했습니다. 메인 스레드는 `wait_workers ()` 로 push 한 task 가 모두 retire 할 때까지 기다린 뒤에 unpack info 를 놓고 항목을 unfix 하므로, 워커가 읽는 동안 두 값이 살아 있는 것도 코드로 확인했습니다.

경합 구간을 env 로 켜는 지연을 넣은 optdebug 빌드(merge-base `cad1c980b0` 와 이 PR head, 계측만 다름)에서 두 이슈를 돌려 봤습니다.
- CBRD-28655 (캐시된 계획, 워커를 5초 잡은 사이 다른 세션이 `plan_cache_bind_sensitivity=yes` 로 재컴파일): develop 빌드는 `COUNT(*)` 180000 이 3번, 이 PR 빌드는 162000 이 3번 나왔습니다. `max_plan_cache_clones=0` 에서도 develop 180000, PR 162000 입니다.
- 같은 구간에 `cubrid plandump -d` 를 더하면 develop 빌드는 워커 조회가 항목을 못 찾아 `ER_QPROC_INVALID_XASLNODE` 로 끝나고, 클라이언트가 다시 컴파일해 한 번 더 실행했습니다(10.06초). 이 PR 빌드는 삭제 표시된 항목을 그대로 복제해 한 번에 끝났습니다(5.02초).
- CBRD-28602 (한 번짜리 XASL, `max_plan_cache_entries=-1`): `ROWNUM` 조건 때문에 row by row 로 모으는 병렬 스캔 + 분할 테이블 NL 조인에서는, 지연을 넣지 않아도 메인 스레드의 행 단위 프루닝(`stx_map_stream_to_func_pred ()` 의 포인터 교체)이 워커들의 복제 사이에 끼었습니다. 워커가 그 교체 구간에 복제하도록 맞추면 develop 빌드는 3번 모두 `stx_build_buildvalue_proc ()` assert 로 abort 했고, 이 PR 빌드는 4번 모두 같은 값(240000, 24120000)을 냈습니다.

```sql
create table t (k int, pad varchar(200));
insert into t select mod(level, 50) + 1, 'q' || repeat('y', 149) from db_root connect by level <= 60000;
create table p (k int, v int) partition by hash (k) partitions 4;
insert into p select mod(level, 50) + 1, level from db_root connect by level <= 200;
create index i_p_k on p (k);
-- parallel_scan_page_threshold=16, parallelism=4, max_plan_cache_entries=-1
select /*+ ORDERED USE_NL */ count(*), sum(cast(p.v as numeric(38,0))) from t, p
 where p.k = t.k and t.pad like '%y%' and rownum < 1000000;
```

확인 부탁드립니다
- CBRD-28602 본문은 원인을 "리더가 unpack info 를 해제한 뒤 아직 초기화하지 못한 워커가 `clone_xasl ()` 에 들어온다" 로 적고 있습니다. 그런데 `worker_manager::push_task ()` 가 push 할 때 task 를 세고 `wait_workers ()` 가 모든 task 의 retire 를 기다려서, 그 순서는 생기지 않습니다. PR 설명의 원인(프루닝 중 메인 스레드 포인터 교체)으로 JIRA 본문을 고쳐 두는 것은 어떨까요?

### inline: src/query/xasl_cache.c:1451

NIT: lookup 으로 fix 할 때는 `xcache_compare_key ()` 가 `XCACHE_STAT_INC (NULL, fix)` 로 세는데, 여기서 올린 fix 는 세지 않고 워커의 `xcache_unfix ()` 는 `Unfix` 를 셉니다. 워커 4개인 캐시된 병렬 실행 한 번에 develop 빌드는 `cubrid plandump` 의 Fix +7 / Unfix +8, 이 PR 빌드는 Fix +3 / Unfix +8 이었습니다. CAS 뒤에 `XCACHE_STAT_INC (thread_p, fix);` 를 두는 것은 어떨까요?

### inline: src/query/xasl_cache.c:329

NIT: `xcache_get_clone ()` 정의는 `xcache_entry_mark_deleted ()` 정의보다 앞에 있습니다. 선언도 `xcache_entry_mark_deleted ()` 위로 올려 정의 순서에 맞추는 것은 어떨까요?

## CUBRID/cubrid-testcases#4746, CUBRID/cubrid-testcases-private-ex#5475

- review event: 없음 (둘 다 변경 없는 draft; 게시하지 않음)
