# PR #9333 post-ready comments (2차)

## CUBRID/cubrid#9333 (engine)

- review event: APPROVE
- commit_id: 557e26c03b37993f1af34044034e7d180b2ee19c

### top-level body

요청드린 내용이 모두 들어온 것을 확인했습니다. 코드는 557e26c03 그대로라 지난번에 확인한 결과가 유효하고, 본문의 함수 이름과 동작 변화 세 가지도 맞습니다.

CUBRID/cubrid-testcases#5200 의 `cbrd_29150` 을 CI 빌드로 돌렸습니다. merge-base b474721aa0 에서는 변화가 없어야 하는 Case 11 만 맞고 나머지 14개 케이스가 debug 빌드에서 실패합니다. 이 PR 을 넣은 debug 빌드에서는 15개 모두 답안과 같습니다. JIRA 댓글 표의 일곱 행도 Case 12~15 에 다 들어 있습니다.

## CUBRID/cubrid-testcases#5200

- review event: APPROVE
- commit_id: 8cbb5a4a5c9598b4b38d821aa68250368929c68f

### top-level body

두 파일을 CI 빌드 세 개에서 돌렸습니다.

| 빌드 | `cbrd_29150` | `cbrd_28283` |
|---|---|---|
| develop b474721aa0 release | Case 7, 11, 15 만 맞고 나머지는 -495 오류이거나 틀린 행 | Case 17 플랜 두 줄 다름 |
| 72393bfb9 debug | Case 14 만 틀림 | 통과 |
| 557e26c03 (develop 78cfe38 머지) debug | 통과 | 통과 |

debug 는 Case 1 의 assert 가 뒤를 막아서 b474721aa0 debug 빌드에서는 SA `csql` 로 케이스마다 따로 돌렸고, Case 11 만 맞았습니다. Case 7 은 `object_primitive.c:13781`, Case 15 는 `query_executor.c:17824` assert 로 멈춰서, release 에서 맞게 나오는 두 케이스도 debug 에서 결함을 잡습니다.

머지 전에 제목과 본문만 손보면 어떨까요? 본문에 `<!-- squash-message -->` 구간이 없으면 봇이 커밋 메시지를 이어 붙여서, "The answer file is a placeholder until the CI run ..." 이 develop 이력에 남습니다. `<!-- squash-message -->` 와 `<!-- /squash-message -->` 사이에 스쿼시 본문을 적고, 제목은 룰북대로 `[CBRD-29150] Add and revise testcases for cbrd_29150 and cbrd_28283` 처럼 바꾸면 커밋을 다시 올리지 않아도 됩니다.

## CUBRID/cubrid-testcases-private-ex#5945

- 변경 없음(빈 draft). 리뷰 게시 안 함.
