# PR #8943 코드 리뷰 보고서 (4차, 증분)

**PR:** [CUBRID/cubrid#8943](https://github.com/CUBRID/cubrid/pull/8943)
**제목:** [CBRD-28647] A transaction left open keeps log archives from being removed without limit: report the transaction and abort it past a configured total size of archives
**작성자:** shparkcubrid
**HEAD SHA:** `b0ce08a153194a7453c1b98fd0ebb2bede36dce8` (develop merge-base `7b1239e7b1`, 3차 리뷰 head `39ec76a28f` 이후 1커밋, 6파일 +38/-17)
**JIRA:** CBRD-28647 (Improve Function/Performance, Develop, 첨부 없음) / 연관: CBRD-28673 (같은 결함 아님)
**TC PR:** CUBRID/cubrid-testcases#4719 (`tc/pr-8943` `7bce1525c6`, 변경 없는 draft) / CUBRID/cubrid-testcases-private-ex#5450 (`tc/pr-8943` `58dc113e80`, 3차 이후 변경 없음)
**리뷰 일시:** 2026-12-09
**리뷰 결정:** 엔진 PR Request changes(인라인 Blocking 1 + 비차단 1; 게시 6253897036, 인라인 4851415336 / 4851415340) / TC PR cubrid-testcases-private-ex#5450 3차 Approve 6237862565 유지, 새 게시 없음 / cubrid-testcases#4719 리뷰 없음(머지 때 닫음) — 오케스트레이터 12-09 답

> **TL;DR** (Blocking): 3차에서 남긴 세 건(다른 loaddb 세션 중단, 체크포인트 칸 하나, HA에서 -1436 누락)은 고쳐졌고, 계측 빌드와 CI 빌드에서 각각 다시 돌려 확인했습니다. 대신 정리 서버가 loaddb를 중단하면, 작업자가 인터럽트보다 세션 실패 표시를 먼저 볼 때 loaddb가 이유를 찍지 않고 exit 0으로 끝납니다. head 실행 4번 중 2번이 그랬습니다.

## Summary

- **변경 요약**: `session::interrupt_if_tran`이 `m_mutex` 아래에서 인덱스의 trid를 비교합니다. 중단한 트랜잭션을 기억하는 칸을 종류별(vacuum, 롤백)로 둘 둡니다. 복사기가 붙지 않은 두 조기 반환에서도 -1436을 남깁니다.
- **주요 이슈**: Blocking 1 (정리 서버가 중단한 loaddb가 exit 0)
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)
1. `src/loaddb/load_session.cpp` `session::interrupt_if_tran` — 세션을 메시지 없이 `fail (true)`로 실패시킵니다. 로더는 행마다 `m_session.is_failed ()`를 보고, 실패면 오류를 남기지 않고 돌아갑니다(`server_object_loader::process_line`, `finish_line`, `flush_records`). 다른 배치가 이미 오류를 남겼다고 보는 것입니다.
   ```cpp
   for (auto &it : m_tran_indexes)
     (void) logtb_set_tran_index_interrupt (thread_p, it, true);
   fail (true);
   ```
   작업자가 R3의 인터럽트 플래그보다 이 실패 표시를 먼저 보면 배치는 조용히 롤백됩니다. 클라이언트 `ldr_server_load`는 `error_message`가 있을 때만 3을 돌려주므로, loaddb는 `Total 0 object(s) inserted, 0 object(s) failed.`를 찍고 exit 0으로 끝납니다. 이 loaddb를 부른 스크립트는 적재가 성공했다고 보고 다음 단계로 넘어갑니다. PR 본문 46행 시나리오(`-C -c 1000000`, 400,000행, 다른 세션이 키 399000을 잡음, 상한 30M)를 돌린 결과는 다음과 같습니다. head CI debug 빌드에서 3번 중 1번, 계측 빌드에서 1번 중 1번이 exit 0이었습니다. 나머지 2번은 `Line 337171:Has been interrupted.`, exit 3이었습니다. 네 번 모두 -1435는 loaddb(index 2)를 가리킵니다. 같은 빌드에서 배치가 스스로 실패하면(중복 키) loaddb는 오류 줄을 찍고 exit 3을 돌려줍니다. 작업자를 `cubrid killtran`으로 죽여도 `Server no longer responding.`과 exit 3입니다. 그래서 PR 본문 19행과 JIRA Implementation의 "배치 하나가 실패했을 때 loaddb가 하는 것과 같음"이 클라이언트 결과에서는 성립하지 않습니다. `fail (true)` 앞에서 세션에 중단 이유를 남기면 됩니다. `on_error`와 같은 방식으로 `m_stats.error_message`에 append하고 `collect_stats ()`를 부르면 되고, `m_mutex`는 이미 쥐고 있습니다. 그러면 클라이언트 `print_stats`가 그 줄을 찍고 3을 돌려줍니다.

