# PR-5870 post-ready comments (r3)

## CUBRID/cubrid-testcases-private-ex#5870

- event: APPROVE (posted review 6451936103, reply 5010750150)
- commit_id: 336c1d013fb746c395313a77851f41b6a176425d

### top-level

develop 11.5.0 `8852ab245`에서 `336c1d013`을 돌려 optdebug 12/12, release 11/11 OK를 확인했습니다. case 7\~12의 gdb는 머지된 #5842 규칙에 맞아 앞선 변경 요청을 거두고 승인합니다. 자세한 내용은 해당 스레드에 답글로 남깁니다.

### reply: thread of 4942401754 (:450)

@ssihil #5842가 머지된 뒤의 `writing-rules.md` 74행으로 `336c1d013`의 case 7\~12를 다시 확인했습니다. 이 케이스들은 그대로 두셔도 되고, 12-16에 빼 달라고 드린 요청은 거두겠습니다.

- **함수 호출:** 사본의 probe에 `gdb.events.inferior_call` 핸들러를 걸어 develop `8852ab245`에서 돌렸습니다. release 11/11, optdebug 12/12 OK이고 호출은 한 번도 없었습니다. `getpid ()`를 일부러 부르게 한 사본은 이 핸들러에 걸려 NOK가 됐습니다.
- **gdb를 못 쓸 때:** gdb 확인이 실패하는 사본과 breakpoint가 걸리지 않는 사본 모두 case 7\~11이 NOK로 끝났습니다(release).
- **fault injection:** 드러내는 코드가 없다고 첫 코멘트에 쓴 것은 case 7에서는 틀렸습니다. optdebug에서 `fault_injection_ids=200001`로 `create table` 뒤의 ROLLBACK을 멈추면, 다른 세션의 `SHOW TRANSACTION TABLES`에 그 트랜잭션의 `Wait_msecs`가 10000으로 보입니다. 그런데 스레드의 `wait_msecs_override`는 거기에 나오지 않고 release 빌드에는 이 코드가 없어서, 두 값을 함께 읽는 case 7은 gdb가 맞습니다.
