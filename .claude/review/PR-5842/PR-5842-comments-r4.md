# PR #5842 게시용 코멘트 (r4)

## CUBRID/cubrid-testcases-private-ex#5842

리뷰 이벤트: 없음 (스레드 답글), head `90bf468114a5ab50c78e2e275866ea1f1658fc69`

- 게시함: `:39` 스레드 `PRRT_kwDOA0FNUc7EWlBU` resolve (답글 없음, tw-kang 4998884089가 r2 제안 반영을 알림)
- 게시함: `:74` 스레드에 A (사용자 답 12-21), 답글 4999103610, 4999103862, 각 답글은 `@tw-kang`으로 시작. B는 게시하지 않음

### A. gdb 조건부 허용을 받아들일 때 (추천)

**reply 1, thread :74 (tw-kang 4998883855 / 4998884317 / 4998884556)**

반영 확인했습니다. 인용하신 사실(`fault_injection.h` :33/:39/:43, run 48094161802 shard 16의 `Bad address`, `cbrd_27194.sh` 53~57행, `log_commit_local ()`에 fault injection 코드가 없음)은 develop과 아티팩트 서버에서 모두 맞았습니다. 두 가지만 남깁니다.

이유 문장 "Fault injection runs only on a debug build and only at a point where the engine has its code, so `gdb` stays for the points it does not reach"는 debug 빌드 사실까지 gdb의 이유로 묶고 있습니다.
굵은 규칙과 함께 읽으면, fault injection이 상태를 만들지 못하는 release 빌드에서는 gdb를 쓰라는 뜻이 됩니다.
예로 드신 `cbrd_28061`은 release에서 fault 없이 돌고, description block에 "there are no faults, so the TC cannot see the bug"라고 적습니다.
두 사실을 나눠서, debug 쪽은 "fault injection을 쓰는 TC는 release 빌드에서 무엇을 검사하는지 description block에 적는다(`cbrd_28061`)"로 쓰는 건 어떨까요? swi0110님 리뷰 2번이 요청한 문장도 이것입니다.

**reply 2, thread :74**

`pstack`, `gstack`, `gcore`는 이유 문장에 금지 이유가 없습니다. CI 이미지에서 셋 다 gdb로 떠 있는 프로세스에 붙는 스크립트입니다(`gstack`/`pstack`: `gdb --quiet -nx /proc/$1/exe $1`, `gcore`: `-ex "attach $pid"`).
그래서 지금 문장대로면 `bug_bts_14982`의 `pstack ${server_pid}`는 안 되고, 같은 gdb 8.2로 같은 attach를 하는 `gdb -batch -nx -p ${server_pid} -ex "thread apply all bt"`는 됩니다.
`ptrace_scope`는 VM daily 결과로 확인됩니다. `cbrd_27494`는 `gdb -p`로 cub_master에 붙고 못 붙으면 NOK로 끝나는데, 12월 shell과 shell_debug에서 장비 17대, 30회 모두 OK였습니다. pstack을 쓰는 TC 4개도 12-17~12-19 VM daily에서 OK였습니다.
이 사실을 Operational facts의 VM daily 항목에 적고, 세 도구는 `gdb -p`와 같은 규칙을 따르게 하는 건 어떨까요?

### B. 금지 유지(사용자 12-15 결정)를 그대로 지킬 때

**reply, thread :74**

이유 문장의 사실(`fault_injection.h` :33/:39/:43, run 48094161802 shard 16의 `Bad address`, `cbrd_27194.sh` 53~57행)은 모두 맞았습니다.
저희 팀은 shell TC가 엔진 상태를 fault injection으로만 만든다는 방침을 그대로 따르고, gdb를 쓰는 TC는 리뷰에서 fault injection 대안을 요청하겠습니다.
그와 별개로, 이유 문장이 debug 빌드 사실까지 gdb의 이유로 묶어 release 빌드에서는 gdb를 쓰라는 뜻으로 읽힙니다. 예의 `cbrd_28061`처럼 release에서 무엇을 검사하는지 description block에 적는다는 문장으로 나누는 건 어떨까요?