### Non-blocking (should consider)
2. `src/loaddb/load_session.cpp:456` `session::interrupt_if_tran` NOTE — "a worker gives its transaction index back only after it leaves m_tran_indexes"는 코드와 순서가 반대입니다. `notify_batch_done_and_register_tran_end`는 `logtb_free_tran_index` 다음에 `m_tran_indexes.erase`를 부릅니다. 둘이 같은 `m_mutex` 구간 안이라 결론(집합에 있는 동안 그 인덱스의 트랜잭션은 그 작업자의 것)은 맞습니다. 다음에 이 코드를 고치는 사람이 순서를 믿고 둘을 떼어 놓지 않도록, NOTE를 "free하고 집합에서 빠지는 것이 같은 `m_mutex` 구간 안"이라고 고치면 됩니다.

## JIRA -> Engine PR

기준: Acceptance Criteria가 재현 조건에서 성립하고 Specification/Implementation 항목이 구현되었는가(design.md 없음).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1 기본 설정에서는 알림 외 동작이 같음 | TC A 항목 2 head4 OK | 충족 |
| AC2 읽기/쓰기 방치를 각각 알림 | TC A, trace run rd/wr | 충족 |
| AC3 한도를 넘으면 중단하고 아카이브가 기준 수준으로 돌아옴 | TC B/C head4 OK; 두 트랜잭션을 한 호출에서 중단해도 W 종료 뒤 두 번째 삭제에서 아카이브 1개(slot-big) | 충족 |
| AC4 원인이 트랜잭션이 아니면 -1436만 | TC D head4 OK; 복사기 없는 경로 39ec76a28f 0건 -> b0ce08a153 3건 | 충족 |
| AC5 vacuum이 밀려 있을 뿐이거나 1개 이하면 중단 안 함 | 3차와 같은 코드, 모델 C1/C13 | 충족 |
| AC6 중단된 세션만 롤백, 다른 세션은 영향 없음 | 지연 주입 실행 sess에서 B 3,000,000행 모두 적재, 조회 `found=0` | 충족 |
| Spec: 관리 유틸리티·HA 복제·2PC prepared는 알림만 | 3차와 같은 코드, 모델 kinds/prep, mutant replonly/nostate | 충족 |
| Spec: HA 때문에 남는 아카이브도 -1436 | 복사기 없는 두 조기 반환에서 보고 | 충족 |
| Impl: loaddb는 세션 전체를 인터럽트(배치 하나가 실패했을 때와 같음) | 작업자는 깨어나지만, 클라이언트가 exit 0으로 끝나는 경우가 있음(Blocking 1) | 부분 |
| Impl: 중단 요청과 종료 확인 때 체크포인트를 깨움 | 종류별 칸, `Wk2 k=0`/`k=1` 따로 | 충족 |
| DoD: 매뉴얼 | PR Remarks에 필요하다고만 적음 | 미충족(엔진 PR 범위 밖) |

판정: 부분(Blocking 1). CBRD-28673은 같은 결함이 아닙니다.

## TC PRs

기준: PR Remarks 검증 표와 추가 확인 항목(JIRA test.md 없음)이 TC PR에 있는가, 변경 파일이 맞는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 읽기 방치: 알림 / 상한에서 중단 | #5450 A, B | 통과 |
| 쓰기 방치: 중단·롤백, 쓰기 뒤 읽기 순서 | #5450 C 항목 5, 6, 7 | 통과 |
| 원인이 트랜잭션 아님: -1436만, 중단 없음 | #5450 D | 통과 |
| 온라인 변경 | #5450 B, D | 통과 |
| loaddb 중단, 실행 중 질의 중단, -1434 경로만 | 없음(작성자 수동 확인) | 미포함(3차와 같음) |

- #5450은 3차 승인(58dc113e8) 뒤 바뀌지 않았습니다. 엔진 head가 바뀌어 b0ce08a153 CI debug 빌드에서 다시 돌렸고 8개 항목 모두 OK입니다.
- #4719는 변경이 없으므로 엔진 PR 머지 때 닫으면 됩니다.

판정: #5450 통과(3차 승인 유지, 새 게시 없음). Blocking 1은 타이밍에 달려 셸 TC로 다루지 않습니다.

## TLA+ Verification

