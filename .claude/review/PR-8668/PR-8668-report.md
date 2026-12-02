# PR #8668 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8668](https://github.com/CUBRID/cubrid/pull/8668)
**제목:** [CBRD-28138] Replace a reused index scan OID buffer smaller than index_scan_oid_buffer_size now asks, and keep its OID count limit within the buffer
**작성자:** soheejung-cs
**HEAD SHA:** `342186c9ca` (develop merge-base `29729f4506`; latest develop `e3bbe664b5` 와 충돌 없이 merge 됨)
**JIRA:** CBRD-28138 (Correct Error, Confirmed) / 연관: CBRD-28137 (Correct Error, Open, 이 PR 이 함께 수정), CBRD-28212 (Resolved, Duplicate of 28137)
**TC PR:** CUBRID/cubrid-testcases#4365 (`tc/pr-8668` `9f9dbacd1b`, sql 케이스 2개) / CUBRID/cubrid-testcases-private-ex#5061 (draft, 변경 없음)
**리뷰 일시:** 2026-11-24
**리뷰 결정:** 엔진 PR Approve (top-level 본문 1건, 2026-11-24 게시, review 6037217990) / TC #4365 Approve 본문 없음 (review 6037219419) / private-ex #5061 리뷰 없음

> **TL;DR** (Non-blocking): 두 결함(재사용 OID 버퍼의 한도가 용량을 넘음, soft 한도를 넘긴 키 뒤의 키가 용량을 넘겨 저장됨)이 merge-base debug 에서 assert 로 재현되고 head 에서는 release·debug 모두 같은 결과로 통과한다. 막을 결함은 없고, PR 본문의 "기본 파라미터 이상에서는 이 분기에 닿지 않는다" 는 파라미터를 줄인 뒤 큰 재사용 버퍼에서는 틀린 설명이다. TLA+ 는 cfg 별로 모두 기대대로 끝났지만 디렉터리 기록 실행은 사용자 지시로 멈춰 미완이다.

## Summary

- **변경 요약**: `scan_alloc_iscan_oid_buf_list ()` 가 파라미터를 한 번 읽어 모자란 재사용 버퍼를 새로 할당하고 `max_oid_cnt = MIN (oid_count, capacity)` 로 정하며, `btree_range_scan_select_visible_oids ()` 는 soft 한도를 이미 넘긴 채 다음 키를 시작하면 회차를 끝낸다.
- **주요 이슈**: 없음
- **확인 필요 사항**: PR 본문의 "기본 파라미터 이상에서는 닿지 않음" 문장 정정 (Finding 1)

---

## Findings

### Non-blocking (should consider)

1. PR 본문 Implementation 마지막 문장 "기본 파라미터 이상에서는 soft 한도와 용량이 같아 이 분기에 닿지 않습니다" 는 파라미터를 키웠다가 줄인 뒤에는 맞지 않다. 재사용 목록(`scan_Iscan_oid_buf_list`, 서버 전역 OID 버퍼 목록)의 큰 버퍼는 `capacity >= capacity_needed` 라 그대로 쓰이고 한도만 `MIN` 으로 작아지므로, 기본값에서도 soft 한도(8192) < 용량(32768)이 된다. 계측 빌드 실행에서 `256k` -> `default` 순서로 같은 범위를 스캔하면 기본값에서 새 분기가 실제로 탄다: `Key n=14000 mx=8192 d=1` (버퍼 capacity 32768). 코드 주석("or a reused buffer larger than it asks")은 맞게 적혀 있다. 그 결과 develop 은 기본 파라미터에서도 (누군가 파라미터를 줄인 뒤) CBRD-28137 경로에 들어갈 수 있었고, 이 PR 이 그것도 닫는다. 본문을 "기본값 이상으로 새로 할당된 버퍼에서는" 으로 고치고, 이 경로를 JIRA 에 남기는 것을 권한다. TC 는 이 순서(`256k` 뒤 `default` 에서 OID 많은 키)를 돌리지 않는다(`cbrd_28138` 케이스 2 는 키마다 OID 하나라 새 분기에 닿지 않음).

