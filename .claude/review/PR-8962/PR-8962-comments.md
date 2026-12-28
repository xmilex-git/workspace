# PR #8962 post-ready review comments (게시 전 확인 필요)

## CUBRID/cubrid#8962 (engine)

- review event: APPROVE
- commit_id: eb17bc1560c715dd471706f9b75db191be22f038 (게시 직전 head 재확인, P25)
- inline comments: 없음

### top-level body

병렬 스캔이 결과를 다 읽은 뒤 `apply_pre_execution_info ()` 가 리더가 시작해 둔 안쪽 스캔을 `scan_end_scan ()` 으로 끝내고 나서 `S_ENDED` 로 표시하고, 힙 스캔 방향은 끝내기 전 값으로 되돌리는 변경으로 읽었습니다. 워커는 자기 clone 의 스캔을 task 끝에서 따로 끝내므로, 남던 것은 리더 쪽 스캔이었고 이 PR 이 그 자리를 닫습니다.

PR 에 누수 abort 의 결정적 재현이 없다고 적어 두셔서 찾아보니, 아래 파티션 표 자기 조인 한 문장으로 develop 에서 매번 재현됩니다. 서버 conf 는 `parallelism=4`, `parallel_scan_page_threshold=2`, `parallel_index_scan_page_threshold=2` 입니다.

```sql
create table pt (a int, b int, c varchar(100)) partition by range (a) (partition p0 values less than (10), partition p1 values less than (10000), partition p2 values less than maxvalue);
insert into pt select rownum, rownum % 300, md5(rownum) || md5(rownum + 2) from db_class x, db_class y, db_class z where rownum <= 20000;
create index i_pt_a on pt (a);
update statistics on pt;

select /*+ ordered use_nl */ count(*), sum(x.b + y.b) from pt x, pt y where x.a = y.a;
```

debug 빌드(CI optdebug, CS 서버)에서 develop `a8998548a1` 은 첫 실행이 `20000, 5960400` 을 돌려준 뒤 요청 끝에서 `heap_scancache_block_allocate ()` 누수로 abort 합니다(이 문장으로 서버를 띄운 4번 모두, 같은 조인을 derived table 목록으로 받는 변형까지 5번 모두). 이 PR `eb17bc1560` 은 같은 문장 11번 실행에 누수 보고가 없고, SHOW TRACE 는 `parallel workers: 4` 입니다. 이 문장을 포함한 병렬 조인 16문장(목록·집계 결과, 힙·인덱스·파티션 안쪽, semi/anti, hash join, UNION ALL)은 두 빌드 결과가 같았고, `use_system_malloc=yes` 와 `MALLOC_CHECK_=3` 으로 돌린 실행에서도 결과가 같고 abort 가 없었습니다.

확인 부탁드립니다:
- JIRA 본문은 `mr_setval_string ()` 자리와 "오류·중단으로 끝난 질의 뒤" 조건을 함께 걸고 있습니다. PR Remarks 에 `mr_setval_string ()` 자리는 "별도로 남깁니다" 라고 적으셨고 원인도 오류와 관계없다고 밝히셨으니, 그 자리를 별도 이슈로 나누고 본문의 원인 서술을 고쳐 두는 것은 어떨까요?

## CUBRID/cubrid-testcases#4740 (tc/pr-8962)

- 리뷰 없음: 변경 파일 0 인 빈 draft.

## CUBRID/cubrid-testcases-private-ex#5469 (tc/pr-8962)

- 리뷰 없음: 변경 파일 0 인 빈 draft.
