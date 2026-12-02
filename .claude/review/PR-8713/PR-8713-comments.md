# PR-8713 post-ready comments

## CUBRID/cubrid#8713 (head b39d5def746d77bfaaf29b5986ebb966c3c5f37c)

리뷰 이벤트: Approve (inline 코멘트 없음)

재조회를 일반 READ fix로 바꾼 뒤 develop(e3bbe664b, optdebug)과 이 PR(b39d5def7, optdebug)에서 `cbrd_28244`를 돌려 봤습니다. develop은 before=1023 after=863으로 NOK가 났고, 이 PR은 3회 모두 OK였습니다. 남은 `pgbuf_simple_fix ()` 호출자는 `file_destroy ()`, `file_sector_map_dealloc_temp ()` 두 곳이고 둘 다 `need_fix = false`라 direct victim을 무효화하지 않는 것도 확인했습니다. 수고하셨습니다.

## CUBRID/cubrid-testcases-private-ex#5117 (head bf36a73a0a9f7f8810117d4fcc10d67be937942a)

리뷰 이벤트: Approve

develop optdebug에서 NOK(before=1023 after=863), 엔진 PR head에서 3회 OK를 확인했습니다.

## CUBRID/cubrid-testcases#4420

리뷰 없음: 변경 없는 빈 draft, 엔진 PR 머지 때 닫기.