## JIRA -> Engine PR

기준: Expected Result 가 JIRA 재현 조건에서 성립하고, design 의 변경이 구현되었으며, 미정 항목이 해소되었는가. JIRA 에 design.md / test.md 첨부는 없고 Implementation 은 TBD 다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 28138 AC1: 재현이 debug 에서 assert 없이 두 질의 모두 3000 행 합 | `cbrd_28138` 케이스 1 = JIRA 재현. merge-base debug: `scan_manager.c:3159` assert. head debug(CI, 로컬)·release(로컬): 3000 / 4501500 | 충족 |
| 28138 AC2: 파라미터를 줄였다 키웠다 해도 `max_oid_cnt <= capacity` | 할당 함수에서 `MIN (oid_count, capacity)`; 두 호출자(직렬 `scan_open_index_scan ()`, 병렬 워커 `scan_index_alloc_oid_buffer ()`)가 이 값을 씀. TLA+ C1, 계측 실행 4회 `Limit` 모두 `mx <= cap` | 충족 |
| 28137 AC1: 재현이 debug 에서 assert 없이 25000 행 합, release 같은 값 | `cbrd_28137` 케이스 1 = JIRA 재현. merge-base debug: `btree.c:31958` `BTS_SAVE_OID_IN_BUFFER` assert. head debug·release: 25000 / 5212512500 | 충족 |
| 28137 AC2: 파라미터 최솟값부터 기본값까지 같은 결과 | TC 가 `1k`·`16k`·기본값을 돌림. 최솟값 `820B`(OID 122개)는 리뷰에서 head optdebug SA 로 실행: 25000 / 5212512500, assert 없음, 새 분기 1회 | 충족 |
| JIRA Implementation (TBD, 예시 둘) | 예시 1(모자란 버퍼를 버리고 새로 할당)과 2(한도를 용량으로 자름)를 둘 다 적용 | 충족 |

CBRD-28212(키 처리 중 재개 기준점이 NULL 인 채 hard 한도로 멈춘 뒤 vacuum swap 으로 한 행이 빠짐)는 같은 "soft 한도를 넘긴 채 다음 키 시작" 경로에서 생기며, 담당자 코멘트에 이 PR head 로 3회 중 3회 9819(기대값)가 기록돼 있다. 이 리뷰는 그 재현을 다시 돌리지 않았다.

판정: 충족.

## TC PRs

기준: PR 본문과 TC PR 이 말하는 시나리오가 TC 에 있고, 케이스마다 answer 가 맞으며, 헤더 주석에 `;` 가 없는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 28138 이슈 재현(기본값 -> `256k`) | `cbrd_28138.sql` 케이스 1 | 통과 |
| 30만 행 범위 `16k` -> `256k`(직렬, `parallel(4)`) -> 기본값 | `cbrd_28138.sql` 케이스 2; 병렬 질의의 trace 에 `parallel workers` 줄이 나옴(CTP 가 숫자를 가림) | 통과 |
| 28137 이슈 재현(`1k`) | `cbrd_28137.sql` 케이스 1 | 통과 |
| 같은 범위 `16k`·기본값 | 케이스 2 | 통과 |
| 기본값 스캔 뒤 `1k`(재사용 버퍼가 한도보다 큼) | 케이스 3 | 통과 |
| covering index `1k`·기본값 | 케이스 4 | 통과 |

TC 파일: 두 케이스 모두 answer 가 있고 CI(head debug, `tc_sha 9f9dbacd1b`)와 로컬 head release·debug 에서 OK. 헤더 주석에 `;` 없음. 본문의 "수정 전 develop debug 에서 죽음" 은 merge-base debug 실행과 일치(두 케이스 모두 core). private-ex#5061 은 변경이 없는 draft 다.

