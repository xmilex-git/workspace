---
status: accepted
date: 2026-12-04
---

# 취소는 열린 업로드에 요청 사이에도 닿고, 멈출 일이 없는 세션은 취소를 수락만 한다

CAS 폴드(CBRD-27430, PR 7837)의 세션은 브로커가 control channel로 넘긴 취소(`CANCEL`, 드라이버의 `QC`)를 ADR 0075의 결정 1에 따라 "요청을 실행 중일 때만" 받았고, 그 밖의 취소에는 -1019(`CAS_ER_QUERY_CANCEL`)로 답했다. [지도 티켓 #661](https://github.com/xmilex-git/workspace/issues/661)에서 이 규칙이 두 곳에서 develop CAS와 다르다는 것을 실측으로 확인했다(develop optdebug `9f39f237da`, 같은 probe `tools/fold-v2/harness/m661/probe_cancel.py`, 기록 `m661/probe-develop.log`).

| 요청 순서(취소는 모두 토큰·포트·세션 id가 맞는 `QC`) | develop CAS | ADR 0075의 폴드(`4df8dc8a64`) |
|---|---|---|
| `STREAM_INIT`(업로드, FINAL 아님) → `QC` → `STREAM_SEND_DATA` | 수락, -4(`ER_INTERRUPTED`), 스트림 닫힘 | -1019, 성공, 업로드 계속 |
| `STREAM_INIT` → `QC` → `STREAM_END` | 수락, -4 | -1019, 업로드가 완료됨 |
| `STREAM_INIT` → `QC` → `STREAM_ABORT` → 새 업로드 | 수락, 중단 성공, 새 업로드 성공 | -1019, 나머지 같음 |
| `STREAM_INIT` → `QC` → 업로드가 받지 않는 요청(-1220) → `STREAM_SEND_DATA` | 수락, 거절된 요청 뒤에도 -4 | -1019, 성공 |
| 다운로드만 열림 → `QC` → `STREAM_READ` | 수락, 읽기 성공 | -1019, 읽기 성공 |
| 트랜잭션 안·밖의 유휴 연결 → `QC` → 다음 요청 | 수락, 다음 요청 성공(트랜잭션 밖 3회 중 1회는 다음 요청이 -4) | -1019, 다음 요청 성공 |
| 세션 id가 틀린 `QC` | -1019 | -1019 |

develop CAS는 연결을 잡고 있는 동안(`UTS_STATUS_BUSY`) 요청 사이에도 `SIGUSR1`을 받고, 요청을 시작할 때 남은 취소를 지우되 업로드가 열려 있으면 지우지 않는다(`cas.c` `process_request`: 업로드가 열린 동안은 문장이 아직 실행 중이다). ADR 0075가 유휴 취소 -1019를 "develop CAS와 같다"고 적은 것은 실측과 달랐다.

## 결정 (사용자 2026-12-04)

1. **업로드가 열린 세션은 요청 사이에도 취소를 받는다.** 마지막 요청이 업로드를 열어 둔 세션(`binding->upload_open`)에 온 취소는 수락되고 트랜잭션에 인터럽트를 건다. 업로드의 다음 `STREAM_SEND_DATA`·`STREAM_END`가 -4로 끝나고 스트림이 닫힌다. `STREAM_ABORT`는 성공하고 취소를 지운다. 업로드가 받지 않는 요청(-1220)은 취소를 건드리지 않는다. 실행 중인 요청을 멈추기에 너무 늦게 닿은 취소도 업로드가 열려 있는 한 지우지 않는다(요청 종료가 `upload_open`일 때 인터럽트를 남긴다).
2. **멈출 일이 없는 세션은 취소를 수락만 한다.** 실행 중인 요청도 열린 업로드도 없는 세션(다운로드만 열린 세션 포함)에 온, 세션을 맞게 가리키는 취소는 수락(응답 0)으로 답하고 아무 것도 인터럽트하지 않는다. ADR 0075 결정 1의 "유휴 취소는 -1019"를 이 결정이 대체한다. develop의 응답 코드만 맞추며, 다음 요청이 -4로 죽는 develop의 경합은 따라 하지 않는다: 세션에 요청도 업로드도 없으면 인터럽트가 걸리지 않는다.
3. **세션을 가리키지 못한 취소는 그대로 -1019다.** 토큰·클라이언트 포트·세션 id가 맞지 않는 취소와, 끝나는 중인 세션에 온 취소는 거절하고 아무 것도 건드리지 않는다(ADR 0075의 위조 취소 판정은 바뀌지 않는다).

## 고려한 선택지

- 업로드 취소를 -1019로 두고 드라이버가 `STREAM_ABORT`를 보내게 한다: 업로드 중인 세션은 대부분의 시간을 다음 조각을 기다리며 보내므로 취소가 거의 항상 거절되고, `QC` 뒤의 `STREAM_END`는 업로드를 끝까지 완료한다. develop에서 되는 순서가 달라져 택하지 않았다.
- 유휴 취소 -1019 유지(ADR 0075): 아무 것도 취소되지 않았음을 드라이버에 알리지만 develop의 응답과 달라 CCI `cci_cancel`이 오류를 돌려준다. 사용자가 develop의 응답 코드를 택했다.

## 결과

- `handle_cancel`(`adoption.cpp`)은 `!closing && port_ok && sid_ok`이면 `CANCEL_REPLY{1}`을 보내고, 그 안에서 `tran_index`가 있고 `executing || upload_open`일 때만 인터럽트를 건다. `registry_request_end (tran_index, upload_open)`은 `binding->mutex` 아래에서 `executing`을 내리고 `upload_open`을 적으며, 업로드가 열려 있지 않을 때만 인터럽트를 지운다(엔진 `cas-fold-v2` `fce42c80e7`).
- thin csql은 응답을 기다리는 동안에만 취소를 보내고 다음 요청 전에 그 취소의 응답을 기다리므로(ADR 0075 결정 1의 나머지) 달라지는 것이 없다. 요청이 끝난 뒤 닿은 thin csql의 취소는 이제 수락으로 답할 뿐 여전히 아무 것도 인터럽트하지 않는다.
- 모델 `docs/tla/CBRD-27430-B5/ThinCancel`에 클라이언트 종류 `Client`("thin" | "driver"), 업로드 상태와 claim C3(`NoValidRefused`)·C4(`NoUploadCancelMissed`)를 넣어 다시 검증했다. 스트림 모델(`docs/tla/CBRD-27430-stream`)의 취소 step(`EnvCancel`)과 C7은 업로드가 열린 경우 코드와 다시 맞는다.
- smoke: 스트림 smoke 케이스 5가 게이트 체인(`tools/fold-v2/harness/m659/gate.sh`)에 돌아왔고, B5 smoke 케이스 7은 유휴 취소의 수락(local `CANCEL_REPLY{1}`, broker `QC` 0)을 기대한다. B1a smoke 케이스 1(유휴 세션 `QC` 응답 0)은 다시 통과한다.
- develop CAS와 남는 차이: develop 브로커는 수락을 9000(`CAS_CONV_ERROR_TO_OLD (0)`)으로 답하고 폴드는 0으로 답한다(드라이버는 음수만 오류로 본다). 트랜잭션 밖 유휴 취소 뒤 다음 요청이 -4로 끝나는 develop의 경합은 폴드에 없다.
- 요청 경계가 지우는 것은 세션 자신의 취소가 건 인터럽트뿐이다(2026-12-19, [최종 게이트](https://github.com/xmilex-git/workspace/issues/662)). `handle_cancel`은 `logtb_set_tran_index_cancel`로 인터럽트에 취소 표시(`tdes->cancel_interrupt`)를 함께 걸고, `registry_request_end`와 요청 시작의 `db_set_interrupt (0)`(`log_set_interrupt (0)`)은 `logtb_clear_tran_index_cancel`로 표시가 있는 인터럽트만 지운다. 다른 트랜잭션의 KILL QUERY가 쉬던 세션에 건 인터럽트는 develop CAS처럼 다음 요청이 받는다(이 결정 전의 폴드는 지워서 develop TC `cbrd_28681`·`cbrd_28682`·`cbrd_26218`이 실패했다). 모델 `ThinCancel` C5(`KillKept`).
