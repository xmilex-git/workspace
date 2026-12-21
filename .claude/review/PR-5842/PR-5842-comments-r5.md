# PR #5842 게시용 코멘트 (r5)

## CUBRID/cubrid-testcases-private-ex#5842

리뷰 이벤트: Approve, head `3bda99cb14a2fc0683248607bb79e4a26ceb47d3`. :74 스레드 `PRRT_kwDOA0FNUc7EWlBL`에 답글 후 resolve.

- 게시함: 답글 4999836478, resolve 완료, review 6438520401 (APPROVED)

**reply, thread :74 (tw-kang 4999732631 / 4999732848 / 4999733108)**

@tw-kang 세 답 모두 확인했습니다. 이유 문장이 둘로 나뉘어 release 빌드 쪽은 description block 문장(`cbrd_28061`)으로 갔고, 도구 목록이 빠져 `pstack`, `gstack`, `gcore`도 디버거로서 :74 하나를 따릅니다.
`gdb`가 돌지 못하면 :74가 가리키는 Verdicts의 abort path 규칙(:129)대로 `write_nok`로 끝나고, `strace`와 `ltrace`는 이미지에 없어서 :39 절차를 거치기 전에는 쓸 수 없으니 이전 금지와 결과가 같습니다.
예로 든 `cbrd_28303`도 gdb에 보내는 명령이 `break`, `continue &`, `delete`, `bt` 같은 것뿐이라 서버의 함수를 부르지 않는 것을 확인했습니다. 이 스레드는 resolve 하겠습니다.

**review body (Approve)**

:74 스레드 답 세 건과 swi0110님 리뷰 답에서 고친 문장을 head에서 확인했습니다. 인용한 `gha-ci-suite.yml`의 `Publish results for collect` 단계 memory peak 출력, 앵커 세 곳(:39, :72, :129)도 맞았습니다.