판정: 승인 가능.

## TLA+ Verification

```
TLA+ 검증: 미완 — .claude/review/PR-8668/tla/oid-buf
- 속성: C1 safety TLC 통과 (CBRD-28138 AC2) / C2 safety TLC 통과 (CBRD-28137 AC1) / C3 safety TLC 통과 (PR TO-BE) /
        C4 liveness TLC 통과 (PR Implementation) / C5 safety TLC 통과 (PR Remarks) / C6 safety TLC 통과 (코드 assert);
        IndInv 귀납성: Apalache 통과 (C1, C2, C3, C5, C6 가 IndInv 의 conjunct); TLAPS 요청 없음
- 결함: 없음
- mutant: 7개 모두 위반 검출 (mb_alloc, mb_btree = merge-base 의 두 결함; no_min, keep_small, count_on_empty, skip_key, no_cap_floor) / 살아남은 mutant: 없음
- 경계: 스캔 1개 x 2회, 키 2개, 키당 overflow 페이지 0..2, 파라미터 {1, 4, 8} OID (main: 462,828 상태);
        scale 스캔 2개 (8,940,210 상태); IndInv 귀납성은 Apalache 로 CInit 상수에서; liveness 는 TLC 경계 안에서만
- trace validation: 수용 1건 (head + TLATRACE optdebug SA, 이벤트 3759개), 거부 3건 (손상 이벤트 1892, 1416, 2857 에서 정지)
- 반례: 없음
```

모든 cfg 가 개별 실행에서 기대대로 끝났다. 판정이 미완인 이유: C6 mutant 를 추가한 뒤 디렉터리 전체 기록 실행(`tools/tla/tla-check`, `RESULT:` 줄)을 사용자 지시로 멈췄다. 마지막 기록 시도는 C6 mutant 가 없어 완전성 검사에 걸렸고, 그 뒤 추가한 `mutant-no-cap-floor` 는 단독 실행에서 위반 검출(17,469 상태), main 은 단독 재실행에서 통과했다.

## Runtime Verification

| 실행 | 빌드 | 테스트케이스 | 결과 |
|---|---|---|---|
| gha-ci run 44737090977 | head `342186c9ca` debug(optdebug)·release 빌드 | `tc/pr-8668` `9f9dbacd1b` | build 2종, sql, sql_by_cci, medium 통과. `cbrd_28137` ok 1046ms, `cbrd_28138` ok 8835ms. shell NOK 1건 `cbrd_27780` 은 다른 PR(#8663, #8630, #8635, #8657)에서도 나는 flake |
| fail-before (로컬 `just ctp sql`, `NO_ABORT_ON_CORE=1`) | merge-base `29729f4506` CI debug tarball | 위 두 케이스 + 리뷰용 trace 케이스 | 3/3 NOK, core 3. `cbrd_28137`: `btree.c:31958` `BTS_SAVE_OID_IN_BUFFER` assert. `cbrd_28138`: `scan_manager.c:3159` `max_oid_cnt <= capacity` assert |
| pass-after (로컬) | head CI release tarball, head CI debug tarball | 같음 | 두 TC 케이스 OK(release·debug). 병렬 trace 케이스 300000 / 14399278, `parallel workers` 줄 |
| 최솟값 | head + TLATRACE optdebug, SA | 리뷰용 SQL(28137 재현, `820B`) | 25000 / 5212512500, covering 25000 / 2200015000, assert 없음 |
| 계측 실행(trace validation) | head + TLATRACE optdebug, SA | 리뷰용 SQL(키 300개 + OID 5000·9000 키, 기본값 -> `1k` -> `256k` -> 기본값) | 네 번 모두 14300 / 23053052150; 이벤트 3759개 |

## Existing Comments

hornetmj Approve(본문 없음), greptile "병합을 막을 결함 없음", Codex 리뷰 실패(사용량 한도). 답이 필요한 코멘트 없음.
