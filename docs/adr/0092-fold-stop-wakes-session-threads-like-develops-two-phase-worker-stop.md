---
status: accepted
date: 2026-12-13
issue: CBRD-27430 (xmilex-git/workspace#716)
---

# 폴드 stop은 develop의 두 단계 워커 stop처럼 세션 스레드를 깨운다; 로그 전송 세션은 꼬리 로그를 보낸 뒤 멈춘다

develop의 서버 stop은 요청 워커를 두 단계로 멈춘다(`css_init`).

1. 로그 기록자가 아닌 워커를 멈춘다. 50 ms마다 인터럽트를 걸고, 대기 중인 스레드를 깨우고, 락 대기를 끝낸다(`css_stop_non_log_writer`).
2. 꼬리 flush(`logpb_force_flush_pages`)를 한다.
3. 로그 기록자를 깨워 멈춘다(`css_stop_log_writer`).

폴드 세션 스레드는 요청 워커 풀 밖에서 돌므로 이 순회에 잡히지 않는다. `adoption::stop`은 세션의 소켓을 닫고 인터럽트를 한 번 걸 뿐, 어떤 스레드도 깨우지 않았다. 그 결과 HA 두 노드를 함께 멈추면 로그 전송 세션의 스레드가 LOGWR 대기(`THREAD_LOGWR_SUSPENDED`)에 남았다. 서버는 cub_master가 죽일 때까지 약 60 s 떠 있었다. 수정 전 400회 중 2회였다([#716](https://github.com/xmilex-git/workspace/issues/716)).

## 정한 것

1. **stop은 두 단계다.**
   - `adoption::stop_sessions`가 첫 단계다. 50 ms마다 라운드를 돌며 로그 전송 세션(`css_is_log_writer`)이 아닌 세션을 멈춘다. 로그 전송 세션만 남으면 끝난다.
   - 서버의 꼬리 flush 다음, `css_stop_all_workers (THREAD_STOP_LOGWR)` 앞에 `adoption::stop_log_writers`가 온다. 로그 전송 세션을 `css_stop_log_writer`로 라운드마다 깨운 뒤 manager를 해제한다.
   - 그래서 그때 연결돼 있던 peer는 꼬리 로그까지 받는다. develop과 같다.
2. **첫 단계의 라운드는 세션 스레드에도 `css_stop_non_log_writer`를 한다**(`css_stop_session_thread`). 대기를 깨우고 락 대기를 끝낸다. 드라이버 세션에는 hangup watch가 없으므로, 자기 깨우는 쪽이 첫 단계 뒤에 멈추는 대기는 이 깨우기로만 끝난다.
3. **thin tool 요청의 hangup watch는 연결 워커가 연결을 닫을 때 하는 일을 한다**(`css_wake_session_of_tran`). 인터럽트에 더해 `net_server_wakeup_workers`로 대기자를 깨운다. develop의 `handle_connection_close`와 같다.
4. **LOGWR 대기자는 `flush_start_mutex`를 쥔 채 깨운다.** `css_stop_log_writer`와 `net_server_wakeup_workers` 모두 그렇게 한다. lock 순서는 flush 및 대기자와 같은 `flush_start_mutex` → `th_entry_lock`이다.
   - 대기자는 상태를 정한 뒤 `pthread_cond_wait`에 들어간다. 이 사이에 깨우면 신호가 사라지고, 상태는 이미 바뀌어 다시 깨지 않는다.
   - develop에도 같은 틈이 있다. CBRD로 내지 않았다(사용자 2026-12-13). #716과 #662에 기록했다.
5. **가장 바깥 요청은 `resume_status = THREAD_RESUME_NONE`으로 시작한다**(`enter_server`). develop의 워커는 task마다 이 값을 초기화한다(`recycle_context`).
   - 세션 스레드는 요청과 세션을 넘어 thread entry를 이어 쓴다.
   - 3이 interrupt로 깨운 로그 전송 세션이 남긴 `THREAD_RESUME_DUE_TO_INTERRUPT`를 같은 entry의 다음 수신기 세션이 자기 interrupt로 읽었다. 그러면 보내는 로그 끝(`eof_lsa`)이 고정되고, peer의 적용기가 거기서 멈췄다.

## 버린 대안

- **A안: 첫 단계에서 로그 전송 세션도 닫고 깨운다.** 꼬리 로그가 peer에 가지 않는다(`mutant-phase1-wake`가 C2를 위반). develop과도 다르다.
- **lock 없이 깨운다(develop의 방식).** 상태 설정과 대기 사이의 신호가 사라진다. `mutant-wake-unlocked`가 C1을, `mutant-wake-unlocked-hangup`이 C4를 위반한다. 경로 테스트도 이 틈을 결정적으로 재현한다.
- **hangup watch는 인터럽트만 건다(전).** peer가 끊긴 로그 전송 세션은 다음 flush까지 대기에 남는다. `mutant-hangup-intr-only`가 C4를 위반한다.
- **라운드 없이 한 번만 깨운다.** `mutant-wake-once`가 C1(liveness)을 위반한다.

## 근거

`docs/tla/CBRD-27430-logwr-stop`: claim C1~C4, `RESULT: OK`(2026-12-13, run `CBRD-27430-logwr-stop-20261213-234051-3984624`), mutant 9개, 계측 빌드의 실행 7개 trace validation. 경로 테스트는 `unit_tests/tla_paths/test_logwr_stop_paths.cpp`이고 mutant-paths 9/9 KILLED다.

| 측정 | 수정 전 (`cc37cbb57c`) | 수정 후 (`ab0b1fc21d`, fork 착지 `7c443280d4`) |
|---|---|---|
| HA 두 노드 병렬 stop 400회 중 멈춤(>40 s) | 2 (83.7 s, 80.3 s) | 0 (최장 29.6 s) |
| `FoldHa.ReceiverStopsAndStarts` 등 수신기 재시작 3항목 | 통과 | 5 없이 실패, 5와 함께 통과 |

C1의 가정: 세션 스레드, stop, hangup watch, flush의 write_end 대기에 weak fairness가 있다. peer는 다음 요청을 보내거나 끊는다(`ha_copy_log_timeout`).

C1의 제외 조건: `ha_copy_log_timeout = -1`이면서 연결만 유지하고 응답하지 않는 peer. 이때 stop은 develop처럼 `shutdown_wait_time_in_secs` 뒤 `_exit (0)`으로 끝난다.
