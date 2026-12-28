# PR #8943 post-ready comments (3차)

## CUBRID/cubrid#8943 (engine)

- review event: REQUEST_CHANGES
- commit_id: `39ec76a28f604c3e03627b75824d9e99d9439b84` (게시 직전 head 재확인)

### top-level

fd4e24aed7, 39ec76a28f 확인했습니다. hgryoo님 인라인 7건과 지난번 NOTE는 코드로 반영된 것을 확인했고, 셸 TC(58dc113e8)는 이 PR fd4e24aed7 debug 빌드에서 8개 항목 모두 OK, develop 7b1239e7b debug 빌드에서는 1, 3, 4, 5, 6, 8번이 NOK입니다. 39ec76a28f는 헤더 안 구조체 위치만 옮긴 것이라 다시 돌리지 않았습니다.
이번에 새로 들어간 경로 두 군데가 결과를 바꿔 인라인으로 남깁니다. 둘 다 대기를 넣거나 롤백을 길게 만든 debug 빌드에서 재현했습니다. 세 번째 인라인은 질문입니다.

### inline: `src/transaction/log_tran_table.c` line 5281 (RIGHT)

확인과 인터럽트는 `TR_TABLE_CS` 안에서 하지만, 이 세션 조회는 잠금을 놓은 뒤 `tran_index`만으로 `m_tran_indexes`를 찾습니다. 그 사이 지목한 트랜잭션이 끝나 인덱스를 놓고 다른 loaddb 세션의 작업자가 그 인덱스를 받으면, 그 세션의 작업자 전부가 인터럽트되고 세션이 실패합니다.
이 줄 앞에서 60초 멈추게 한 계측 debug 빌드에서, A의 작업자(index 2)를 지목한 사이 B(`-c 200`, 300만 행)의 작업자가 index 2를 받았고 B가 2,758,000행에서 `Has been interrupted`로 끝났습니다. -1435는 A를 가리킵니다. 멈춤이 없으면 창은 이 줄까지의 몇 단계뿐이지만, TLA+ 모델에서도 지목한 csql 클라이언트가 나간 자리를 다른 세션 작업자가 받는 같은 경로가 나왔습니다.
작업자는 `m_mutex` 아래에서만 인덱스를 놓으니(`notify_batch_done_and_register_tran_end`), `interrupt_if_tran`에 `trid`를 넘겨 `m_mutex` 아래에서 `log_Gl.trantable.all_tdes[tran_index]->trid`도 비교하는 것은 어떨까요? 모델에 이 비교를 넣으면 위반 없이 통과했습니다.

### inline: `src/transaction/log_page_buffer.c` line 6363 (RIGHT)

한 번의 삭제가 snapshot 쪽 W와 undo 쪽 X를 차례로 중단하면 이 슬롯에는 X만 남습니다. X(SAVEPOINT만 쓴 세션처럼 첫 로그가 더 오래되고 MVCCID가 없는 트랜잭션)의 롤백이 먼저 끝나면 다음 삭제가 체크포인트를 깨우지만, W는 아직 롤백 중이라 `last_arv_num_for_syscrashes`가 W의 첫 로그에 머물고 W가 끝난 뒤에는 깨우는 호출이 없습니다.
멈춤을 넣지 않은 계측 debug 빌드(`checkpoint_interval=60min`, W가 200만 행 INSERT)에서 W만 중단하면 W가 끝난 뒤 두 번째 삭제에서 아카이브 1개로 돌아왔고, X와 함께 중단하면 W가 끝난 뒤 삭제 5번 동안 `last_arv_num_for_syscrashes`가 0에 머물러 아카이브가 11개에서 15개로 늘고 -1436이 5번 남았습니다. W가 20만 행이면 롤백이 다음 삭제 전에 끝나 두 실행이 같았습니다. TLA+ 모델에서도 같은 순서가 나왔습니다.
`reported_trid[kind]`처럼 종류별로 두 칸을 두는 것은 어떨까요? 같은 종류의 다음 중단은 앞 트랜잭션이 남아 있는 동안 오지 않아(계속 가장 오래된 하한이고 롤백 중에는 `TRAN_ACTIVE`가 아님), 모델에 두 칸을 넣으면 위반 없이 통과했습니다.

### inline: `src/transaction/log_page_buffer.c` line 6707 (RIGHT)

코드를 읽은 것이고 실행해 보지는 않았습니다. HA 모드에서 `force_remove_log_archives=no`이고 copylogdb가 멈춰 붙은 복사기가 없으면, 위의 `min_copied_pageid == NULL_PAGEID`에서 돌아가 여기까지 오지 않으므로 -1436이 남지 않는 것으로 읽힙니다.
JIRA Specification은 HA 때문에 남는 아카이브도 -1436으로 알린다고 적고 있어서, 이 경우를 빼는 것이 의도인지 궁금합니다. 비HA에서 `force_remove_log_archives=no`는 `log_max_archives`가 기본값으로 바뀌어 첫 분기에서 -1436이 남는 것을 debug 빌드에서 확인했습니다.

### existing threads (no re-post)

- hgryoo 4836444494 / 4836444512 / 4836444516 / 4836444525 / 4836444534 / 4836444540 / 4836445521 / 4836445678, xmilex-git 4823468770, hgryoo 4836899282: 작성자가 fd4e24aed7, 39ec76a28f로 답했고 반영을 확인했다. 답글 없음. 4836444512(체크포인트)와 4836445521(loaddb 여러 배치)의 반영이 위 두 인라인의 출발점이다.

## CUBRID/cubrid-testcases-private-ex#5450 (TC)

- review event: APPROVE
- commit_id: `58dc113e80ed3a0f421b9acb45903f86754564c1` (게시 직전 head 재확인)

### top-level

58dc113e8 확인했습니다. 새로 더한 D가 develop 7b1239e7b debug 빌드에서는 NOK(-1436 0건), 이 PR fd4e24aed7 debug 빌드에서는 OK로 갈리고, 8개 항목 모두 OK입니다. 엔진에 남긴 두 건은 타이밍 창이라 셸 TC로 다루지 않아도 될 것 같습니다.

## CUBRID/cubrid-testcases#4719

- 리뷰 없음 (변경 0개 draft, 엔진 PR 머지 때 닫음)
