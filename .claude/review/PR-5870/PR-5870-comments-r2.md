# PR-5870 post-ready comments (r2)

## CUBRID/cubrid-testcases-private-ex#5870

- event: COMMENT (posted review 6385558137, reply 4957625936)
- commit_id: 336c1d013fb746c395313a77851f41b6a176425d
- 형식: 새 인라인 없이 r1 스레드(4942401754, :450)에 답글 1건 (GraphQL pending review -> addPullRequestReviewThreadReply -> submit COMMENT). r1 REQUEST_CHANGES 6366816944는 그대로 둔다.

### top-level

`336c1d013`의 `timeout` 두 곳은 develop 11.5.0.3532(`ca98c9122e`) optdebug 12/12, release 11/11 OK로 확인했습니다. case 7\~12 스레드에 답글 남깁니다.

### reply: thread of 4942401754 (:450, xmilex-git r1)

`336c1d013`에서도 case 7\~12와 111행의 gdb python 확인은 그대로여서 확인차 남깁니다.
gdb를 어디까지 막을지는 #5842 74행 스레드에서 이야기 중이지만, 지금 규칙으로는 이 요청을 그대로 두겠습니다. 이 PR에서 case 7\~12를 빼실 계획인지 알려 주시겠어요?
