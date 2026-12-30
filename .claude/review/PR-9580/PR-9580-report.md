# PR #9580 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9580](https://github.com/CUBRID/cubrid/pull/9580)
**제목:** [CBRD-29453] Send the plan variants of a query with the reply to its prepare
**작성자:** soheejung-cs
**HEAD SHA:** `589d777490` (develop merge-base `4c736f81cf`, 최신 develop `23f22ad230` 과 글자 충돌 없음)
**JIRA:** CBRD-29453 (Sub-task, Confirmed) / 연관: CBRD-29298 (상위)
**TC PR:** CUBRID/cubrid-testcases#5497 (변경 없음) / CUBRID/cubrid-testcases-private-ex#6281 (`a2d0656c38`)
**리뷰 일시:** 2026-12-30
**리뷰 결정:** 엔진 PR Request changes (6556081288) / TC PR 6281 Approve (6556081439) / TC PR 5497 은 변경이 없어 리뷰 없음

> **TL;DR** (Blocking): 새 연결의 요청은 PR 표대로 9 에서 7 로 줄고 결과도 맞다. 그런데 목록의 XASL_ID 로 바로 가는 길이 base 계획의 LIMIT 표시를 남긴다. 그래서 develop 에서 0번이던 재컴파일이 LIMIT 이 바뀌는 새 연결마다 1번 생기고, 여러 세션이 쓰는 계획이 바뀐다.

## Summary

- **변경 요약**: 서버가 PREPARE 응답에 값별 계획의 목록과 XASL_ID 를 함께 보낸다.
- **주요 이슈**: `db_bind_variant_switch` 가 LIMIT 재검사 표시를 남긴다.
- **확인 필요 사항**: base 를 다시 컴파일하는 순간과 겹치면 목록에 낡은 XASL_ID 가 남는다.

---

## Findings

### Blocking (must fix)
1. `src/query/execute_statement.c:10398`, `src/compat/db_vdb.c` `db_bind_variant_switch` - 아는 XASL_ID 로 바꿀 때 `limit_opt_unchecked`, `limit_opt_flags` 가 PREPARE 한 base 계획의 것으로 남는다. `db_execute_and_keep_statement_local` 이 그 표시로 `pt_recompile_for_limit_optimizations` 를 불러, 맞는 계획도 강제로 다시 컴파일한다.
   - 조건: base 는 `MRO_IS_USED`(LIMIT 10 으로 만듦), 고른 계획은 LIMIT 표시 없음, LIMIT 값이 상한(기본 100)보다 큼.
   - Recompiles 증가: 새 연결 7개에 LIMIT 10, 500 을 번갈아 주면 develop 0 0 0 0 0 0 0, PR 0 1 1 1 1 1 1. JDBC 만으로 생긴다(풀의 PreparedStatement 가 플랜 캐시를 비운 뒤 다시 실행된 다음).
   - csql 한 세션의 EXECUTE 4번: develop 0, PR 은 두 번째 세션부터 2.
   - Blocking 인 이유: 이슈의 완료 조건 "값마다 고르는 계획이 고치기 전과 같다" 와 PR 의 목적(새 연결의 비용 감소)에 어긋나는 회귀다.

### Non-blocking (should consider)
2. `src/query/xasl_cache.c:3499` - base 를 다시 컴파일하는 동안 `bind_dir` 가 NULL 인 순간에 온 계획은 XASL_ID 를 적지 못한다. 낡은 값이 남아 새 연결마다 요청이 3회 대신 7회가 된다. 결과는 맞다.

## 문제 판정