- `tools/tla/tla-check --workers 8 --heap 16g tla/archive-hold-r4` 기록 실행 `RESULT: OK`: 54개 cfg 모두 기대대로, 실패 0(출력 `evidence-r4/tla-full-r4.txt`).
- head-sess(H7 수정) 5,120,960 상태, head-slot(H8 수정) 1,608,358, nocopy(HA 복사기 없음 -1436) 13,452,212, scale-arv 200,629,261(깊이 55) 통과.
- 변이 22개 모두 해당 속성에 걸렸고, 기록 실행 5개(nocopy, rd, slot, work, wr)가 모델에서 받아들여졌으며, 손상시킨 실행 6개는 모두 거부됐습니다.
- Apalache IndInv 귀납성 1966초 통과(첫 기록 실행은 호스트 부하 68에서 3600초 제한에 걸려 7200초로 올려 다시 돌림).
- Blocking 1(H9, 중단된 loaddb가 0으로 종료)은 클라이언트 쪽 결과라 모델 밖입니다. 게시한 4차 리뷰와 어긋나는 결과는 없습니다.

## Runtime Verification

- head b0ce08a153 CI debug 빌드(gha-ci run 48209678692, `libcubrid.so` 295dec11...), `just ctp shell _40_guava/cbrd_28647`(PR=8943, TC `58dc113e80`): 8개 항목 모두 OK.
- 계측 빌드(b0ce08a153 + TLATRACE 167줄, optdebug, `libcubrid.so.11.5` 68ccfb03...), 호스트 서버 포트 1703, 로그 볼륨 20M, 스크립트 `tla/archive-hold-r4/tools/scen4.sh`:
  - sess(H7, `log_max_archives=0`, 30M, 세션 조회 앞 60초 지연): A의 작업자(index 2, trid 39)에 R3 인터럽트. 지연 중 A 작업자가 index 2를 놓았고(seq 13448), B(client 213)의 작업자가 index 2를 받았습니다(seq 13454, trid 2836). 조회(seq 129372)는 `found=0`이었습니다. B는 `Total 3000000 object(s) inserted`, A는 `Line 224821:Has been interrupted.`로 끝났습니다. 3차 head에서는 B가 2,758,000행에서 끊겼습니다.
  - slot-big(H8, `log_max_archives=1`, 40M, `checkpoint_interval=60min`, W 2,000,000행): 한 호출이 W(trid 47, `Wk1 k=0`)와 X(trid 38, `Wk1 k=1`)를 중단했습니다. X가 끝난 뒤 `Wk2 k=1`(seq 1713), W가 끝난 뒤 `Wk2 k=0`(seq 60950)이 나왔습니다. 이어서 체크포인트가 `sc=11`로 옮겼고, 다음 삭제에서 아카이브가 1개로 돌아왔습니다(round 4). -1436은 2건입니다. 3차 head에서는 W가 끝난 뒤 삭제 5번 내내 `sc=0`이었고, 아카이브가 11개에서 15개로 늘었습니다.
  - nocopy(HA 경로, `log_max_archives=1`, 30M, 3라운드 뒤 `SET SYSTEM PARAMETERS 'force_remove_log_archives=no'`): 비HA라 복사기가 없어 `min_copied_pageid == NULL_PAGEID` 반환으로 갑니다(`P6 early=2` 3건). 같은 시나리오를 CI debug 빌드로 돌렸습니다. 39ec76a28f(`libcubrid.so` 08e52332...)는 아카이브 1 -> 4, -1436 0건이었고, b0ce08a153은 아카이브 1 -> 4, -1436 3건(개수가 바뀔 때마다)이었습니다.
  - rd, wr, work, slot, nocopy: trace validation용.
- loaddb 중단 뒤 클라이언트 결과(Blocking 1), b0ce08a153 CI debug 빌드, `log_max_archives=0`, 30M, PR 본문 46행 시나리오:
  - 정리 서버가 중단한 실행 3번: exit 0(메시지 없음) 1번, `Has been interrupted`와 exit 3이 2번. 계측 빌드 work 1번도 메시지 없음.
  - 비교 1(상한 없음): 작업자를 `cubrid killtran -i 3 -f`로 죽이면 `Server no longer responding.`, exit 3.
  - 비교 2: 중복 키로 배치가 스스로 실패하면 `Line 1002:Operation would have caused one or more unique constraint violations...`, exit 3.
- gha-ci run 48209678692(head b0ce08a153): build debug/release 통과. sql/shell/medium은 리뷰 시점에 실행 중이었고 판정 근거로 쓰지 않았습니다.

## Existing Comments

| 코멘트 | 내용 | 상태 |
|---|---|---|
| xmilex-git 4838785525 / 4838785541 / 4838785549 (3차) | H7, H8, HA -1436 질문 | 작성자 4850551680 / 4850551902 / 4850552130으로 b0ce08a153에 반영, 위 실행으로 확인 |
