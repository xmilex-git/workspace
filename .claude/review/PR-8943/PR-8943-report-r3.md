# PR #8943 코드 리뷰 보고서 (3차, 증분)

**PR:** [CUBRID/cubrid#8943](https://github.com/CUBRID/cubrid/pull/8943)
**제목:** [CBRD-28647] A transaction left open keeps log archives from being removed without limit: report the transaction and abort it past a configured total size of archives
**작성자:** shparkcubrid
**HEAD SHA:** `39ec76a28f604c3e03627b75824d9e99d9439b84` (develop merge-base `7b1239e7b1`, 2차 리뷰 head `f2e1437476` 이후 2커밋: `fd4e24aed7`, `39ec76a28f`)
**JIRA:** CBRD-28647 (Improve Function/Performance, Develop, 첨부 없음) / 연관: CBRD-28673 (같은 결함 아님)
**TC PR:** CUBRID/cubrid-testcases#4719 (`tc/pr-8943` `7bce1525c6`, 변경 없는 draft) / CUBRID/cubrid-testcases-private-ex#5450 (`tc/pr-8943` `58dc113e80`)
**리뷰 일시:** 2026-12-08
**리뷰 결정:** 엔진 PR Request changes(인라인 Blocking 2 + 질문 1; 게시 6237861942, 인라인 4838785525 / 4838785541 / 4838785549) / TC PR cubrid-testcases-private-ex#5450 Approve(게시 6237862565) / cubrid-testcases#4719 리뷰 없음(머지 때 닫음) — 오케스트레이터 12-08 답

> **TL;DR** (Blocking): hgryoo 설계 제안(전체 크기 상한, -1436)과 코드 리뷰 7건이 반영됐습니다. 새로 들어간 두 경로가 결과를 바꿉니다. loaddb 세션 조회가 잠금 밖에서 tran index로만 세션을 찾아 그 사이 인덱스를 받은 다른 loaddb를 끊고(지연 주입 빌드에서 재현), 체크포인트 슬롯이 하나라 한 번에 둘을 중단하면 늦게 끝난 쪽의 롤백 로그가 정기 체크포인트까지 남습니다(계측 빌드에서 재현). HA에서 로그 복사기가 끊긴 동안 -1436이 남지 않는 것은 질문으로 남깁니다.

## Summary

- **변경 요약**: 한도를 "아카이브 전체 크기"(`log_archive_max_total_size`)로 바꾸고, 원인이 트랜잭션이 아니면 -1436만 남깁니다. 중단 요청 때와 중단한 트랜잭션이 끝난 것을 본 다음 삭제 때 체크포인트를 깨우고, loaddb 작업자는 그 세션 전체를 인터럽트합니다. 관리 유틸리티 제외, `TRAN_ACTIVE` 재확인, 접속 종료 대기 제거, `head_lsa` 한 번 읽기가 들어갔습니다.
- **주요 이슈**: Blocking 1 (다른 loaddb 세션 중단), Blocking 2 (두 번째 체크포인트 깨우기 누락)
- **확인 필요 사항**: HA에서 로그 복사기가 끊긴 동안 -1436이 남지 않는 것이 의도인지(질문 3)

---

## Findings

### Blocking (must fix)
1. `src/transaction/log_tran_table.c` `logtb_abort_tran_holding_archives` 마지막 줄 / `src/loaddb/load_session.cpp` `session::interrupt_if_tran` — 확인과 인터럽트는 `TR_TABLE_CS`(트랜잭션 테이블 잠금) 안에서 하지만, 접속 종료가 실패한 뒤의 세션 조회는 잠금을 놓은 다음 `tran_index`만으로 `m_tran_indexes`를 찾습니다.
   ```c
   TR_TABLE_CS_EXIT (thread_p);
   if (css_shutdown_conn_by_tran_index_and_client_id (tran_index, names->client_id, 0) == NO_ERROR) ...
   return cubload::worker_manager_interrupt_session_of_tran (tran_index);
   ```
   그 사이 지목한 트랜잭션이 끝나 인덱스를 놓고 다른 loaddb 세션의 작업자가 그 인덱스를 받으면, 그 세션의 작업자 전부가 인터럽트되고 세션이 실패합니다. -1435는 원래 트랜잭션을 가리킵니다. 계측 빌드(세션 조회 앞 60초 지연)에서 A의 작업자(index 2)를 지목한 뒤 index 2를 받은 B(`-c 200`, 3,000,000행)가 2,758,000행에서 `Has been interrupted`로 끝났습니다. 지목한 트랜잭션이 일반 csql 클라이언트이고 그 클라이언트가 나간 경우도 같습니다(TLA+ 반례 H7). JIRA AC "다른 세션은 영향받지 않는다"를 깹니다. `session::interrupt_if_tran`에 `trid`를 넘겨 `m_mutex` 아래에서 `tdes->trid`를 함께 비교하면 막힙니다(작업자는 `m_mutex` 아래에서만 인덱스를 놓습니다: `notify_batch_done_and_register_tran_end`). 모델 변형 `fixsess`가 통과합니다.

2. `src/transaction/log_page_buffer.c` `logpb_Tran_aborted_for_archives` — 중단한 트랜잭션을 기억하는 슬롯이 하나라, 한 삭제 호출이 둘을 중단하면(snapshot 경로 W, undo 경로 X) 나중에 처리한 X만 남습니다.
   ```c
   logpb_Tran_aborted_for_archives = trid;
   log_wakeup_checkpoint_daemon ();
   ```
   X의 롤백이 먼저 끝나면 다음 삭제가 체크포인트를 깨우지만 W는 아직 롤백 중이라 `last_arv_num_for_syscrashes`(체크포인트가 지키는 롤백 로그 하한)가 W의 첫 로그에 머뭅니다. W가 끝난 뒤에는 깨우는 호출이 없어 정기 체크포인트(`checkpoint_interval`, 기본 6분)까지 아카이브가 쌓이고, 그동안 -1436이 "트랜잭션 원인 아님"으로 남습니다. X는 SAVEPOINT만 쓴 세션처럼 첫 로그가 W보다 오래되고 MVCCID가 없는 트랜잭션입니다. 계측 빌드(`checkpoint_interval=60min`, W 2,000,000행 INSERT): W만 중단한 실행은 W가 끝난 뒤 두 번째 삭제에서 아카이브 1개로 돌아왔고, X와 W를 함께 중단한 실행은 W가 끝난 뒤 삭제 5번 내내 `last_arv_num_for_syscrashes`가 0에 머물러 아카이브가 11개에서 15개로 늘고 -1436이 5번 남았습니다. PR이 hgryoo 1번에 적은 "끝난 것을 다음 삭제 때 보면 한 번 더 깨운다"가 W에는 일어나지 않습니다(TLA+ 반례 H8). `reported_trid[kind]`처럼 종류별 슬롯 두 개로 두면 같은 종류의 다음 중단은 앞 트랜잭션이 남아 있는 동안 일어나지 않아(그 트랜잭션이 계속 가장 오래된 하한이고 롤백 중에는 `TRAN_ACTIVE`가 아님) 모델 변형 `slot2`가 통과합니다.

### Questions for the author
3. `src/transaction/log_page_buffer.c` `logpb_remove_archive_logs_exceed_limit` — HA 모드에서 `force_remove_log_archives=no`이고 로그 복사기가 붙어 있지 않으면(copylogdb가 멈춘 경우) `logwr_get_min_copied_fpageid ()`가 `NULL_PAGEID`를 돌려 `num_arv_left`를 구하기 전에 돌아가므로 -1436이 남지 않습니다. JIRA Specification은 HA 때문에 남는 아카이브도 -1436으로 알린다고 적습니다. 비HA에서 `force_remove_log_archives=no`면 `prm_tune_parameters`가 `log_max_archives`를 기본값으로 돌려 크기만 보는 첫 분기에서 -1436이 남는 것은 CI debug 빌드에서 확인했고(8라운드, -1436 4건), HA 경로는 돌려 보지 않았습니다.

## JIRA -> Engine PR

기준: Acceptance Criteria가 재현 조건에서 성립하고 Specification/Implementation 항목이 구현되었는가(design.md 없음).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1 기본 설정에서는 알림 외 동작이 같음 | TC A 항목 2(한도 0에서 중단 없음) head OK | 충족 |
| AC2 읽기/쓰기 방치를 각각 알림 | TC A(-1433), trace run rd/wr | 충족 |
| AC3 한도를 넘으면 중단하고 아카이브가 기준 수준으로 돌아옴 | TC B/C head OK, develop NOK; 두 트랜잭션을 한 호출에서 중단하면 정기 체크포인트까지 남음(Blocking 2) | 부분 |
| AC4 원인이 트랜잭션이 아니면 -1436만 | TC D head OK, develop NOK; HA에서 로그 복사기가 끊긴 경우는 코드상 -1436 없음(질문 3, 런타임 미확인) | 충족(질문 남음) |
| AC5 vacuum이 밀려 있을 뿐이거나 1개 이하면 중단 안 함 | 2차와 같은 코드, 모델 C1/C13 | 충족 |
| AC6 중단된 세션만 롤백, 다른 세션은 영향 없음 | 다른 loaddb 세션이 끊김(Blocking 1) | 미충족 |
| Spec: 관리 유틸리티·HA 복제·2PC prepared는 알림만 | `BOOT_NORMAL_CLIENT_TYPE`, R3의 `TRAN_ACTIVE` 재확인, 모델 kinds/prep, mutant replonly/nostate | 충족 |
| Spec: 접속이 닫히기를 기다리지 않음 | `css_shutdown_conn_by_tran_index_and_client_id (..., 0)` | 충족 |
| Impl: 중단 요청과 종료 확인 때 체크포인트를 깨움 | 구현됨, 슬롯 하나라 먼저 끝난 쪽만 확인(Blocking 2) | 부분 |
| DoD: 매뉴얼 | PR Remarks에 필요하다고만 적음 | 미충족(엔진 PR 범위 밖) |

판정: 미충족(AC6). CBRD-28673은 같은 결함이 아닙니다.

## TC PRs

기준: PR Remarks 검증 표와 추가 확인 항목(JIRA test.md 없음)이 TC PR에 있는가, 변경 파일이 맞는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 읽기 방치: 알림 / 상한에서 중단 | #5450 A, B | 통과 |
| 쓰기 방치: 중단·롤백, 쓰기 뒤 읽기 순서 | #5450 C 항목 5, 6, 7 | 통과 |
| 원인이 트랜잭션 아님: -1436만, 중단 없음 | #5450 D(상한 10M) | 통과 |
| 온라인 변경 | #5450 B, D(`SET SYSTEM PARAMETERS`) | 통과 |
| loaddb 중단, 실행 중 질의 중단, -1434 경로만 | 없음(작성자 수동 확인) | 미포함(2차와 같음) |

- 58dc113e8은 파라미터 이름과 답지 7개(`cbrd_26111` 6개, `bug_bts_5423` 1개)를 바꾸고 D를 더했습니다. D는 develop 7b1239e7b debug에서 NOK(-1436 0건), head debug에서 OK입니다.
- 셸 케이스라 헤더 `;` 규칙은 해당 없습니다. #4719는 변경이 없으므로 엔진 PR 머지 때 닫으면 됩니다.

판정: #5450 통과(Blocking 두 건은 타이밍 창이라 셸 TC로 다루지 않음).

## TLA+ Verification

TLA+ 검증: 실패(결함 H7, H8; head에서 C3, C15 위반) — `.claude/review/PR-8943/tla/archive-hold-r3/` (기록 실행 `RESULT: OK`, cfg 55개, run dir `archive-hold-r3-20261208-183955-1722420`)
- 속성: C3 safety(다른 세션은 건드리지 않음) head에서 위반(H7) / C15 liveness·safety(중단한 트랜잭션이 끝나면 깨운 체크포인트가 그 롤백 로그를 놓음) head에서 위반(H8) / C1, C2, C4, C5, C7, C9~C13 safety TLC 통과(경로 cfg), IndInv 귀납성 Apalache 통과(기록 실행 2485초, CTI 없음) / C6 safety TLC 통과(P41로 좁힘: R3와 R5 사이에 끝나거나 나간 트랜잭션은 -1435 없음) / C0 liveness TLC 통과 / TLAPS 요청 없음
- 결함: H7 — 일반 클라이언트가 R3 뒤에 나가고 다른 loaddb 세션 작업자가 그 인덱스를 받은 뒤 R5의 세션 조회가 그 세션을 인터럽트(witness-sess-newcomer, N = 2, 깊이 20) -> 런타임 재현, Blocking 1. H8 — X(MVCCID 없는 첫 로그)와 W(쓰기)를 한 호출에서 중단해 슬롯에 X만 남음(witness-slot-overwrite, 깊이 21) -> 런타임 재현, Blocking 2. 수정안 변형 `fixsess`(trid 비교) 5,120,960개 상태 통과, `slot2`(종류별 슬롯) 1,608,358개 상태에서 `SlotKeepsUndo`와 `AbortReleased` 통과
- mutant: cfg 20개(mutant 19개, `notie`는 C9와 C11 두 cfg) 모두 위반 검출(새로 3개: `nostate` f2e1437476의 R3 재확인 없음, `replonly` f2e1437476의 관리 유틸리티 허용, `noslot` 두 번째 깨우기 없음) / 살아남은 mutant 없음
- 경계: N = 2, MaxArv = 3, MaxId = 1, MaxCid = 2, MaxTr = 2, L = 0, Lim = 1. scale은 MaxArv = 4(통과). 경로 cfg는 경로에 필요한 환경 동작만 켭니다. C15 cfg는 정기 체크포인트를 끄고 purger 타이머("interval")를 켭니다. 같은 아카이브 안 첫 로그의 LSA 순서를 유령 변수 `hs`로 넣었습니다(없으면 P5 동률이 가짜 반례를 냄)
- trace validation: 수용 4건(rd, wr, work, slot; slot은 W 뒤 X 중단과 X 종료 뒤 Wk2를 포함), 거부 4건(P4 다른 인덱스, P13이 master보다 먼저 읽음, 세션 조회 결과 위조, 두 번째 깨우기를 이른 P0에 둠), 각 거부는 손상 지점에서 멈춤(270/279, 410/429, 383/401, 602/631). 계측 빌드 fd4e24aed7 + 167줄, `libcubrid.so.11.5` 247343ce...
- 반례: H7, H8은 위와 같음. 모델 단계에서 나온 P5 동률 반례 2건은 `hs`를 넣어 없앴습니다
- RESULT: OK — `tools/tla/tla-check --workers 8 --heap 16g`, 2026-12-08~09, cfg 55개 모두 기대대로(main 12,846,691개 상태 깊이 42, scale-arv 202,083,545개 상태 깊이 55 13499초, head-torn 68,384,119개 깊이 56, fixsess 5,120,960 / slot2 1,608,358 통과, witness-sess-newcomer 깊이 20, witness-slot-overwrite 깊이 21, apalache-indinv 2485초 통과). 게시한 내용과 어긋나는 결과 없음. 출력 전문 `evidence-r3/tla-full-r3.txt`, run dir는 정리 때 삭제

## Runtime Verification

- CI debug 빌드 head fd4e24aed7(run 48002624548, `libcubrid.so` e9426bdd...), `just ctp shell _40_guava/cbrd_28647`(PR=8943, TC `58dc113e80`): 8개 항목 모두 OK. 39ec76a28f는 헤더 안 구조체 위치만 옮겨 다시 돌리지 않았습니다.
- merge-base 7b1239e7b CI debug 빌드(`libcubrid.so` 96823915...), 같은 TC: 1, 3, 4, 5, 6, 8번 NOK(-1433 0건, 아카이브 56개, -1436 0건), 2와 7번 OK.
- 계측 빌드(fd4e24aed7 + TLATRACE 167줄, optdebug, `libcubrid.so.11.5` 247343ce...), 호스트 서버 포트 1700, 로그 볼륨 20M, 스크립트 `tla/archive-hold-r3/tools/scen3.sh`, 패치 `tools/patch3.py`:
  - sess(`log_max_archives=0`, 30M, 세션 조회 앞 60초 지연): A(`-c 1000000`, 400,000행, 키 399000에서 대기)의 작업자 index 2(trid 39)에 R3 인터럽트 -> 지연 중 A 작업자 롤백·반환(seq 16203) -> B(`-c 200`, 3,000,000행, client 213)의 작업자가 index 2를 받음(seq 16268) -> 조회(seq 119439)가 B의 작업자 8개를 인터럽트. A `Has been interrupted`(정상 대상), B `Has been interrupted`, 2,758,000행 적재 후. -1435는 A(index 2, process 1340559)를 가리킴.
  - slot-big / slot1-big(`log_max_archives=1`, 40M, `checkpoint_interval=60min`, W `INSERT` 2,000,000행): slot-big은 한 호출이 W(index 2)와 X(SAVEPOINT, index 1)를 중단, X 종료 뒤 Wk2(seq 2648, W 롤백 중), W 종료(seq 3606) 뒤 삭제 5번 `sc=0`, 아카이브 11 -> 15, -1436 5건. slot1-big(W만)은 W 종료 뒤 첫 삭제에서 Wk2, 체크포인트 `sc=11`, 다음 삭제에서 아카이브 1개.
  - slot / slot1(W 200,000행): W의 롤백이 다음 삭제 전에 끝나 두 실행 결과가 같음(아카이브 3 -> 1). 결과가 갈리려면 W의 롤백이 X 종료 뒤 첫 삭제보다 길어야 합니다.
  - rd, wr, work: trace validation용. rd -1435 1건 뒤 아카이브 1개, wr -1435 2건(쓰기 세션 먼저), work loaddb 작업자 index 2 -1435 뒤 `Has been interrupted`.
- CI debug 빌드 head, 비HA `force_remove_log_archives=no`, `log_max_archives=1`, 상한 10M: 8라운드에서 아카이브 0 -> 4, -1436 4건(`prm_tune_parameters`가 `log_max_archives`를 기본값으로 돌려 첫 분기에서 남음). HA 경로(질문 3)는 돌리지 않았습니다.
- gha-ci run 48002624548(head fd4e24aed7): build debug/release 통과. sql/shell/medium은 리뷰 시점에 실행 중이었고 판정 근거로 쓰지 않았습니다.

## Existing Comments

| 코멘트 | 내용 | 상태 |
|---|---|---|
| hgryoo 7479300247 / 7505196903 | 설계 의견(중단 기능, 전체 크기 상한, log_max_archives 기본값) | 작성자 7508307201로 반영 |
| hgryoo 인라인 7건 + xmilex-git 4823468770 | 체크포인트 구간, 접속 앵커 대기, head_lsa, TRAN_ACTIVE, 관리 유틸리티, loaddb 여러 배치, NOTE 2건 | fd4e24aed7로 반영, 답변 있음 |
| hgryoo 4836899282 | 구조체 위치 nit | 39ec76a28f로 반영 |
