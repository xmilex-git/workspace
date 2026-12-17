# PR #5842 게시용 코멘트 (r2)

## CUBRID/cubrid-testcases-private-ex#5842

리뷰 이벤트: COMMENT, commit_id `202cf414dfebb4851449dfb7aedf96f057d249dc`
형식: 새 인라인 없이 기존 스레드 두 개에 답글 (GraphQL pending review -> addPullRequestReviewThreadReply x2 -> submit COMMENT)

**top-level**

:39 반영 확인했습니다. 새 예시 하나와 :74 스레드에 답글 남깁니다.

**reply, thread `PRRT_kwDOA0FNUc7EWlBU` (:39, xmilex-git 4928480078 / tw-kang 4956130877)**

반영 확인했습니다. 굵은 규칙은 TC 자기 프로그램으로 좁혀졌고, TC 밖 도구는 소스 빌드 여부와 상관없이 설치 요청으로 갑니다.
그런데 예로 든 `strace`는 같은 파일 :74가 ptrace 도구로 모든 shell TC에서 금지하는 도구입니다. :39를 따라 설치 이슈를 열고 회의 합의를 받아도 TC는 그 도구를 쓸 수 없습니다.
예를 `tcpdump`만 남기는 건 어떨까요?

**reply, thread `PRRT_kwDOA0FNUc7EWlBL` (:74, xmilex-git 4928480062)**

`202cf414d`에서 이 줄은 그대로여서 확인차 남깁니다. 이 스레드의 이유 문장과 대안 문장도 이 PR에서 고치실 계획인가요?
swi0110님 리뷰 2번(`fault_injection.h`가 `NDEBUG` 빌드에서 `FI_TEST`를 `NO_ERROR`로 바꿈)도 같은 대안 문장을 짚고 있어서, 한 번에 고치는 건 어떨까요?
