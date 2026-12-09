---
status: accepted
date: 2026-12-10
issue: CBRD-27430 (xmilex-git/workspace#686)
---

# 폴드 세션의 가장 바깥 요청은 wire 로 온 요청의 시작·끝 처리를 하고, 콜백의 요청은 락 요청 상태를 따로 갖는다

폴드 세션 스레드는 client 절반이 `enter_server ()` 로 서버 함수를 직접 부른다. develop 이 요청 하나의 앞뒤에서 하는 일은 `css_internal_request_handler` 와 `net_server_request` 에 있어서 폴드에는 빠져 있었다([요청 경계 티켓](https://github.com/xmilex-git/workspace/issues/686)의 표 1~9). 이 결정으로 가장 바깥 `enter_server ()` / `exit_server ()` 가 그 일을 한다.

## 정한 것

1. **가장 바깥 요청의 시작**은 `css_set_thread_info` (요청 코드, 락 요청 상태·`oos_oids`·재귀 깊이·리소스 트래커 초기화), 재활용된 워커가 갖는 `event_stats` 0, `net_server_request_begin` (요청 수 통계, `track_requests` 로그, 리소스 트래커 시작; `net_server_request` 와 같이 부르는 함수)이다. **끝**은 트래커 검사, `pgbuf_unfix_all`, 스레드 private heap 비우기, 지연 깨우기(`lock_deferred_wake_on_request_end`, CBRD-27654), `css_set_thread_info` 다. 순서는 develop 의 요청 끝과 같다.
2. **요청 코드는 호출 자리가 넘긴다.** `enter_server (NET_SERVER_...)` 177곳이 같은 함수의 CS 쪽이 보내는 코드를 넘겨 SHOW THREADS 와 `track_requests` 가 develop 과 같은 이름을 보인다. wire 요청이 없는 5곳(`boot_shutdown_server`, `boot_soft_rename`, `boot_copy`, `locator_log_force_nologging`, `logwr_serve_log_pages`)은 코드 없이 들어간다.
3. **콜백의 요청은 락 요청 상태를 따로 갖는다.** develop 에서 메서드·PL 콜백의 요청은 다른 워커 스레드의 별도 요청이라, 자기가 쓴 행에 대해 자기 요청 끝에 대기자를 깨우고 락 타임아웃도 따로 센다. 폴드에서는 같은 세션 스레드에서 바깥 요청 안에 중첩해 돌므로, 중첩 요청이 시작할 때 바깥 요청의 `epoch_seen` 과 recheck 기록을 치워 두고 빈 상태로 시작하며, 끝날 때 자기 깨우기를 내보낸 뒤 바깥 것을 되돌린다(`lock_nested_request_begin` / `lock_nested_request_end`). 통계와 트래커도 요청마다 한다. page unfix, private heap, 스레드 상태는 바깥 요청의 것이 살아 있으므로 가장 바깥에서만 한다.
4. **요청 사이의 세션 스레드는 `FREE` 다.** develop 에서 요청을 기다리는 연결에는 스레드가 없다. 폴드 세션은 스레드를 쥐고 있으므로 SHOW THREADS 에 트랜잭션 번호가 있는 `FREE` 행으로 보인다.

버린 대안: 깨우기를 가장 바깥 요청 끝에서만 내보내기(콜백이 쓴 행의 대기자가 develop 보다 늦게 깨어난다), 중첩 요청 끝마다 스레드가 쥔 epoch 을 내보내기(바깥 문장이 아직 쓰는 행의 대기자를 일찍 깨워 CBRD-27654 가 미룬 이유와 어긋난다).

## develop 과 달라지는 것 (사용자 2026-12-10 수용)

바깥 요청의 parallel task 가, 리더(세션 스레드)가 콜백 안에 있는 동안 끝나면 task 가 넘기는 epoch 이 중첩 요청의 자리에 들어가 **콜백 요청 끝**에 나간다. develop 에서는 바깥 요청의 스레드에 들어가 바깥 문장 끝에 나간다. 깨어난 대기자는 다시 읽고 행이 아직 남의 것이면 다시 기다리므로 결과와 오류는 같다. 똑같이 맞추려면 task 가 넘길 자리를 요청마다 따로 두어야 하고 develop 과 공유하는 락 매니저 경로가 바뀐다.

## 근거

`docs/tla/CBRD-27430-reqend` (claim C1~C5, `RESULT: OK` 는 그 MAP.md 의 Result) 와 `tools/fold-v2/harness/r686/smoke_r686.sh` 의 실측이다(이 호스트, optdebug; develop 은 `7ccb5bc867`, 결정 전 폴드는 `3b9dd02ffc`, 폴드는 `6b9ce2cdfa`).

| 상황 | develop | 결정 전 폴드 | 폴드 |
|---|---|---|---|
| A 가 `ROLLBACK TO SAVEPOINT` 뒤 다른 행을 `UPDATE` 하고 10초 쥠; A 가 푼 행을 기다리던 B 의 대기 | 2010 ms (A 의 UPDATE 끝) | 12010 ms (A 의 COMMIT) | 2010 ms |
| 같은 상황에서 A 의 두 번째 쓰기가 3.8초 도는 PL/CSQL 프로시저 안의 `UPDATE`; A 의 롤백 뒤 B 의 대기 | 16 ms | 4106 ms | 16 ms |
| 4초 기다린 B 의 다음 문장이 같은 owner 를 기다릴 때의 락 타임아웃(6초) | 6초 전부 | (깨우기가 없어 판정 불가) | 6초 전부 |
| 문장 20개를 돈 세션이 올린 `Num_network_requests` | 159 | 0 | 257 |
| SHOW THREADS: 자는 문장 / 유휴 세션 | `WAIT` `QM_QUERY_EXECUTE` / 행 없음 | `WAIT` 요청 이름 없음 / `RUN` | `WAIT` `QM_QUERY_EXECUTE` / `FREE` |
