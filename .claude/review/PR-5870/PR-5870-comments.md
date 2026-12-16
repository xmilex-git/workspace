# PR-5870 post-ready comments

## CUBRID/cubrid-testcases-private-ex#5870

- event: REQUEST_CHANGES
- commit_id: 789c7068a0461089ff5ae5347dc607f4d7041fec

### top-level

이슈의 시나리오(case 4)와 병렬 질의 뒤 실제 lock 대기(case 5, 6)를 더한 부분은 develop 3508 optdebug, release에서 모두 OK로 확인했습니다. 다만 case 7\~12가 gdb를 써서 한 곳에 코멘트 남깁니다.

### inline: shell/_06_issues/_26_2h/cbrd_27486/cases/cbrd_27486.sh:450 (RIGHT)

case 7\~12는 csql을 gdb 아래에서 띄워 breakpoint에서 트랜잭션과 스레드의 대기 시간을 읽는데, #5842에서 추가되는 shell 규칙의 "Use no tool that attaches to a process through `ptrace`, such as `gdb` ..."에 걸립니다.
그 규칙은 gdb breakpoint 대신 `fault_injection_test`나 `fault_injection_ids`를 쓰는 방법을 들고 있습니다. 그런데 지금 develop의 fault injection 코드 중에는 이 구간들의 대기 시간을 드러내는 것이 없습니다.
그래서 case 7\~12와 111행의 gdb python 확인, `window_probe.py` 생성부를 빼고, DESCRIPTION과 본문의 해당 행도 함께 정리해 주시면 좋겠습니다.
