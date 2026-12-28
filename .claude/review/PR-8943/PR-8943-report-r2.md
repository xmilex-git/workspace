# PR #8943 코드 리뷰 보고서 (2차, 증분)

**PR:** [CUBRID/cubrid#8943](https://github.com/CUBRID/cubrid/pull/8943)
**제목:** [CBRD-28647] A transaction left open keeps log archives from being removed without limit: report the transaction and abort it past a configured size of archives
**작성자:** shparkcubrid
**HEAD SHA:** `f2e143747648b56179d1957627e30696e1ac5016` (develop merge-base `7b1239e7b1`, 1차 리뷰 head `8d6d83702b` 이후 2커밋: `8319cf1b51`, `f2e1437476`)
**JIRA:** CBRD-28647 (Improve Function/Performance, Develop, 첨부 없음) / 연관: CBRD-28673 (아카이브 복사 비용 측정, 같은 결함 아님), CBRD-23881 (같은 결함 아님)
**TC PR:** CUBRID/cubrid-testcases#4719 (`tc/pr-8943`, 변경 없는 draft) / CUBRID/cubrid-testcases-private-ex#5450 (`tc/pr-8943` `b5dec89432`)
**리뷰 일시:** 2026-12-07
**리뷰 결정:** 엔진 PR Approve(인라인 1개, Non-blocking; 게시 6218911348, 인라인 4823468770) / TC PR cubrid-testcases-private-ex#5450 Approve(게시 6218911835) / cubrid-testcases#4719 리뷰 없음(머지 때 닫음) — 오케스트레이터 12-07, P41 기준

> **TL;DR** (Non-blocking): 1차 리뷰의 세 가지(vacuum 하한 값을 따로 읽어 엉뚱한 세션을 중단, "읽기 세션은 남는다"는 설명, 확인과 interrupt 사이에 새 접속이 끼어듦)와 hornetmj의 loaddb -1435 누락이 모두 고쳐졌습니다. 새 커밋 두 개에서 새로 생긴 결함은 찾지 못했습니다. TLA+ 기록 실행은 RESULT: OK이고, 남은 것은 `logpb_report_tran_holding_archives` 주석 한 곳(알림 dedup이 종류별)뿐입니다.

## Summary

- **변경 요약**: vacuum master가 멈춘 블록과 MVCCID를 `blocked_mutex` 하나로 묶어 쓰고, purger는 같은 mutex 아래에서 두 값을 읽어 자기가 이미 읽은 페이지와 비교합니다. 확인과 interrupt는 `TR_TABLE_CS` 읽기 모드 안으로 옮겼고, loaddb worker에도 -1435를 남깁니다.
- **주요 이슈**: 없음(주석 한 곳 Non-blocking)
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)
1. `src/transaction/log_page_buffer.c` `logpb_report_tran_holding_archives` NOTE — 주석은 "The same transaction is reported again only when the number of archives it keeps changes"라고 하지만, dedup 배열(`reported_trid[kind]`, `reported_num_arv_held[kind]`)은 -1433/-1434 종류별입니다. 그래서 vacuum과 undo를 둘 다 쥔 트랜잭션은 purger가 같은 `nxarv_num`으로 두 번 돌 때(실행 중에 아카이브가 하나 더 생긴 경우) -1434(2개) 뒤에 -1433(2개)으로 한 줄 더 남습니다. 첫 번째 실행은 master가 그 블록을 기록하기 전이라 undo로만 지목하고, 두 번째 실행은 두 경로가 같은 개수여서 동률 규칙으로 snapshot 쪽을 따릅니다. TLA+ main cfg에서 깊이 25로 나왔고(H5), 계측 빌드 run 5개에서는 나오지 않았습니다. 결과는 알림 한 줄이므로 주석을 종류별로 고치면 됩니다(P41: 틀린 결과·크래시·데이터 손실 아님).

## JIRA -> Engine PR

