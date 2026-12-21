# PR-6011 post-ready comments

## CUBRID/cubrid-testcases-private-ex#6011

- review event: Approve
- commit_id: `e0e88dcf530eff2d36c387a07a3093c69c929445` (게시 직전 다시 확인)
- inline: 없음 (162행은 diff hunk 밖)

### body

질의, 데이터와 판정 11개는 그대로 두고 대기, 오류 확인, 종료 코드, DB 크기만 룰북에 맞춘 것을 확인했습니다. develop `a06e9f5af5` debug, release 빌드에서 11개 모두 OK입니다. 세션 1 질의에 일부러 문법 오류를 넣은 사본에서는 `wait_until`이 `.err`의 `ERROR: ` 줄을 보고 1초 만에 끝나고 case 2만 NOK가 납니다. 수정 전 `f6cac31231` optdebug 빌드에서는 case 2~9가 `1 row affected`로 NOK라, 고친 스크립트도 결함을 그대로 가려냅니다.

NIT: 셋업의 `cubrid deletedb ${dbname} > /dev/null 2>&1`(162행)에도 `do_cleanup`처럼 `< /dev/null`을 붙이는 것은 어떨까요? `deletedb`가 입력을 읽지 않아 결과는 같지만, 지금은 같은 룰을 `do_cleanup` 한 곳에만 따르고 있습니다.

PR 본문의 "예전 확인은 세션 1의 질의가 실패해도 오류를 보지 못하고 120초를 다 기다렸습니다"는 약 10초로 고치는 것은 어떨까요? csql은 표준 입력으로 받은 문장에서 오류가 나도 다음 문장을 계속 실행해서, 위 사본에서도 오류 뒤 `show trace`와 `select sleep(10)`이 `1 row selected.`를 한 줄씩 찍었습니다. 그래서 예전 조건 `grep -c "selected\." -ge 2`는 `sleep(10)`이 끝날 때 참이 됩니다. 오류를 보지 못한다는 앞부분은 맞습니다.
