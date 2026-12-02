# PR #8793 리뷰 코멘트 (post-ready)

## CUBRID/cubrid#8793

- **Review Event:** `COMMENT`
- **Commit ID:** `49ea25ec4ed925fc18c76569adad3ab03f6fcfc6`

### Top-level body

`merge_list_ids ()` 쪽 수정으로 `CBRD-28416` 본문 재현 쿼리는 optdebug 빌드 300회 반복에서 abort 없이 매번 `-732`로 끝나는 것을 확인했습니다.

그런데 같은 파일 `src/query/parallel/px_scan/px_scan_result_handler.cpp` 의 `BUILDVALUE_OPT::finalize_node ()` 3곳(`Q_DISTINCT` 2386줄, `MEDIAN`/`PERCENTILE_*` 2451줄, `GROUP_CONCAT(ORDER BY)` 2520줄)도 `qfile_copy_list_id ()` 로 `m_qlist_count` 를 1 올린 뒤 `qfile_connect_list ()` 가 실패할 때 `qfile_destroy_list ()` 없이 `free_and_init (list_id_p)` 만 호출하고, `cur_agg_p->list_id` 도 `qfile_clear_list_id ()` 로만 비워 임시 파일과 `m_qlist_count` 1을 놓지 않습니다.

이 PR HEAD(`49ea25ec4e`, optdebug, 이슈 `setup.sql` + 4K 페이지 + `parallel_*_page_threshold=2`)에서 아래 쿼리를 반복하면 9회 만에 `query_executor.c:26939` 의 같은 `m_qlist_count` assert 로 서버가 죽습니다(release 빌드에서는 임시 파일과 `domp` 가 남습니다).

```sql
SELECT COUNT(DISTINCT c0) FROM t0 WHERE c0 > -9000000000000000000
UNION ALL
SELECT COUNT(DISTINCT c0) FROM t0 WHERE c0 IS NOT NULL
UNION ALL
SELECT COUNT(DISTINCT c0) FROM t0 WHERE c0 < 9000000000000000000
UNION ALL
SELECT t0.c0 FROM t0 WHERE (((((- (+ t0.c0)))<=(-1.803966667E9))) IS NULL);
```

같은 파일에서 `qfile_connect_list ()` 실패로 같은 `m_qlist_count` assert 가 나는 경로이므로, 3곳도 `qfile_destroy_list (thread_p, list_id_p); QFILE_FREE_AND_INIT_LIST_ID (list_id_p);` 로 이번 PR 에서 함께 고치는 것이 좋겠습니다.

### Inline comments

#### `src/query/parallel/px_scan/px_scan_result_handler.cpp:669` (`side: "RIGHT"`)

루프에서 `qfile_connect_list ()` 가 한 번 실패해 `error = ER_FAILED` 가 된 뒤에도 남은 `lists` 원소와 `dest` 에 `qfile_connect_list ()` 와 `qfile_copy_list_id ()` 를 계속 호출합니다. `ER_INTERRUPTED` 가 아닌 일시적 `pgbuf_fix ()` 오류 뒤에 다음 `qfile_connect_list ()` 가 성공하면 `list_file.c:2951` 의 `ASSERT_NO_ERROR_OR_INTERRUPTED ()` 가 debug 빌드에서 abort 합니다. 이번에 실패 경로를 손보는 김에 `error != NO_ERROR` 일 때는 남은 원소와 `tmp_merged_list` 를 `px_merge_join.cpp` 처럼 바로 지우고 빠져나가도록 바꾸는 것은 어떨까요?

## TC PRs

- `CUBRID/cubrid-testcases#4516`: 변경 파일 0건 (리뷰 생략)
- `CUBRID/cubrid-testcases-private-ex#5217`: 변경 파일 0건 (리뷰 생략)
