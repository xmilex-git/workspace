# PR #8943 post-ready comments (2차)

## CUBRID/cubrid#8943 (engine)

- review event: APPROVE (오케스트레이터 12-07: tla-check 전체가 RESULT: OK이면 head 재확인 후 게시, 아니면 게시하지 않고 보고)
- commit_id: `f2e143747648b56179d1957627e30696e1ac5016` (게시 직전 head 재확인)

### top-level

8319cf1b51, f2e1437476 확인했습니다. 지난번 세 군데와 hornetmj님의 loaddb -1435 건을 debug 빌드에서 다시 돌려 봤습니다.
- purger가 `vacuum_first_pageid`를 읽은 뒤 `vacuum_get_blocking_mvccid` 앞에서 8초 멈추게 한 빌드에서, 그사이 U_OPEN이 커밋하고 master가 page 4402에서 U_LATE의 MVCCID로 멈췄습니다. 비교 기준 page 186과 달라 아무도 지목하지 않았고, 8d6d83702b에서는 같은 순서로 U_LATE가 끊겼던 경우입니다.
- 확인과 interrupt 사이에서 6초 멈추게 한 빌드에서, 그사이 나간 U_OPEN의 인덱스 반환이 `TR_TABLE_CS`를 기다렸고 같은 인덱스를 받은 U_NEW의 SELECT 두 번은 interrupt 없이 끝났습니다.
- `log_max_archives=0`, 30M에서 `loaddb -C -c 1000000`로 40만 행을 적재하는 중 다른 세션이 키 399000을 잡았을 때, 적재 worker가 -1434 뒤에 -1435를 받고 loaddb는 `Has been interrupted`로 끝났습니다.

cbrd_28647은 이 PR debug 빌드에서 7개 항목 모두 OK이고, develop 7b1239e7b debug 빌드에서는 1, 3, 4, 5, 6번이 NOK입니다. 주석 한 군데만 인라인으로 남깁니다.

### inline: `src/transaction/log_page_buffer.c` line 6314 (RIGHT)

NOTE는 같은 트랜잭션이 개수가 바뀔 때만 다시 나온다고 적지만, `reported_trid`/`reported_num_arv_held`는 -1433/-1434 종류별 슬롯이라 vacuum과 undo를 둘 다 쥔 트랜잭션은 같은 개수로 한 번 더 나올 수 있습니다.
purger가 같은 `nxarv_num`으로 두 번 돌 때(실행 중에 아카이브가 하나 더 생긴 경우), 첫 번째는 master가 아직 그 블록을 기록하기 전이라 undo로만 -1434(2개)가 나오고, 두 번째는 두 경로가 같은 2개라 -1433(2개)이 한 줄 더 남습니다.
TLA+ 모델에서 나온 경로이고, debug 빌드 런타임 5번에서는 보지 못했습니다. 동작은 그대로 두고 주석을 "같은 종류의 알림은 개수가 바뀔 때만"으로 고치는 것은 어떨까요?

### existing threads (no re-post)

- xmilex-git 4809717611 / 4809717614 / 4809717619: 작성자가 8319cf1b51로 답했고 반영을 확인했다. 답글 없이 둔다.
- hornetmj 4808778409, greptile 4808550521: 작성자 답변과 반영 확인. 답글 없음.

## CUBRID/cubrid-testcases-private-ex#5450 (TC)

- review event: APPROVE
- commit_id: `b5dec89432b558ece6dc7a2e1b275ac177bd49cb` (게시 직전 head 재확인)

### top-level

182행 확인이 `commit;` 뒤에 t2를 세도록 바뀌어, develop 7b1239e7b debug 빌드에서는 1(NOK), 이 PR f2e1437476 debug 빌드에서는 0(OK)으로 갈립니다. 설명 블록도 첫 중단 뒤의 순서와 맞습니다. 이 PR debug 빌드에서 7개 항목 모두 OK입니다.

### existing threads (no re-post)

- xmilex-git 4809717707 / 4809717710: 작성자가 b5dec8943로 반영, 확인. 답글 없음.

## CUBRID/cubrid-testcases#4719

- 리뷰 없음 (변경 0개 draft, 엔진 PR 머지 때 닫음)
