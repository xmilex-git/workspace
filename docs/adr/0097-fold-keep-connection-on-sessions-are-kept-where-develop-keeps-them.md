---
status: accepted
date: 2026-12-16
---

# 폴드의 KEEP_CONNECTION=ON 세션도 develop CAS가 세션을 보관하는 종료에서 보관하고, 경계 reset은 AUTO 세션도 보관한다

CAS 폴드(CBRD-27430, PR 7837)는 `KEEP_CONNECTION=ON` 연결을 "연결이 곧 세션"으로 두었다(B1-D12): 드라이버가 낸 세션 id를 버리고(`apply_driver_session_id`), 어떤 종료에서든 세션을 끝냈다. 사용자 결정 2026-12-07("618 그거는 b쪽으로", ADR 0060 Amended)로 ON 세션도 보관 대상이 되었고, [#689](https://github.com/xmilex-git/workspace/issues/689)의 grill(2026-12-16)이 어느 종료가 보관하는지를 develop 재현으로 정했다. 원칙은 지도 Notes대로다: develop에서 되던 동작은 그대로다.

develop CAS 브로커(`KEEP_CONNECTION=ON`, release `19d436cc48`)의 재현(JDBC, 폴드에서는 엔진 fork의 `unit_tests/fold/test_fold_keep_on.cpp`가 같은 시나리오를 돈다; `SET @v = 7`, `SET TRANSACTION ISOLATION LEVEL REPEATABLE READ`, `SET TRANSACTION LOCK TIMEOUT 3` 뒤 트랜잭션 밖에서 쉬는 연결을 끝내고 다음 문장에서 본다):

| 종료 | develop |
|---|---|
| `cubrid broker reset` | CAS가 연결을 닫고(SQL 로그 `RESET`) 세션을 보관한다. 드라이버의 재접속이 같은 세션에 붙는다(`restore v1`, `@v` 7, RR, 3초) |
| CAS `kill -9`, `kill -TERM` | 보관 |
| 소켓 끊김, `KILL TRANSACTION`, 트랜잭션 밖 `SESSION_TIMEOUT` | 끝냄(`session renewed`, `@v` 오류 -1070) |
| 드라이버의 close, CAS 메모리 재시작, 트랜잭션 끝의 `reset_flag` | 코드: close는 끝냄(FN_CLOSE_CONN), 나머지 둘은 보관(FN_KEEP_SESS) |

## 결정

1. **서버나 브로커가 안전한 자리에서 연결을 닫으면 세션을 보관하고, 클라이언트 쪽에서 끝나면 세션을 끝낸다. 브로커의 KEEP 모드는 가리지 않는다.** 보관: 자리 양보(AUTO만), `cubrid broker reset`, 세션 메모리 회수, HA 유휴 종료, 경계 reset. 끝냄(롤백 뒤): 드라이버의 close, 소켓 오류, `KILL TRANSACTION`, 트랜잭션 밖 `SESSION_TIMEOUT`. 보관은 늘 트랜잭션 밖에서, 연결에 묶인 것(holdable 결과, XA prepare, 스트림)이 없을 때만 일어난다. 그래서 보관할 때 롤백할 트랜잭션이 없다.
2. **`cubrid broker reset`은 ON 세션도 양보시킨다.** ADR 0096 결정 7의 "자리 양보와 broker reset은 ON을 건너뛴다" 가운데 broker reset 부분을 이 결정이 대신한다. 그 문장은 당시 폴드 동작을 따른 답이었고, develop 표는 reset이 ON 연결을 닫고 세션을 보관한다는 것이다(failback 뒤 PREFERRED_HOSTS로 연결을 옮기는 용도).
3. **자리 양보는 ON 세션을 계속 건너뛴다.** develop의 ON CAS는 다른 클라이언트에게 자리를 넘기지 않는다(CHANGE CLIENT는 AUTO만). ON 세션은 연결이 있는 동안 자리를 쥔다. 보관된 ON 세션은 자리를 쥐지 않는다(#672).
4. **ON 세션의 트랜잭션 밖 `SESSION_TIMEOUT`은 develop처럼 연결을 닫고 세션을 끝낸다.** ADR 0061의 열린 결정 D-1의 답이다.
5. **경계 reset은 AUTO 세션도 보관한다.** 폴드의 retire가 FN_KEEP_SESS를 읽지 않아(`db_set_keep_session (yielded || login_refused)`) 경계 reset이 AUTO·ON 세션을 모두 끝냈다. 이는 develop보다 나빠진 회귀라 같은 자리에서 고친다.
6. **ON 연결도 세션 secret을 받고, 어느 브로커를 거쳐 온 연결이든 보관 세션을 재개한다.** 재개 인증은 ADR 0060 결정 1, 사용자 규칙은 ADR 0074 결정 2 그대로다. 재개된 세션의 KEEP 모드와 브로커 설정은 새 연결의 브로커를 따른다(ADR 0061).

검증: `docs/tla/CBRD-27430-B1b`(`AutoSession`에 ON 연결 집합 `OnT`과 보관 종료 `KeepEnd`를 더함). 주장 C9(보관 규칙), C10(ON은 자리 양보 대상 아님), C11(ON도 secret, 재개가 새 세션으로 새지 않음), C8(reset이 ON도 양보시킴). 지금 코드의 동작은 mutant이고 모두 위반된다: `on_not_kept`(I12의 `keep = yielded && keep_auto`), `keep_ignored`(FN_KEEP_SESS 무시), `on_drops_id`(`apply_driver_session_id`), `on_no_secret`, `on_reset_skip`. record run은 MAP.md `## Result`에 있다.

## Considered Options

- **소켓 오류·끊김도 보관**(이슈 본문의 후보): 기각. develop은 끝낸다(재현 `session renewed: 13 -> 15`).
- **ON의 트랜잭션 밖 SESSION_TIMEOUT을 닫고 보관(develop보다 가벼움)이나 지금처럼 없음**: 기각. develop과 같게 끝낸다(사용자 Q4).
- **broker reset이 ON을 계속 건너뜀**: 기각. 앱이 보는 세션 값은 같지만 reset으로 연결을 다른 서버로 옮기지 못한다.
- **경계 reset의 보관을 이 티켓 밖에 둠**: 기각. 고칠 줄이 같고, develop보다 나빠진 회귀다(사용자 Q5).

## Consequences

- ADR 0060 Consequences의 "AUTO 세션만 세션 secret을 받는다"와 "양보가 아닌 연결 종료는 세션을 끝낸다"는 결정 1과 결정 6으로 바뀐다. ADR 0061의 D-1은 결정 4로 닫힌다.
- [최종 게이트](https://github.com/xmilex-git/workspace/issues/662)의 임시 스펙 변화 줄("ON 세션의 메모리 회수는 #689 착지 전까지 세션 변수를 잃는다")은 착지 때 지운다. 남는 스펙 변화는 없다: 모두 develop과 같다.
- 보관된 ON 세션은 드라이버가 다른 노드로 가면 `session_state_timeout`까지 남는다(develop과 같다).