기준: Acceptance Criteria가 재현 조건에서 성립하고 Implementation 항목이 구현되었는가(design.md 없음).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1 기본 설정에서는 알림 외 동작이 같음 | TC A 항목 2(한도 0에서 중단 없음) head OK | 충족 |
| AC2 읽기/쓰기 방치를 각각 알림 | TC A(-1433), trace run wr/rd | 충족 |
| AC3 한도를 넘으면 중단하고, 아카이브가 기준 수준으로 돌아옴 | TC B/C head OK, develop NOK(아카이브 56개) | 충족 |
| AC4 vacuum이 밀려 있을 뿐이거나 한도 안쪽이면 중단하지 않음 | `blocked_mutex` 짝 읽기 + P0 페이지 비교, trace run torn(지연 8초) -> master가 page 4402(MVCCID 72)로 옮겨간 뒤 P13이 kp=186과 비교해 r=0, -1435 0건 | 충족 |
| AC5 중단된 세션만 롤백되고 다른 세션은 영향 없음 | 확인과 interrupt가 `TR_TABLE_CS` 읽기 모드 안에 있음, trace run newc(지연 6초) -> U_OPEN 인덱스 반환이 6초 동안 `TR_TABLE_CS`를 기다림, 같은 인덱스의 U_NEW는 SELECT 2번 1000 | 충족 |
| Impl: 두 하한 개수, 2개부터 알림, LOG_CS 밖에서 중단, 대상 제외(시스템·vacuum·HA·2PC) | 1차와 같음, 모델 C7/C12/C13 | 충족 |
| Impl(2차): loaddb worker 중단에도 -1435 | `css_get_tran_index_by_client_id` 폴백, trace run work -> worker(index 2) -1434 뒤 -1435, loaddb "Has been interrupted" | 충족(세션 접속이 이미 닫히는 경우는 아래 TLA+ H6, 사용자가 볼 결과 같음) |
| DoD: 매뉴얼 | PR Remarks에 필요하다고만 적음 | 미충족(엔진 PR 범위 밖, 1차와 같음) |

판정: 충족(매뉴얼만 엔진 PR 범위 밖). CBRD-28673은 아카이브 복사 비용을 재는 별도 이슈이고, 이 PR이 해결할 대상이 아닙니다.

## TC PRs

기준: PR Remarks 검증 표와 추가 확인 항목(JIRA test.md 없음)이 TC PR에 있는가, 변경 파일이 맞는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 방치 없음: 아카이브 1개 | TC 없음(부하만 있는 기준선) | 미포함(1차와 같음) |
| 읽기 방치: 알림 / 한도에서 중단 | #5450 A, B | 통과 |
| 쓰기 방치: 알림 / 중단·롤백 | #5450 C 항목 5, 6(커밋 뒤 t2 개수) | 통과 |
| 쓰기 뒤 읽기: 쓰기 세션이 먼저 중단됨 | #5450 C 항목 5(u_write 중단, u_late 남음) | 통과 |
| 온라인 변경 | #5450 B | 통과 |
| 실행 중인 질의 중단, 롤백 로그 경로만(-1434) | 없음 | 미포함(1차와 같음) |
| loaddb worker 중단(-1435) | 없음(작성자 수동 확인, 리뷰 trace run work) | 미포함 |

- 1차 지적 두 건이 반영됐습니다. 182행 롤백 확인은 u_write를 fifo로 띄워 `commit;`을 보낸 뒤 t2를 세도록 바뀌었고, develop 7b1239e7b debug에서 1(NOK), head에서 0(OK)으로 갈립니다. 설명 블록(11행)도 실제 순서로 고쳐졌습니다.
- C 시나리오의 "u_late가 먼저 접속해 트랜잭션 테이블에서 앞선다"는 가정을 리뷰 전용 케이스로 10회 확인했고, 10회 모두 u_late=1, u_write=2였습니다.
- `bug_bts_5423.answer`(hornetmj 지적)는 f3231b7ba에서 반영됐습니다. soheejung-cs의 룰북 항목은 작성자가 b5dec8943에서 반영했다고 답했고, 이번 리뷰는 그 반영을 따로 판정하지 않습니다.
- #4719는 변경이 없으므로 엔진 PR 머지 때 닫으면 됩니다.