**실제 문제**. develop `23f22ad230` release 에서 새 연결의 PREPARE 와 첫 실행이 9.00회다. 티켓의 표와 같다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 표의 첫 두 줄이 `plan_cache_bind_variants=0` 과 같음 | 새 연결 9.00 -> 7.00. 문장 100개는 내 측정법으로 9.04 -> 7.04 (매 측정이 새 연결 하나에서 두 바퀴) | 충족 |
| 값마다 고르는 계획과 계획의 수가 같음 | LIMIT 이 바뀌면 계획을 다시 만든다 | 부분 (Blocking 1) |
| 밀려난 뒤, DDL 뒤에 오류 없음 | 새 연결 8개 동시, `plandump -d` 와 ALTER 반복: release 2,121회, debug 594회, 틀린 결과 0, 오류 0 | 충족 |

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 새 연결의 첫 실행, 계획이 캐시에 있음 | 요청 9.00 | 7.00 | 예 |
| 첫 실행 때 XASL_ID 가 낡음 | 생기지 않음 | 한 번 실패하고 다시 고름 | 예 |
| 계획이 하나로 정해졌고 값에 추정이 없음 (코드로만 봄) | base 계획 | 정해진 계획 | 아니오, 해 없음 |
| LIMIT 이 상한을 넘는 새 연결 | 재컴파일 0 | 1 (Finding 1) | 아니오 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 새 연결의 요청 수, SELECT 와 UPDATE | `cbrd_29453`: develop debug NOK 6 / OK 6, PR debug OK 12 | 통과 |
| ALTER TABLE 뒤 | 같은 케이스 4번 | 통과 |
| LIMIT 에 맞지 않는 계획 | develop 의 `cbrd_29342` 가 PR debug 에서 통과. Finding 1 의 모양은 없다 | 부분 (고친 뒤 추가 제안) |

## TLA+ Verification

TLA+ 검증: 실패 (코드 cfg 2개) - `tla/variant-id/` (게시 뒤 삭제)
- C1 safety: base 재컴파일이 없으면 통과, 있으면 `NoStaleId` 위반. H1 = Finding 2, 계측한 debug 빌드(`288c265b1c94`)에서 재현.
- C2 safety: 값별 계획이 다시 컴파일될 때 `NoLimitId` 위반. H2 는 재현하지 않아 코멘트에 싣지 않았다. 늦게 적는 쪽이 `WAS_RECOMPILED` 를 보지 않는다. 결과는 맞고 계획만 다를 수 있다. review session judgment (P41).
- C3 safety: 통과.
- 후보 수정(`bind_dir` 가 없으면 다시 찾기, `WAS_RECOMPILED` 이면 적지 않기): TLC 통과(660,795 상태), IndInv 귀납성 Apalache 통과. TLAPS 요청 없음.
- mutant 3개 모두 위반 검출. 경계: 넣는 세션 2, 계획 3, base 3(전 상태). scale 3/5/4: 40초 무작위 시뮬레이션, 115,101 trace.
- trace validation: 수용 1건, 거부 1건. 한 값별 계획의 사건만 추렸다.
- `RESULT: FAILED (2)`: 위 두 코드 cfg.

## Runtime Verification

- 빌드: head 를 develop `23f22ad230` 에 합친 로컬 병합. release `2cac5bb39e24`, optdebug `d0932d75a85e`. develop 은 CI tarball, release `1a05c33f1ea9`.
- 수정안 release `8e296300101d`: Finding 1 의 두 경로 모두 재컴파일 0, 새 연결 7.00.
- 메모리 검사(optdebug, `use_system_malloc=yes MALLOC_CHECK_=3 MALLOC_PERTURB_=165`): 오류 0, 서버 pid 그대로.
- shell, PR debug: `cbrd_29453`, `cbrd_27740`, `cbrd_28654`, `cbrd_28902`, `cbrd_28903`, `cbrd_29342` 통과. `cbrd_27490` 은 TC 브랜치의 옛 판이 1개 실패하고(#9473 이 기대값을 바꾼 항목), develop 의 최신 판은 통과한다. 수정안 release 에서 `cbrd_29453`, `cbrd_29342`, `cbrd_27490` 통과.
- CI run 52522887421: shell 의 `cbrd_28971` 1개만 실패. 다른 run 23개에서도 실패하므로 이 PR 탓으로 보지 않는다.
- H2, 셸 release 실행, 성능 시간은 확인하지 않았다.

## 범위 밖으로 둔 것

- PREPARE 형식이 바뀌어 빌드가 다른 CAS 와 서버는 맞지 않는다. 작성자가 본문에 백포트하지 않는다고 적었다. JDBC, CCI 는 CAS 하고만 통신한다.
- PR 7837 과는 `network_interface_cl.c`, `network_interface_sr.cpp` 가 충돌한다. `server_stream.bind_dir = stream->bind_dir` 는 충돌 없이 합쳐진다.
