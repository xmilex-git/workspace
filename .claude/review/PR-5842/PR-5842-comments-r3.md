# PR #5842 게시용 코멘트 (r3)

## CUBRID/cubrid-testcases-private-ex#5842

리뷰 이벤트: 없음 (스레드 답글 1건), head `202cf414dfebb4851449dfb7aedf96f057d249dc`
형식: `POST pulls/5842/comments/4928480062/replies` (:74 스레드, ssihil 4957357878에 대한 답)

**reply, thread :74 (xmilex-git 4928480062 / ssihil 4957357878)**

`88956dabe`와 gha-ci 아티팩트 서버의 shell run 756건(12-10~12-17)으로 확인했습니다. gdb를 실행하는 TC 15개(이슈 11개) 중 14개는 gdb가 없으면 NOK로 끝나고, 15개 모두 `_25_unstable` 밖에 있습니다. `ptrace_scope`가 1이면 자식이 아닌 프로세스에 붙는 `gdb -p`만 막히고 `gdb --args`로 띄우는 쪽은 막히지 않는 것도 맞습니다(2이면 둘 다 막힙니다). 15개 중 `gdb -p`로 붙는 것은 `cbrd_27494` 하나입니다.

그런데 함수 호출을 없앤 뒤에도 CI에서 실패하는 gdb TC가 하나 있습니다. `cbrd_27494`는 이 기간 이 TC를 돌린 648건 중 8건에서 case 6이 `gdb did not finish`로 NOK였고, 엔진 PR 7개(CUBRID/cubrid#9106, CUBRID/cubrid#9207 등)와 develop dispatch(`f1d3d6f9be`)의 run에 걸쳐 있습니다. 그중 4건은 이 TC 하나만 실패한 run입니다. case 6은 `gdb -p`로 붙어 `scheduler-locking`을 켜고 `pthread_attr_destroy ()`를 `return (int) 1`로 끝내는 시나리오인데, CI 아티팩트에 gdb 로그가 남지 않아 gdb가 끝나지 않은 이유는 확인하지 못했습니다.

core 파일을 읽는 gdb는 위험 요인이 다릅니다. `cbrd_27406`의 `gdb -batch -nx -ex bt $CUBRID/bin/cub_server ${core}`는 프로세스에 붙지 않아서 attach 권한, 확장 레지스터 쓰기, 함수 호출 어느 것에도 걸리지 않습니다. 지금 문장의 "such as `gdb`"는 gdb 자체를 막는 것으로도 읽혀서, core 파일 분석은 이 규칙 밖이라고 한 줄 더하는 건 어떨까요?

그래서 이미지와 CI 기록으로 막을 근거가 서는 것은 strace와 ltrace(이미지에 없음), gdb의 함수 호출(CI 워커에서 실패), gdb가 못 돌 때의 `write_ok`, 그리고 VM daily의 `ptrace_scope`를 모르는 동안의 attach(`gdb -p`, pstack)까지입니다. gdb로 프로그램을 직접 띄워 breakpoint와 메모리 쓰기만 하는 방식은 이 기록에서 막을 사실이 나오지 않고, 그 부분에는 엔진 상태를 fault injection으로만 만든다는 방침이 남습니다. fault injection으로 아직 못 만드는 스레드 순서를 위한 CBRD-28909(sync point)는 Confirmed 상태입니다. 기존 15개와 열린 PR을 어떻게 할지는 CUBRIDQA-1505 census 댓글에서 드린 질문과 같아서, 규칙을 정하시는 쪽에서 함께 정해 주시면 좋겠습니다.
