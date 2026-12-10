---
status: accepted
date: 2026-12-10
issue: CBRD-27430 (xmilex-git/workspace#687)
---

# 요청 안의 폴드 세션 스레드는 요청 워커로 센다; KILL TRANSACTION 은 세션에 인터럽트를 걸고, 안 비워진 종료는 끝낸다

폴드 세션 스레드는 요청 워커 풀 밖에서, 연결 워커와 같은 스레드 타입(`TT_SERVER`)으로 요청을 직접 돈다. develop 이 "요청 워커인가"(`TT_WORKER`) 또는 "요청 풀의 실행 문맥인가"로 가르는 자리는 그래서 세션 스레드를 지나쳤다([요청 워커 갈래 티켓](https://github.com/xmilex-git/workspace/issues/687)의 표 11항목).

## 정한 것

1. **술어는 하나다.** `thread_runs_client_request ()`: 요청 워커이거나, in-process 요청 안에 있는 세션 스레드다. 가장 바깥 `enter_server ()` / `exit_server ()` 가 스레드에 표시한다(`in_process_request`). 자리마다 `|| TT_SERVER` 를 더하지 않는다: 연결 워커와 코디네이터도 `TT_SERVER` 다. 이 술어를 쓰는 자리는 인터럽트의 PL 세션 갈래, 세션 만료 오류, 세션 끝의 PL 세션 인터럽트, 트랜잭션의 실행 스레드 수 세기다.
2. **트랜잭션의 실행 스레드 수**(`css_count_transaction_worker_threads`)는 세션 스레드도 센다. 요청 풀이 없어진 종료의 abort 단계에서도 센다.
3. **KILL TRANSACTION 은 세션에 인터럽트를 건다.** develop 에서는 연결을 닫는 연결 워커가 인터럽트를 걸고 멈춰 있는 워커를 깨운다. 세션에는 그 연결 워커가 없으므로 `css_shutdown_conn_by_tran_index` 가 소켓의 읽기 쪽을 닫은 뒤 인터럽트를 걸고(세는 결과와 무관하게: 요청을 읽고 아직 들어가지 않은 세션은 세기에 잡히지 않는다) `net_server_wakeup_workers` 를 부른다.
4. **SLEEP 대기자 순회는 요청 풀 워커만 본다**(바꾸지 않는다). 폴드에서 자는 스레드는 트랜잭션 자신의 스레드라 인터럽트가 직접 깨운다. 순회가 세션 스레드까지 보면 같은 스레드에 인터럽트를 한 번 더 걸어, 문장이 끝난 뒤까지 남을 수 있다.
5. **종료 대기 안에 요청을 떠나지 않는 세션이 있으면 서버는 거기서 끝낸다**(`_exit (0)`, develop 의 `css_stop_all_workers` 가 워커가 멈추지 않을 때 하는 일). 그 전에는 세션 관리자를 버리고 종료를 계속해, 도는 세션 스레드 밑에서 서버 기반을 내렸다. 남은 트랜잭션은 재시작 복구가 되돌린다.
6. **세션·채널·accept·HA 그룹 스레드는 이름을 갖는다**: `session`, `adoption-chan`, `adoption-accept`, `ha-group`.

버린 대안: 세션 스레드 전용 스레드 타입(`TT_SERVER` 를 보는 자리와 세션 스레드를 만드는 다섯 자리를 모두 바꿔야 하고, 요청 사이의 세션 스레드는 여전히 세면 안 된다), 실행 스레드를 셌을 때만 거는 KILL 인터럽트(읽고 아직 들어가지 않은 요청의 문장이 끝까지 돈다), 안 비워진 종료에서 세션 스레드가 닿는 자리를 하나씩 막기(닿는 자리가 열려 있다).

## develop 과 달라지는 것 (사용자 2026-12-10 수용)

실패하는 문장의 오류 코드만 바뀐다.

- 문장 실행 중 `cubrid server stop`: develop 의 드라이버는 `-4` (Has been interrupted)를 받는다(CAS 가 남아 오류를 돌려준다). 폴드의 드라이버는 `-21019` (Cannot communicate with the broker)를 받는다: 세션이 서버 안에 있어 서버가 내려가면 연결도 끊긴다.
- SP 를 부르는 문장 실행 중 `cubrid killtran -i <i> -f`: develop 은 `-111` (aborted by the system due to server failure), 폴드는 `-4`.
- 트랜잭션 안에서 쉬던 세션을 KILL TRANSACTION 이나 `killtran -f` 로 죽인 뒤 그 드라이버가 보내는 다음 문장: develop 은 `-224` (A database has not been restarted; CAS 와 서버 사이의 연결이 끊겼다), 폴드는 `-21019` (드라이버의 연결이 끊겼다). 죽은 트랜잭션이 쥐던 행은 둘 다 21~66 ms 안에 풀린다.

## 근거

`docs/tla/CBRD-27430-kill` (claim C1~C3, `RESULT: OK` 는 그 MAP.md 의 Result), `docs/tla/CBRD-27430-B1a` 의 `StopExit` 갈래, `tools/fold-v2/harness/r687/probe.sh` 의 실측이다(이 호스트, optdebug; develop 은 `7ccb5bc867`, 결정 전 폴드는 `6b9ce2cdfa`; 계기부터 문장이 끝날 때까지).

| 상황 | develop | 결정 전 폴드 | 폴드 |
|---|---|---|---|
| `SELECT SLEEP (30)` 중 `KILL TRANSACTION <i>` | 20 ms, `-4` | 27192 ms 뒤 정상 종료 | 14~20 ms, `-4` |
| 긴 질의 중 `KILL TRANSACTION <i>` | 21 ms, `-4` | 87초 넘게 실행 | 15~17 ms, `-4` |
| 행 락 대기 중 `KILL TRANSACTION <i>` | 90 ms, `-4` | 20972 ms 뒤 락을 얻고 성공 | 80~102 ms, `-4` |
| 드라이버 취소 (문장 5종) | 3~79 ms | 2~14 ms | 2~101 ms |
| `cubrid killtran -f` (문장 5종) | 26~213 ms | 22~210 ms | 24~203 ms |
| 긴 질의 중 `cubrid server stop` | 1188 ms, 드라이버 `-4` | 1193 ms, `-21019` | 1196 ms, `-21019` |
| 종료 대기(60초)를 넘겨 요청 안에 66초 머무는 세션(계측 빌드의 지연) | — (재지 않음) | abort 단계가 그 트랜잭션을 abort, `qmgr_clear_trans_wakeup` assert | `cubrid server stop` 이 61.2초에 끝남, assert·core 0 |
