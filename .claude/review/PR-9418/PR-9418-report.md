# PR #9418 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9418](https://github.com/CUBRID/cubrid/pull/9418)
**제목:** [CBRD-29239] Count every holder when a blocked one is granted, and stop walking the holder list for weak locks
**작성자:** soheejung-cs
**HEAD SHA:** `d7f4b8f784d24e312bd2ead60df50afd28c6b9ee` (develop merge-base `e38b91f48`)
**JIRA:** CBRD-29239 (Improve Function/Performance, Open) / 연관: CBRD-29149, CBRD-22391, CBRD-29298
**TC PR:** CUBRID/cubrid-testcases-private-ex#6070 (`tc/pr-9418` `d796c4e41`) / CUBRID/cubrid-testcases#5309 (빈 draft)
**리뷰 일시:** 2026-12-24
**리뷰 결정:** 엔진 PR Approve (제안 1건) / private-ex#6070 Approve / cubrid-testcases#5309 리뷰 없음(변경 없음)

> **TL;DR** (Non-blocking): 시간 초과로 막 깨어난 보유자의 IS 를 빼고 SCH_M 을 주던 결함이 head 에서 사라졌습니다. 같은 순간을 붙잡아 두 빌드에서 돌려 확인했습니다. 없어도 결과가 같은 줄 하나를 빼자는 제안만 남깁니다.

## Summary

- **변경 요약**: 막힌 보유자를 승인할 때 자기를 뺀 모든 보유자의 모드를 보고, 약한 모드(SCH_S·IS·IX)만 있는 자원에서는 목록 훑기를 건너뜁니다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

- `src/transaction/lock_manager.c:5582` — `left_mode = NA_LOCK;` 는 결과를 바꾸지 않습니다. 이 줄과 5611 의 `left_mode == NA_LOCK ||` 를 함께 뺄 수 있습니다.
  ```c
  left_mode = lock_conv (entry_ptr->blocked_mode, entry_ptr->granted_mode);   /* blocked_mode 를 지우기 전의 몫 */
  ...
  else if (left_mode == NA_LOCK || left_mode == res_ptr->total_holders_mode)
  ```
  `left_mode` 는 이 항목이 전체 모드에 보탠 몫입니다. 전체 모드와 같으면 어차피 다시 훑고, 더 약하면 전체 모드를 만든 다른 보유자가 남아 있습니다. 모델에서 그 줄을 빼도(`equal-stays-as-left`) 모든 성질이 성립합니다.

## 문제 판정

**실제 문제.** e38b91f48 optdebug 빌드에서 T1 이 시간 초과로 깨어난 뒤 목록에서 정리되기 전에 T3 을 롤백했습니다. T1 이 IS 를 쥔 채인데 T2 의 `TRUNCATE` 가 SCH_M 을 얻어 4.6초 만에 끝났습니다. T1 의 다음 조회에서 csql 이 assert(`sm_is_index_visible`)로 죽었습니다. release 에서는 작성자와 hornetmj 가 -17 오류를 봤습니다.

## JIRA -> Engine PR

기준: JIRA 의 기대 결과와 Acceptance Criteria 를 그 재현 조건에서 만족하는가.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| IS 와 SCH_M 이 함께 승인되지 않는다 | 같은 순간을 붙잡은 재현에서 T2 가 T1 의 커밋까지 11.2초 대기, T1 조회 정상. 작성자 11,369회 0건 | 충족 |
| debug 회귀에서 비교 assert 가 걸리지 않는다 | run 51269080404 sql·sql_by_cci·medium 통과, shell 실패 2건은 무관 | 충족 |
| PK 1행 SELECT 가 develop 보다 느려지지 않고 훑기가 사라진다 | 세션 1~256 에서 명령어 수 -1.3~+2.9%, 잠금 코드 비중 감소(PR 본문). 얻기·변환은 훑지 않고, 놓기는 같은 모드를 만나면 멈춘다 | 충족 |
| 많은 행을 갱신하고 커밋하는 시간이 같다 | hornetmj 측정: 200,000행 UPDATE +0.05%, COMMIT 은 회차 흔들림 안 | 충족 |
| 훑는 자리 네 곳과 debug 비교(Implementation) | 모두 구현 | 충족 |

