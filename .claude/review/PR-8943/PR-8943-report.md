# PR #8943 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8943](https://github.com/CUBRID/cubrid/pull/8943)
**제목:** [CBRD-28647] A transaction left open keeps log archives from being removed without limit: report the transaction and abort it past a configured size of archives
**작성자:** shparkcubrid
**HEAD SHA:** `8d6d83702b05392969893e01743bef5e35ca7d0c` (develop merge-base `7b1239e7b1`)
**JIRA:** CBRD-28647 (Improve Function/Performance, Develop, 첨부 없음) / 연관: CBRD-23881 (vacuumdb --dump, 같은 결함 아님)
**TC PR:** CUBRID/cubrid-testcases#4719 (`tc/pr-8943` `7bce1525`, 변경 없는 draft) / CUBRID/cubrid-testcases-private-ex#5450 (`tc/pr-8943` `8744bb2e`)
**리뷰 일시:** 2026-12-05
**리뷰 결정:** 엔진 PR Request changes / TC PR cubrid-testcases-private-ex#5450 Comment / cubrid-testcases#4719 리뷰 없음(머지 때 닫음)

> **TL;DR** (Blocking): purger가 vacuum 하한 세 값(`vacuum_first_pageid`, `blocked_blockid`, `blocked_oldest_visible_mvccid`)을 따로 읽어, 아카이브를 하나도 붙잡지 않은 세션이 이미 끝난 세션의 범위로 지목되고 중단될 수 있습니다(지연 주입으로 재현). 그 밖에 "쓰기 세션만 중단, 읽기 세션은 남음"이라는 설명과 주석이 다음 아카이브에서 깨지고, 중단 확인과 인터럽트 사이에 같은 인덱스를 받은 새 접속이 인터럽트를 받습니다.

## Summary

- **변경 요약**: 아카이브 삭제를 막는 트랜잭션을 -1433/-1434로 알리고, 새 파라미터 `log_max_archive_size_held_by_transaction`을 넘으면 그 트랜잭션을 killtran처럼 중단(-1435)
- **주요 이슈**: vacuum 하한 값을 한 시점에 읽지 않아 엉뚱한 세션을 중단(Blocking 1)
- **확인 필요 사항**: 기존 리뷰 2건(loaddb -1435 누락, plain 필드) 답변, PR 설명과 JIRA 제목 갱신

---

## Findings

### Blocking (must fix)
1. `src/query/vacuum.c` `vacuum_get_blocking_mvccid` / `src/transaction/log_page_buffer.c` `logpb_remove_archive_logs_exceed_limit` — keep_from(`vacuum_first_pageid`, 함수 첫머리), `blocked_blockid`, keep_from 재읽기, `blocked_oldest_visible_mvccid`가 모두 따로 읽힘 -> 오래된 세션 A가 그 사이 커밋하고 vacuum master가 새 MVCCID(뒤의 세션 B의 스냅샷)를 먼저 쓰면, purger는 옛 블록(A의 블록)과 새 MVCCID를 짝지어 B를 지목하고 A의 범위로 개수를 셈 -> 한도를 넘은 것으로 보고 B를 중단. `MVCC_ID_PRECEDES` 검사는 MVCCID가 블록과 같은 반복에서 온 값일 때만 막아 줌.
   - 재현(계측 빌드, `vacuum_get_blocking_mvccid`의 비교와 MVCCID 읽기 사이에 8초 지연 주입): U_OPEN이 지연 중 커밋, master가 MVCCID 70(U_LATE)을 저장, P3가 이를 옛 블록(page 186)과 함께 읽음 -> `-1433 ... index 2, U_LATE ... keeps 3 archive(s)`, `-1435 ... U_LATE ... is aborted`. 그 시점 vacuum은 page 4402(아카이브 4)까지 와 있어 U_LATE가 붙잡은 아카이브는 0개.
   - 8d6d83702b의 주석 "a stale value only makes it name no transaction this time"과 커밋 메시지의 근거가 이 경우 성립하지 않음. TLA+ hole-torn 은 `vacuum_first_pageid`(P0)와 keep_from 재읽기(P2) 사이가 벌어진 같은 종류의 경로(21단계)를 따로 찾음.
   - 고칠 방향: master는 블록을 먼저, MVCCID를 나중에 저장하고, purger는 MVCCID를 먼저, 블록을 나중에 읽어 `vacuum_first_pageid`(이미 읽은 값)와 비교(모델 fix-torn 통과). 두 값을 한 mutex로 묶는 것도 같은 효과.

