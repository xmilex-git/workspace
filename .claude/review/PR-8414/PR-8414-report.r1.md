# PR #8414 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8414](https://github.com/CUBRID/cubrid/pull/8414)
**제목:** [CBRD-27798] Hash a NUMERIC key by its value so that a hash list scan finds equal NUMERIC keys of any scale
**작성자:** soheejung-cs
**HEAD SHA:** `e604c3c69` (develop merge-base `98b892cf4`)
**JIRA:** CBRD-27798 (Correct Error, Confirmed) / 연관: CBRD-27505 (이 PR 이 지우는 CONNECT BY 가드를 넣은 이슈), CBRD-27583 (DOUBLE 해시를 넣은 PR #8213)
**TC PR:** CUBRID/cubrid-testcases#4043 (`tc/pr-8414` `7cf57bdbb`) / cubrid-testcases-private-ex#4750 (빈 draft, 변경 없음)
**리뷰 일시:** 2026-11-17
**리뷰 결정:** 엔진 PR #8414 Comment (TC 수정 후 sql 통과 시 Approve) / TC PR #4043 Request changes / #4750 리뷰 없음. Finding 3 은 게시하지 않음 — 게시 2026-11-17

> **TL;DR** (Blocking): 엔진 코드에서는 결함을 찾지 못했다. 타입 쌍 768개에서 해시를 쓰는 질의와 쓰지 않는 질의의 결과가 같다(merge-base 는 62쌍이 다름). 다만 이 PR 이 CONNECT BY 가드를 지우면서 기존 TC `cbrd_27505` 의 trace 답지 2곳이 바뀌는데 TC PR #4043 이 그 답지를 고치지 않아 gha-ci `test_sql` 이 NOK 다.

## Summary

- **변경 요약**: 해시 리스트 스캔이 부동 NUMERIC 키 쌍을 DOUBLE 대신 정규화한 NUMERIC 으로 해시하고, 해시 조인이 음수 scale 부동 키의 자릿수를 세어 해시하며, CONNECT BY 의 NUMERIC PRIOR 가드를 지운다.
- **주요 이슈**: `sql/_36_guava/cbrd_27505` 답지 미갱신(sql NOK), `cbrd_27798` 의 sql_by_cci NOK
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)
1. `sql/_36_guava/cbrd_27505/cases/cbrd_27505.sql` Case 23 (TC PR #4043 에 없는 파일) — 이 PR 이 `qo_hq_is_inexact_numeric_pair ()` 가드를 지워 `hs_nl`·`hs_nq` 의 CONNECT BY 가 해시 리스트 스캔을 쓴다. 답지는 단일 테이블 플랜을 기대하므로 `show trace` 2곳이 다르고, Case 23 의 제목 `(single table plan)` 도 맞지 않는다. gha-ci run 43186696567 `test_sql` shard 09 NOK, 로컬 optdebug `e604c3c69` + `tc/pr-8414` 에서도 NOK(merge-base 는 OK).
   ```
   -      SCAN (table: dba.hs_nl), (heap time: ?, fetch: ?, ioread: ?, readrows: ?, rows: ?)
   +      SCAN (hash temp(m), build time: ?, time: ?, fetch: ?, ioread: ?, readrows: ?, rows: ?)
   ```

### Non-blocking (should consider)
2. `sql/_13_issues/_26_2h/cases/cbrd_27798.sql` 의 `c5_gby` 질의 — sql_by_cci (CCI 드라이버로 sql 케이스를 돌리는 스위트) 에서 NOK 다(run 43186696567 shard 03). 부동 NUMERIC 인 `k` 를 CCI 가 `-9.007199e+15`, `1.234568e+31` 로 찍어 `.answer` 와 다르다. 같은 날 #8478 의 실행에서 떨어진 20건에는 이 케이스가 없다. `.answer_cci` 를 더하거나 `k` 를 고정 NUMERIC 으로 CAST 해 찍으면 된다.
3. `src/query/query_hash_scan.c` `qdata_hash_scan_key_float_numeric ()` — 키 쌍이 부동 NUMERIC 인지를 행마다, 키마다 `qdata_hash_scan_is_float_numeric_key (build, probe)` 로 다시 계산한다. 이 값은 스캔을 열 때 정해지고 바뀌지 않는다.
4. `src/parser/xasl_generation.c` `pt_hash_key_domain ()` 주석 — `cost a scan over such a pair a tenth more instructions` 는 측정값이라 코드가 바뀌면 틀린 문장이 된다.

## JIRA -> Engine PR

기준: Expected Result 가 재현 조건에서 성립하고, JIRA 코멘트(2026-11-11)의 수정 방향과 성능 기준을 구현했거나 벗어난 이유를 적었는가. JIRA 에 `design.md`·`test.md` 첨부는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: 재현 4개 질의가 `NO_HASH_LIST_SCAN` 판과 같은 1 | `cbrd_27798` Case 1: merge-base NOK, head OK (CI sql, 로컬) | 충족 |
| 방향 1: `pt_hash_key_domain ()` 의 DOUBLE 분기 삭제 | 구현 | 충족 |
| 방향 2: 공통 도메인이 부동인 키만 정규화 해시 | 구현. 768쌍 차이 0 | 충족 |
| 방향 3: `qo_hq_is_inexact_numeric_pair ()` 가드와 TODO 삭제 | 구현. 기존 TC 답지 미갱신 | 부분 (Finding 1) |
| 방향 4: `qdata_hash_scan_value ()`·`mht_get_hash_number ()` 불변 | diff 에 `memory_hash.c` 없음, `qdata_hash_scan_value ()` 무변경 | 충족 |
| 성능: 같은 타입·scale 키는 develop 과 같을 것 | 작성자 +0.10%(해시 조인)·+0.18%(해시 리스트 스캔). 리뷰 측정 +0.13%·+0.02% | 충족 |
| 성능: 섞인 쌍 수치 첨부 | PR 본문에 있음 | 충족 |
| 확인 요청: 해시 조인의 부동 키 | 음수 scale 자릿수 결함을 찾아 고침. merge-base 8쌍 차이 -> head 0 | 충족 |

판정: Finding 1 을 뺀 전 항목 충족. 이 PR 이 CBRD-27505 의 가드를 지우므로 CBRD-27505 TC 가 함께 바뀌어야 한다.

## TC PRs

기준: PR 본문의 검증 항목과 TC PR 의 시나리오가 TC 에 있고, 바뀐 케이스마다 답지가 맞는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 이슈의 네 모양 | #4043 Case 1 | 통과 |
| 1~32자리 값 대 다른 scale·부동·정수 키 | #4043 Case 2 | 통과 |
| 음수 scale 표기의 부동 값 | #4043 Case 3 | 통과 |
| scale 이 다른 NUMERIC 키의 CONNECT BY | #4043 Case 4 | 통과 |
| 해시 조인·GROUP BY | #4043 Case 5 | 통과 (sql_by_cci 는 Finding 2) |
| NUMERIC(38,-5) 와 그 CAST 키 | #4043 Case 6 | 통과 |
| 합쳐 38자리를 넘는 두 고정 NUMERIC | #4043 Case 7 | 통과 |
| NUMERIC PRIOR 쌍이 해시 리스트 스캔을 씀(스펙 변화) | 기존 `cbrd_27505` Case 23 답지가 옛 플랜 | 미통과 (Finding 1) |

`cbrd_27798.sql` 은 135줄, 헤더 주석에 `;` 없음, 답지는 head 에서 일치한다. #4750 은 변경이 없어 따로 볼 것이 없다.
판정: #4043 은 `cbrd_27505` 답지와 Case 23 제목을 고친 뒤 승인 가능.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8414/tla/numeric-hash-key/`
- 속성: C1 equivalence(같은 값은 같은 해시, JIRA Expected Result) TLC 통과 / C2 safety(부동 키 없는 스캔은 정규화 해시를 타지 않음, JIRA 코멘트 4) TLC 통과 / C3 equivalence(해시 조인의 부동 키, PR 본문) TLC 통과 / C4 safety(모든 NUMERIC 쌍이 해시됨, JIRA 코멘트 3) TLC 통과. IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: 없음
- mutant: 9개 모두 위반 검출(merge-base 2, `FIXED_TO_FLOAT_NUMERIC` 없음, 자릿수 세기 없음, 두 고정 scale 절 없음, probe 만 옛 해시, 모든 스캔 정규화, 해시 조인 자릿수 없음, 환경 A2). 살아남은 mutant 없음.
- 경계: 계수 8개, scale -2..2, MaxP 4(40 대신), FixP 3(38 대신); scale 은 계수 12개, scale -3..2, MaxP 5. 키 쌍 하나, 값 하나씩, 부호 제외. Apalache 는 본검사 상수에서.
- trace validation: 수용 3건(해시 리스트 스캔 7개, CONNECT BY, 해시 조인 3개), 거부 4건. `e604c3c69` + TLATRACE, optdebug, `csql -S`.
- 반례: 없음
- `RESULT: OK` (25 cfg, 2026-11-17)

## Runtime Verification

- CI (run 43186696567, head `e604c3c69`, `tc/pr-8414` `7cf57bdbb`): build debug·release 통과, medium 통과, sql NOK 1건(Finding 1), sql_by_cci NOK 21건(다른 PR 과 같은 20건 + Finding 2), shell NOK 3건(`bug_bts_9491`, `cbrd_20149_filter`, `_01_compatible_check_01`: 다른 PR 19개 실행에서도 떨어지는 flake).
- 로컬 `just ctp sql _13_issues/_26_2h _36_guava/cbrd_27505`, `PR=8414`, optdebug CI 타볼: merge-base(`libcubrid.so` `90a94665`) 111 OK / NOK `cbrd_27798`; head(`39e05089`) 111 OK / NOK `cbrd_27505`, core 0.
- 리뷰용 타입 쌍 매트릭스(타입 10개, 해시 리스트 스캔 3형태·2키, 해시 조인, CONNECT BY, GROUP BY; 해시 대 비해시 768쌍, CS 모드): head optdebug 차이 0, head release(`dbfce100`) 차이 0, merge-base optdebug 차이 62(해시 리스트 스캔 54, 해시 조인 8).
- 명령어 수(`perf stat -e instructions:u`, release CI 타볼, `csql -S`, NUMERIC(15,2) 1,048,576행, 3회 중앙값): 같은 타입 해시 리스트 스캔 18,392,330,177 -> 18,396,247,616 (+0.02%), 같은 타입 해시 조인 10,762,026,610 -> 10,775,482,784 (+0.13%), 고정 대 `k + 0` 해시 리스트 스캔 21,893,391,219 -> 20,080,173,459 (-8.3%).

## Existing Comments

| 작성자 | 내용 | 상태 |
|---|---|---|
| shparkcubrid (2026-11-11) | 해시 조인과 같은 방식으로 재구현 요청 5항목 | 작성자가 2026-11-12 재구현 후 답글. 리뷰어 재확인 없음 |
