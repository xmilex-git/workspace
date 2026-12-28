# PR #8873 post-ready comments

## CUBRID/cubrid#8873 (commit_id f49ec55417562a06cdec728ad607f5ed3fd904d0)

event: APPROVE
inline: 없음 (NIT 대상 줄이 이 PR 의 diff 밖이라 본문에 둠)

body:

`run_jobs ()` 6단계가 트랜잭션 인터럽트를 한 번만 지우도록 바뀌어, 제한 시간이 지난 뒤 다른 트랜잭션의 인터럽트가 걸려 있어도 메인 스레드가 돌아오는 것을 확인했습니다. develop 6dc6a97eb debug 빌드에서는 `cbrd_28503` 의 케이스 3 이 60초 동안 답을 받지 못했고(케이스 3·4 NOK), 이 PR 의 release 빌드에서는 4/4 OK 였습니다. `logtb_is_interrupted_tran ()` 을 부르는 다른 곳 중에 `continue_checking` 으로 되풀이하는 곳은 없었습니다.

NIT: `px_query_task.cpp` 의 `execute_job_internal ()` 주석 `The root executor's drain loop is the only consumer.` 이 이제는 없는 루프를 가리킵니다. root executor 의 6단계 clear 를 가리키도록 문구만 바꾸면 어떨까요?

## CUBRID/cubrid-testcases-private-ex#5327 (commit_id 411d9e3397e57f537c6010a5250995f9ed3ff458)

event: APPROVE
inline: 없음

body:

develop 6dc6a97eb debug 빌드에서 케이스 3·4 가 NOK(케이스 3 `TIMEOUT HANG`), 엔진 PR #8873 빌드에서는 CI optdebug 와 로컬 release 모두 4/4 OK 인 것을 확인했습니다.

## CUBRID/cubrid-testcases#4618

리뷰 없음: 변경 없는 draft. 엔진 PR 머지 때 닫으면 됨.