판정: 충족. 연관 이슈 세 건은 같은 결함이 아닙니다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 깨어난 대기자가 모드를 쥔 채 남은 동안의 승인 | 그 모드를 빼고 승인 | 그 대기자가 끝날 때까지 대기 | 필요 |
| `LK_ENTRY` 크기 | 136바이트 | 144바이트, `lockdb` 250K -> 257K | 필요(`holder_prev`) |
| 같은 트랜잭션의 보유 항목이 있을 때 대기자 정리 | 트랜잭션 번호로 찾아 보유 항목을 뺀다 | 받은 항목을 뺀다 | 관련 정정, 비용 없음 |
| 약한 모드 자원의 얻기·놓기·변환 | 훑어서 판정 | 훑지 않고 같은 판정 | 티켓의 2번 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| `lockdb` 할당 크기 250K -> 257K (답안 2개, 8줄) | private-ex#6070. 답안 수정 전 run 51056307874 실패, `d796c4e41` 로 돈 run 51269080404 에서 배정되고 실패 목록에 없음 | 통과 |
| IS 와 SCH_M 의 동시 승인 | 두 사건의 시각이 겹쳐야 해서 TC 없음(본문에 명시). 이 리뷰의 재현으로 확인 | 통과 |

판정: 승인. 바뀐 줄은 할당 크기뿐이고 보유자·대기자·모드 줄은 그대로입니다((항목 144 + 자원 120바이트) x 1000 / 1024 = 257K).

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-9418/tla/holder-list`

- 속성: C1 충돌하는 모드를 함께 쥐지 않음(JIRA 1) / C2 놓은 뒤 전체 모드 = 전부 훑은 값(PR) / C3 변환 지름길 = 훑은 답(PR) / C4 `holder_prev` 가 목록과 일치(PR) / C5 맨 앞에서 자는 요청은 정말 충돌한다, 즉 깨우기를 잃지 않음(JIRA Specification) / C6 얻기 지름길이 두 번째 항목을 만들지 않음(PR) / C7 끝난 대기는 자기 항목만 뺀다(코드 주석). 모두 safety, TLC 통과. C1~C5 는 IndInv 귀납성도 TLC 통과. TLAPS 요청 없음.
- 결함: 없음
- mutant: 12개(develop 기록으로 돈 1개 포함) 모두 위반 검출. 고치기 전 동작 `suffix-only` 는 C1 위반. 살아남은 mutant: 없음. `equal-stays-as-left` 는 같은 결과임을 보이는 pass cfg(Non-blocking 제안의 근거).
- 경계: 트랜잭션 3개, 모드 IS·IX·S·SCH_M. scale 은 모드 7개, 트랜잭션 4개. BU 를 넣은 cfg 는 C2~C4 만 본다.
- trace validation: head 기록 4건 수용(동작 9가지 전부), 망가뜨린 기록 3건 거부. develop 기록은 head 모델이 T3 의 롤백에서 거부하고, 고치기 전 모델은 수용하며 C1 위반을 보고. 병렬 구간의 손님 스레드와 시스템 트랜잭션은 기록이 없다.
- 반례: BU 와 IS 가 함께 승인되는 상태(`witness-bu-hidden`)는 merge-base 와 같은 코드라 범위 밖, 실행 재현 없음. 나머지 둘은 모델 오류.

`RESULT: OK` (36 cfg)

## Runtime Verification

- 계측 optdebug 빌드 둘(더한 줄만): head `d7f4b8f78`(libcubrid `d07faea41162`), merge-base `e38b91f48`(`5f74897e741c`). CS 모드, 세션 3개. 깨어난 변환을 정리하기 전에 6초 멈춥니다.
- merge-base: `H=T1:IS(IX 대기), T2:SCH_M` 이 기록됨. head: T3 이 나간 뒤에도 T2 는 `IS(SCH_M 대기)`.
- 세션 4개로 시간 초과·변환·승인·온라인 인덱스를 섞은 실행: 두 빌드 모두 서버 assert 와 코어 없음.
- 기존 증거: CI run 51269080404(head 를 develop f197186 과 합친 빌드). shell 실패 `cbrd_28270` 은 다른 실행 4개에서도 실패하고, `bug_bts_12073` 은 hornetmj 가 develop 실행(51095211871)에서 확인.