### Non-blocking (should consider)
2. `src/transaction/log_tran_table.c` `logtb_find_tran_of_oldest_mvccid` — 주석 "the other would hold nothing back without it"와 PR Remarks "쓰기 세션만 중단되고 읽기 세션은 남습니다"가 다음 아카이브에서 깨짐. 읽기 세션의 lowest visible MVCCID는 `build_mvcc_info`가 한 번만 정하고 `log_complete`까지 유지하므로, 쓰기 세션이 끝나도 그 MVCCID를 계속 붙잡음 -> 다음 라운드에 읽기 세션도 같은 블록 기준으로 지목·중단. 재현(헤드 CI debug, 리뷰 전용 셸 케이스): U_OPEN(INSERT) 아카이브 3개로 중단, 부하 2라운드 뒤 U_LATE(SELECT) 아카이브 4개로 중단. 동작은 사양("한도를 넘게 붙잡은 트랜잭션은 중단")과 맞으므로 주석과 설명, TC C의 주석을 실제 순서(쓰기 먼저, 읽기는 다음 라운드)로 고치면 됨.
3. `src/transaction/log_tran_table.c` `logtb_abort_tran_holding_archives` — `tdes->trid`, `tdes->client_id` 확인과 `logtb_set_tran_index_interrupt (tran_index)` 사이에 잠금이 없음 -> 그 사이 원래 클라이언트가 나가고 새 클라이언트가 같은 인덱스를 받으면 새 클라이언트의 트랜잭션이 인터럽트됨(접속 종료는 client id 비교로 막힘). 재현(확인과 인터럽트 사이 6초 지연 주입): R4가 trid 230/client 230(U_NEW)에 걸리고 서버 로그에 U_NEW 요청의 `Has been interrupted`. 함수 주석 "nothing is done if another transaction has taken the index"와 다름. 확인과 인터럽트를 `TR_TABLE_CS` 읽기 모드 안에 두면 인덱스 해제(쓰기 모드)와 겹치지 않음(모델 fix-newcomer 통과).

## JIRA -> Engine PR

기준: Acceptance Criteria가 재현 조건에서 성립하고, Implementation 항목이 구현되었는가(design.md 없음).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1 기본 설정에서 알림 외 동작 같음 | CI sql/medium 통과(cbrd_28239는 다른 PR 20회 공통 실패), shell은 paramdump 줄 증가로 bug_bts_5423 NOK(TC 수정 대상) | 충족 |
| AC2 읽기/쓰기 방치 각각 알림 | TC A(-1433), 계측 run wr(쓰기 세션 -1433, 큰 쪽 판정) | 충족 |
| AC3 한도 초과 시 중단, 아카이브가 기준 수준으로 복귀 | TC B/C, 계측 run rd(중단 뒤 아카이브 1개) | 충족 |
| AC4 vacuum이 밀려 있을 뿐이거나 한도 안쪽이면 중단 안 함 | 붙잡은 것 없는 세션 중단 재현 | 부분 (Blocking 1) |
| AC5 중단된 세션만 롤백, 다른 세션 영향 없음 | 새 접속 인터럽트 재현 | 부분 (Non-blocking 3) |
| Impl: 두 하한 개수 계산, 2개부터 알림, LOG_CS 밖 중단, 대상 제외(시스템·vacuum·HA·2PC) | 구현, 모델 C7/C12/C13 통과 | 충족 |
| DoD: 매뉴얼 | PR Remarks에 필요하다고만 기재 | 미충족(엔진 PR 범위 밖) |

판정: Blocking 1 해결 전까지 미충족. 연관 이슈 중 같은 결함을 다루는 것 없음.

## TC PRs

기준: PR Remarks 검증 표와 추가 확인 항목(JIRA test.md 없음)이 TC PR에 있는가, 변경 파일이 맞는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 방치 없음: 아카이브 1개 | TC 없음(부하만 있는 기준선) | 미포함 |
| 읽기 방치: 알림 / 한도 시 중단 | #5450 A, B | 통과 |
| 쓰기 방치: 알림 / 중단·롤백 | #5450 C | 통과(롤백 확인 문항은 아래 참고) |
| 쓰기 뒤 읽기: 쓰기만 중단 | #5450 C 첫 항목 | 일시 상태만 확인(Non-blocking 2) |
| 온라인 변경 | #5450 B | 통과 |
| 실행 중 질의 중단, 롤백 로그 경로만(-1434) | 없음 | 미포함 |

