# PR #8943 post-ready comments (4차)

## CUBRID/cubrid#8943 (engine)

- review event: REQUEST_CHANGES
- commit_id: `b0ce08a153194a7453c1b98fd0ebb2bede36dce8` (게시 직전 head 재확인)

### top-level

b0ce08a153 확인했습니다. 지난번 세 건은 모두 반영된 것을 다시 돌려 확인했습니다.
- 세션 조회 앞에 60초 지연을 넣은 debug 빌드에서, B의 작업자가 A가 놓은 index 2를 받았지만 조회가 B를 찾지 않았습니다. B는 300만 행을 모두 적재했습니다.
- W(200만 행 INSERT)와 SAVEPOINT 세션 X를 한 번에 중단한 실행에서, W가 끝난 뒤 두 번째 깨우기가 나왔습니다. 그다음 삭제에서 아카이브가 1개로 돌아왔습니다.
- 비HA 서버에서 `force_remove_log_archives=no`를 온라인으로 바꿔 복사기가 없는 경로를 탔습니다. 39ec76a28f debug 빌드는 아카이브가 4개가 되도록 -1436이 0건이었고, 이 PR debug 빌드는 3건이었습니다.
- 셸 TC(58dc113e8)는 이 PR b0ce08a153 debug 빌드에서 8개 항목 모두 OK입니다.

이번에 loaddb 시나리오를 다시 돌리다가 클라이언트 쪽 결과가 갈리는 경우를 하나 봐서 인라인으로 남깁니다. 지난번에 봤어야 했는데 늦게 드려 죄송합니다. 다른 하나는 주석입니다.

### inline: `src/loaddb/load_session.cpp` line 475 (RIGHT)

여기서 세션을 메시지 없이 실패시키면, 로더는 `process_line`, `finish_line`, `flush_records`에서 `m_session.is_failed ()`를 보고 오류를 남기지 않고 돌아갑니다(다른 배치가 이미 남겼다고 보는 경로입니다). 작업자가 인터럽트보다 이 표시를 먼저 보면 배치는 조용히 롤백됩니다. 그러면 클라이언트는 `error_message`가 비어 있어 `Total 0 object(s) inserted, 0 object(s) failed.`를 찍고 exit 0으로 끝납니다.
PR 본문의 loaddb 시나리오(`-C -c 1000000`, 40만 행, 키 399000을 다른 세션이 잡음, 상한 30M)를 이 PR debug 빌드에서 3번 돌렸습니다. 1번이 이렇게 exit 0이었고, 2번은 `Has been interrupted.`와 exit 3이었습니다. 본문은 "배치 하나가 실패했을 때 loaddb가 하는 것과 같음"이라고 적고 있는데, 같은 빌드에서 배치가 중복 키로 실패하면 exit 3이고 작업자를 `cubrid killtran`으로 죽여도 exit 3입니다.
`fail (true)` 앞에서 `on_error`처럼 `m_stats.error_message`에 중단 이유를 남기고 `collect_stats ()`를 부르면 어떨까요? `m_mutex`는 이미 쥐고 있고, 클라이언트 `print_stats`가 그 줄을 찍고 3을 돌려줍니다.

### inline: `src/loaddb/load_session.cpp` line 456 (RIGHT)

`notify_batch_done_and_register_tran_end`는 `logtb_free_tran_index`를 먼저 부르고 그다음 `m_tran_indexes.erase`를 하니, "leaves m_tran_indexes 뒤에 index를 돌려준다"는 순서는 코드와 반대입니다. 둘이 같은 `m_mutex` 구간 안이라 결론은 맞으니, "한 `m_mutex` 구간 안에서 index를 돌려주고 집합에서 빠진다"로 적으면 어떨까요?

### existing threads (no re-post)

- xmilex-git 4838785525 / 4838785541 / 4838785549: 작성자가 4850551680 / 4850551902 / 4850552130으로 b0ce08a153에 반영했다고 답했고, 위 top-level의 실행으로 확인했다. 스레드 답글 없음(top-level에 결과를 적음).

## CUBRID/cubrid-testcases-private-ex#5450 (TC)

- 리뷰 없음: 3차 APPROVE 6237862565(58dc113e8)가 그대로 유효하다. head가 바뀌지 않았고, 엔진 b0ce08a153 debug 빌드에서 8/8 OK.

## CUBRID/cubrid-testcases#4719

- 리뷰 없음 (변경 0개 draft, 엔진 PR 머지 때 닫음)
