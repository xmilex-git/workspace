# PR #8943 post-ready comments

## CUBRID/cubrid#8943 (engine)

- review event: REQUEST_CHANGES
- commit_id: `8d6d83702b05392969893e01743bef5e35ca7d0c`

### top-level

`log_max_archive_size_held_by_transaction`을 켰을 때 purger가 어느 트랜잭션을 지목하고 끊는지를 debug 빌드에서 돌려 봤습니다(로그 볼륨 20M, `log_max_archives=1`, 한도 40M). 읽기·쓰기 방치 세션이 알림을 받고 한도에서 끊기는 것은 PR 설명대로 나옵니다. 세 군데를 인라인으로 남겼습니다.

확인 부탁드립니다
- hornetmj님이 남긴 loaddb 작업 트랜잭션의 -1435 누락 코멘트에 답변 부탁드립니다.
- greptile의 `blocked_*` plain 필드 스레드는 `vacuum_get_blocking_mvccid` 코멘트와 같은 자리라 함께 정리해 주시면 좋겠습니다.
- PR Remarks의 "오래된 쓰기 세션 뒤에 온 읽기 세션: 쓰기 세션만 중단되고 읽기 세션은 남습니다"는 다음 아카이브에서 읽기 세션도 끊기므로 고쳐 주시면 좋겠습니다.
- JIRA 제목이 아직 "past a configured number of archives"인데, 용량 기준으로 바뀐 파라미터에 맞춰 주시면 좋겠습니다.

### inline: `src/query/vacuum.c` line 6165 (RIGHT)

master는 `blocked_oldest_visible_mvccid`를 쓰고 이어서 `blocked_blockid`를 쓰는데, purger는 `vacuum_first_pageid`, `blocked_blockid`, `keep_from_log_pageid`, `blocked_oldest_visible_mvccid`를 따로 읽습니다. 그 사이 오래된 세션이 커밋하면 purger는 master가 새로 쓴 MVCCID(뒤 세션의 스냅샷)를 옛 블록과 짝지어 뒤 세션을 지목하고, 옛 블록부터 개수를 셉니다. `MVCC_ID_PRECEDES` 검사는 이 경우를 거르지 못합니다.
이 줄 앞의 비교와 MVCCID 읽기 사이에 8초 지연을 넣은 debug 빌드에서 U_OPEN이 지연 중 커밋하자, U_LATE가 `keeps 3 archive(s)`로 -1433, -1435를 받고 끊겼습니다. 그때 keep_from은 아카이브 4(page 4402)까지 와 있어서 U_LATE가 붙잡은 아카이브는 없었습니다.
master가 블록을 먼저, MVCCID를 나중에 쓰고, purger는 MVCCID를 먼저 읽은 뒤 블록을 이미 읽어 둔 `vacuum_first_pageid`와 비교하거나, 두 값을 mutex 하나로 묶는 것은 어떨까요?

### inline: `src/transaction/log_tran_table.c` line 5158 (RIGHT)

`build_mvcc_info`는 트랜잭션의 lowest visible MVCCID를 처음 한 번만 정하고 `log_complete`까지 두어서, 쓰기 세션이 끝나도 읽기 세션은 그 MVCCID를 계속 붙잡지 않나요?
CI debug 빌드에서 U_OPEN(INSERT)이 아카이브 3개로 끊긴 뒤, 부하 2라운드 만에 U_LATE(SELECT)도 아카이브 4개로 끊겼습니다.
읽기 세션도 실제로 붙잡고 있으니 동작은 사양대로이고, 주석의 "the other would hold nothing back without it"을 "주인을 먼저 끊고, 읽기 세션은 다음 아카이브에서 지목된다"로 고치는 것은 어떨까요?

### inline: `src/transaction/log_tran_table.c` line 5251 (RIGHT)

`tdes->trid`, `client_id` 확인과 이 인터럽트 사이에 잠금이 없어서, 그 사이 원래 클라이언트가 나가고 새 클라이언트가 같은 인덱스를 받으면 새 클라이언트의 트랜잭션이 인터럽트를 받습니다.
두 줄 사이에 6초 지연을 넣은 debug 빌드에서 U_NEW의 다음 요청이 `Has been interrupted`로 끝났고, 접속은 client id가 달라 닫히지 않았습니다.
확인과 인터럽트를 `TR_TABLE_CS_ENTER_READ_MODE` 안에 두면 인덱스 해제(`logtb_free_tran_index`는 쓰기 모드)와 겹치지 않을 텐데 어떨까요?

### existing threads (no re-post)

- hornetmj 4808778409 (loaddb -1435): 작성자 답변 대기. 새 코멘트 없이 최상위 코멘트에서 답변을 부탁한다.
- greptile 4808550521 (`blocked_*` plain 필드): 작성자 답변 없음. 같은 자리의 vacuum.c 인라인 코멘트로 정리를 부탁한다.

## CUBRID/cubrid-testcases-private-ex#5450 (TC)

- review event: COMMENT
- commit_id: `8744bb2e9278f06fcd6de4e24c42486d34697c40`

### top-level

엔진 PR head 8d6d83702 debug 빌드와 develop 7b1239e7b debug 빌드에서 cbrd_28647을 돌려 봤습니다. develop에서는 A·B·C가 NOK(아카이브 56개, 113개)로 나와 수정 전후를 가릅니다. 두 군데만 남깁니다.

### inline: `shell/_40_guava/cbrd_28647/cases/cbrd_28647.sh` line 182 (RIGHT)

이 문항은 develop 7b1239e7b debug 빌드에서도 OK입니다. 다른 세션은 커밋되지 않은 INSERT를 원래 보지 못해서, 이 확인으로는 롤백 여부가 갈리지 않습니다.
INSERT 세션에 `commit;`을 보낸 뒤 t2 개수를 보면 develop은 1, 이 PR은 0으로 갈리지 않을까요?

### inline: `shell/_40_guava/cbrd_28647/cases/cbrd_28647.sh` line 11 (RIGHT)

INSERT 세션이 끊긴 다음 아카이브에서 U_LATE도 같은 블록 기준으로 끊깁니다(엔진 PR CI debug 빌드, 부하 2라운드 뒤 아카이브 4개). "only the first is aborted"는 첫 중단 직후의 상태라서, 그렇게 적는 것은 어떨까요?

### existing threads (no re-post)

- hornetmj (bug_bts_5423.answer 줄 누락): 미반영. 다시 올리지 않는다.

## CUBRID/cubrid-testcases#4719

- 리뷰 없음 (변경 0개 draft, 엔진 PR 머지 때 닫음)