판정: #5450 통과.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8943/tla/archive-hold/` (`RESULT: OK`, run dir `archive-hold-20261207-170113-4021094`)
- 속성: C1 safety(한도를 넘게 붙잡은 트랜잭션만 중단, vacuum이 밀려 있거나 그 사이 진행했으면 지목 안 함) TLC 통과 / C2 safety TLC 통과 / C3 safety(새 접속은 interrupt를 받지 않음) TLC 통과 / C4, C5, C7, C11, C12, C13 safety TLC 통과, IndInv 귀납성 Apalache / C6 safety(세션 접속이 열려 있는 loaddb worker까지 -1435) TLC 통과 / C9 safety(쓰기 세션 먼저, 읽기 세션은 그 뒤) TLC 통과 / C10 safety(같은 종류의 알림은 개수가 바뀔 때만) TLC 통과 / C0 liveness(지목) TLC 통과 / TLAPS 요청 없음. C8(읽기 세션은 남음)은 작성자가 철회했고, witness-reader-later로 head에서 거짓임을 확인
- 결함: 없음. 1차 H2(torn)·H3(newcomer)·H4(worker)는 head에서 고쳐졌습니다. 각각을 mutant `torn`, `unlocked34`, `noworker`로 되돌리면 위반이 검출됩니다. 2차 반례 두 건은 결과를 바꾸지 않아 claim을 좁혔습니다(리뷰 세션 판단, cubrid-pr-review P41). H5: C10, -1434 뒤 같은 개수의 -1433 한 줄 -> 주석 지적(Non-blocking 1). H6: C6, 세션 접속이 이미 닫히는 중인 worker에 -1435 없음 -> 게시하지 않음
- mutant: 18개 모두 위반 검출 / 살아남은 mutant 없음
- 경계: N = 2, MaxArv = 3, MaxId = 1, MaxCid = 2, MaxTr = 2, L = 0, Lim = 1(상태 652만 개). scale은 MaxArv = 4(상태 8,837만 개, 깊이 55). 경로 cfg는 경로에 필요한 환경 동작만 켭니다. IndInv 귀납성은 Apalache로 main 상수에서 확인했습니다(C1~C3, C6, C9, C10은 TLC 경계 안에서만). liveness는 TLC 경계 안에서만
- trace validation: 수용 5건(rd, wr, torn, newc, work), 거부 5건(P4 다른 인덱스, P13이 master보다 먼저 읽음, dedup 상태 위조, R4가 새 접속에 떨어짐, worker 폴백이 자기 인덱스를 찾음). 계측 빌드 f2e1437476 + 155줄, `libcubrid.so.11.5` 08c05154...
- 반례: Apalache CTI 4건은 모두 도달 불가 상태여서 IndInv를 보강했습니다. trace 불일치 1건(work의 롤백 시작 상태)은 계측이 그 순간을 기록하지 않은 것이라 정규화에서 보정했습니다. H5와 H6은 위와 같습니다

## Runtime Verification

- CI debug 빌드 head `8319cf1b51`(`libcubrid.so` d39b4c31...), `just ctp shell _40_guava/cbrd_28647`(PR=8943, TC `b5dec89432`): 7개 항목 모두 OK(37초).
- CI debug 빌드 head `f2e1437476`, 같은 실행: 7개 항목 모두 OK(36초, `libcubrid.so` dbc45915..., TC `b5dec89432`).
- merge-base `7b1239e7b` CI debug 빌드(`libcubrid.so` 9682391...), 같은 TC: 항목 1, 3, 4, 5, 6 NOK(아카이브 56개, t2 개수 1), 항목 2와 7은 OK. 수정 전후가 갈립니다.
- 리뷰 전용 셸 케이스 `r8943_order`(TC_REF=develop, as-is, head 8319cf1b51 CI debug): cbrd_28647의 세션 함수 그대로 u_late, u_write를 10회 띄움 -> 10회 모두 u_late=1, u_write=2. 의심했던 인덱스 순서 역전은 재현되지 않아 지적에서 뺐습니다.
- 계측 빌드(f2e1437476 + TLATRACE 155줄, optdebug, `libcubrid.so.11.5` 08c05154...), 호스트 서버 포트 1709: run rd(읽기 세션 -1433 2회 뒤 -1435, 아카이브 1개로 복귀), wr(U_OPEN 쓰기 세션 -1435 뒤 U_LATE 읽기 세션 -1435, C9), torn(위 AC4), newc(위 AC5), work(위 AC6). 스크립트 `.claude/review/PR-8943/tla/archive-hold/tools/scen2.sh`, 계측 패치 `tools/patch2.py`.
- gha-ci run 47756611015(head f2e1437476): build debug/release, medium 통과. sql/shell은 리뷰 시점에 실행 중이었고, 판정 근거로 쓰지 않았습니다.

## Existing Comments

| 코멘트 | 내용 | 상태 |
|---|---|---|
| xmilex-git 4809717611 / 4809717614 / 4809717619 | 1차 인라인 세 건 | 작성자가 8319cf1b51로 답함, 반영 확인 |
| hornetmj 4808778409 | loaddb worker -1435 누락 | 8319cf1b51로 답함, 반영 확인 |
| greptile 4808550521 | `blocked_*` plain 필드 경쟁 | 8319cf1b51(mutex)로 답함, 반영 확인 |