- `shell/_06_issues/_11_2h/bug_bts_5423/cases/bug_bts_5423.answer`에 새 파라미터 줄 누락으로 CI NOK(hornetmj 기존 지적, 미반영).
- C의 "the INSERT is rolled back" 문항은 수정 전 빌드에서도 OK(다른 세션은 커밋 안 된 INSERT를 원래 못 봄): 롤백을 가려내지 못함.
- #4719는 변경 없음: 엔진 PR 머지 때 닫으면 됨.

판정: #5450 수정 필요(answer 1줄, C 롤백 문항).

## TLA+ Verification

TLA+ 검증: 미완 (2026-12-05 사용자 지시로 중단, 기록용 `tools/tla/tla-check` 전체 실행 없음) — `.claude/review/PR-8943/tla/archive-hold/`
- 속성(--only 실행, 최소 경계): C1 vacuum 하한·중단 대상 safety 실패(H2, hole-torn), C3 새 접속 인터럽트 실패(H3, hole-newcomer), C6 중단마다 -1435 실패(H4, hole-worker), C8 "읽기 세션은 남음" 실패(H1, hole-reader); C7 복제·prepared 제외는 H3 창으로만 깨짐(kinds cfg 반례). 후보 수정 fix-newcomer·fix-worker 통과, fix-torn 미완. C0 liveness(live) 위반 없음, C2·C4·C5·C9~C13은 mutant로만 확인(main cfg 미완). IndInv 귀납성: Apalache 미완(CTI 2회 뒤 강화, 마지막 실행 중단). TLAPS 요청 없음
- 결함: H1 런타임 재현(헤드 CI debug, 계측 run wr), H2 지연 주입 재현(run torn), H3 지연 주입 재현(run newc), H4 hornetmj 재현(4808778409)
- mutant: 실행한 9개 모두 위반 검출(nolim, nocid, always1435, noemit, nogate, notie, notie-order, nodedup, base는 liveness) / 미실행 5개(noprec, nokeep, norecheck, nomax, one)
- 경계: N = 2, MaxArv 3~4, MaxId 1~2, MaxCid 2, MaxTr 2~3, L = 0, Lim = 1; cfg마다 경로에 필요한 환경 동작만 켬
- trace validation: 수용 4건(wr, rd, torn, newc), 거부 4건(손상 run) — 계측 빌드 8d6d83702b + 169줄, `libcubrid.so.11.5` 753b4e06...
- 반례: 모델 오류 1건(인덱스 해제와 연결 정리를 한 단계로 둔 것, torn trace R5로 확인 후 분리), interval 모드 중복 알림 1건(C10, 기본 설정에서는 없음, 게시 안 함)
- 최종 `RESULT:` 줄 없음

## Runtime Verification

- CI run 47468331570 (헤드 debug/release 빌드 통과): medium 통과; sql/sql_by_cci는 `cbrd_28239`만 NOK(최근 다른 PR 20개 run에서도 NOK: flake/develop 결함); shell은 `bug_bts_5423`만 NOK(이 PR의 paramdump 줄); `cbrd_28647`은 TC `8744bb2e`로 OK.
- merge-base `7b1239e7b` CI debug(`libcubrid.so` 9682391...), `just ctp shell _40_guava/cbrd_28647`(PR=8943, TC `8744bb2e`): A/B/C NOK(아카이브 56·113개), 6번 롤백 문항만 OK.
- 헤드 CI debug(`f76648d9...`), 리뷰 전용 셸 케이스 `r8943_c`(TC_REF=develop, as-is): Non-blocking 2 재현.
- 계측 빌드(8d6d83702b + TLATRACE 169줄, optdebug, `libcubrid.so.11.5` 753b4e06...), 호스트 서버(포트 1713, `log_max_archives=1`, 한도 40M, 로그 볼륨 20M): run wr(Non-blocking 2), rd(정상 중단), torn(Blocking 1, 지연 8초), newc(Non-blocking 3, 지연 6초).

## Existing Comments

| 코멘트 | 내용 | 상태 |
|---|---|---|
| hornetmj 4808778409 | loaddb 작업 트랜잭션은 중단되지만 -1435 없음 | 작성자 답변 없음. 모델 hole-worker도 같은 경로 |
| greptile 4808550521 | `blocked_*`를 plain 필드로 바꿔 데이터 경쟁 | 작성자 답변 없음(커밋 메시지로만 설명). Blocking 1이 이 스레드의 실제 결과 |
| hornetmj(#5450) | bug_bts_5423.answer 줄 누락 | 미반영 |
