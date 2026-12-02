# PR #8414 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8414](https://github.com/CUBRID/cubrid/pull/8414)
**제목:** [CBRD-27798] Hash a NUMERIC key by its value so that a hash list scan finds equal NUMERIC keys of any scale
**작성자:** soheejung-cs
**HEAD SHA:** `6929e64d0` (develop merge-base `34d0a757c`; 1차 리뷰 `e604c3c69`)
**JIRA:** CBRD-27798 (Correct Error, Confirmed) / 연관: CBRD-27505 (이 PR 이 지우는 CONNECT BY 가드를 넣은 이슈), CBRD-27583 (DOUBLE 해시를 넣은 PR #8213)
**TC PR:** CUBRID/cubrid-testcases#4043 (`tc/pr-8414` `d9cd48ce9`; 1차 `7cf57bdbb`) / cubrid-testcases-private-ex#4750 (빈 draft, 변경 없음)
**리뷰 일시:** 2026-11-17 (1차 13:25 KST 게시, 2차 재리뷰)
**리뷰 결정:** 1차: 엔진 Comment / #4043 Request changes 게시. 2차: 엔진 #8414 Approve, TC #4043 Approve (로컬 sql·sql_by_cci 근거), #4750 리뷰 없음 — 2차 게시 2026-11-17 review 5939471832, #4043 5939472177

> **TL;DR** (Non-blocking): 1차 리뷰의 지적 3건(`cbrd_27505` 답지, `c5_gby` 의 CCI 출력, 주석의 측정값)이 모두 반영됐다. 엔진 코드는 1차와 같은 패치(range-diff 6개 `=`)에 주석 커밋 하나가 더해졌고, 새 head optdebug 에서 `cbrd_27798`·`cbrd_27505` 가 sql 과 sql_by_cci 모두 OK 다.

## Summary

- **변경 요약**: 1차 이후 엔진은 `da462e8ba`(주석에서 측정값 삭제)와 develop merge(`6929e64d0`), TC 는 `da44ccd34`(`cbrd_27505` Case 23 답지·제목·헤더), `d9cd48ce9`(`c5_gby` 키를 문자열로 출력).
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음 (1차 Findings 처리 결과는 아래 표)

| 1차 # | 내용 | 2차 상태 |
|---|---|---|
| 1 | `cbrd_27505` Case 23 답지 미갱신(sql NOK) | `da44ccd34` 에서 trace 2곳·제목·헤더 갱신. 새 head 로컬 sql OK |
| 2 | `cbrd_27798` `c5_gby` sql_by_cci NOK | `d9cd48ce9` 에서 `cast (cast (k as numeric(38,2)) as varchar) k_str` 로 출력. 새 head 로컬 sql·sql_by_cci OK |
| 3 | 부동 키 여부를 행마다 다시 계산(게시 안 함) | 변경 없음, 게시하지 않기로 한 결정 유지 |
| 4 | 주석의 측정값 | `da462e8ba` 에서 "converting every key value would only add cost" 로 바뀜 |

## JIRA -> Engine PR

기준: Expected Result 가 재현 조건에서 성립하고, JIRA 코멘트(2026-11-11)의 수정 방향과 성능 기준을 구현했거나 벗어난 이유를 적었는가. JIRA 에 `design.md`·`test.md` 첨부는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: 재현 4개 질의가 `NO_HASH_LIST_SCAN` 판과 같은 1 | `cbrd_27798` Case 1: merge-base NOK, head OK (CI sql, 로컬) | 충족 |
| 방향 1: `pt_hash_key_domain ()` 의 DOUBLE 분기 삭제 | 구현 | 충족 |
| 방향 2: 공통 도메인이 부동인 키만 정규화 해시 | 구현. 768쌍 차이 0 | 충족 |
| 방향 3: `qo_hq_is_inexact_numeric_pair ()` 가드와 TODO 삭제 | 구현. 기존 TC 답지 `da44ccd34` 에서 갱신 | 충족 |
| 방향 4: `qdata_hash_scan_value ()`·`mht_get_hash_number ()` 불변 | diff 에 `memory_hash.c` 없음, `qdata_hash_scan_value ()` 무변경 | 충족 |
| 성능: 같은 타입·scale 키는 develop 과 같을 것 | 작성자 +0.10%(해시 조인)·+0.18%(해시 리스트 스캔). 리뷰 측정 +0.13%·+0.02% | 충족 |
| 성능: 섞인 쌍 수치 첨부 | PR 본문에 있음 | 충족 |
| 확인 요청: 해시 조인의 부동 키 | 음수 scale 자릿수 결함을 찾아 고침. merge-base 8쌍 차이 -> head 0 | 충족 |

판정: 전 항목 충족(방향 3 의 기존 TC 답지는 `da44ccd34` 에서 갱신).

## TC PRs

기준: PR 본문의 검증 항목과 TC PR 의 시나리오가 TC 에 있고, 바뀐 케이스마다 답지가 맞는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 이슈의 네 모양 | #4043 Case 1 | 통과 |
| 1~32자리 값 대 다른 scale·부동·정수 키 | #4043 Case 2 | 통과 |
| 음수 scale 표기의 부동 값 | #4043 Case 3 | 통과 |
| scale 이 다른 NUMERIC 키의 CONNECT BY | #4043 Case 4 | 통과 |
| 해시 조인·GROUP BY | #4043 Case 5 (`d9cd48ce9` 로 sql_by_cci 도 OK) | 통과 |
| NUMERIC(38,-5) 와 그 CAST 키 | #4043 Case 6 | 통과 |
| 합쳐 38자리를 넘는 두 고정 NUMERIC | #4043 Case 7 | 통과 |
| NUMERIC PRIOR 쌍이 해시 리스트 스캔을 씀(스펙 변화) | `cbrd_27505` Case 23 `(hash temp)` 답지, `da44ccd34` | 통과 |

`cbrd_27798.sql` 은 135줄, 헤더 주석에 `;` 없음, 답지는 head 에서 일치한다. #4750 은 변경이 없어 따로 볼 것이 없다.
판정: #4043 승인 가능. #4750 은 변경이 없다.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8414/tla/numeric-hash-key/`
- 속성: C1 equivalence(같은 값은 같은 해시, JIRA Expected Result) TLC 통과 / C2 safety(부동 키 없는 스캔은 정규화 해시를 타지 않음, JIRA 코멘트 4) TLC 통과 / C3 equivalence(해시 조인의 부동 키, PR 본문) TLC 통과 / C4 safety(모든 NUMERIC 쌍이 해시됨, JIRA 코멘트 3) TLC 통과. IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: 없음
- mutant: 9개 모두 위반 검출(merge-base 2, `FIXED_TO_FLOAT_NUMERIC` 없음, 자릿수 세기 없음, 두 고정 scale 절 없음, probe 만 옛 해시, 모든 스캔 정규화, 해시 조인 자릿수 없음, 환경 A2). 살아남은 mutant 없음.
- 경계: 계수 8개, scale -2..2, MaxP 4(40 대신), FixP 3(38 대신); scale 은 계수 12개, scale -3..2, MaxP 5. 키 쌍 하나, 값 하나씩, 부호 제외. Apalache 는 본검사 상수에서.
- trace validation: 수용 3건(해시 리스트 스캔 7개, CONNECT BY, 해시 조인 3개), 거부 4건. `e604c3c69` + TLATRACE, optdebug, `csql -S`.
- 반례: 없음
- `RESULT: OK` (25 cfg, 2026-11-17). 2차: 새 head 의 엔진 패치는 1차와 같고(range-diff `=` 6개 + 주석 커밋), merge 로 들어온 develop 변경(CBRD-27993 memoize, CBRD-28031 read-ahead, CBRD-27949·27826 NUMERIC)은 모델이 다루는 함수(`pt_hash_key_domain`, `qdata_hash_scan_*`, `scan_open_list_scan`, `hjoin_fetch_key`, `mht_get_hash_number`)를 바꾸지 않아 모델과 trace 를 그대로 쓴다. 같은 디렉터리 재실행 `RESULT: OK`.

## Runtime Verification

- 2차 로컬 `just ctp sql`·`just ctp sql_by_cci` `_13_issues/_26_2h/cases/cbrd_27798.sql _36_guava/cbrd_27505`, `PR=8414`(`tc/pr-8414` `d9cd48ce9`), head `6929e64d0` CI optdebug 타볼(`libcubrid.so` `785646e9`): sql 2/2 OK, sql_by_cci 2/2 OK, core 0.
- 2차 CI run 44037636106 (head `6929e64d0`, `tc/pr-8414` `3e40054b3` — `d9cd48ce9` 이전): build 통과, 테스트는 리뷰 시점에 실행 중. `3e40054b3` 은 작성자 답글대로 sql_by_cci `c5_gby` 가 아직 다를 수 있다.
- 1차 근거(아래)는 `e604c3c69` 기준.

- CI (run 43186696567, head `e604c3c69`, `tc/pr-8414` `7cf57bdbb`): build debug·release 통과, medium 통과, sql NOK 1건(1차 Finding 1), sql_by_cci NOK 21건(다른 PR 과 같은 20건 + 1차 Finding 2), shell NOK 3건(`bug_bts_9491`, `cbrd_20149_filter`, `_01_compatible_check_01`: 다른 PR 19개 실행에서도 떨어지는 flake).
- 로컬 `just ctp sql _13_issues/_26_2h _36_guava/cbrd_27505`, `PR=8414`, optdebug CI 타볼: merge-base(`libcubrid.so` `90a94665`) 111 OK / NOK `cbrd_27798`; head(`39e05089`) 111 OK / NOK `cbrd_27505`, core 0.
- 리뷰용 타입 쌍 매트릭스(타입 10개, 해시 리스트 스캔 3형태·2키, 해시 조인, CONNECT BY, GROUP BY; 해시 대 비해시 768쌍, CS 모드): head optdebug 차이 0, head release(`dbfce100`) 차이 0, merge-base optdebug 차이 62(해시 리스트 스캔 54, 해시 조인 8).
- 명령어 수(`perf stat -e instructions:u`, release CI 타볼, `csql -S`, NUMERIC(15,2) 1,048,576행, 3회 중앙값): 같은 타입 해시 리스트 스캔 18,392,330,177 -> 18,396,247,616 (+0.02%), 같은 타입 해시 조인 10,762,026,610 -> 10,775,482,784 (+0.13%), 고정 대 `k + 0` 해시 리스트 스캔 21,893,391,219 -> 20,080,173,459 (-8.3%).

## Existing Comments

| 작성자 | 내용 | 상태 |
|---|---|---|
| shparkcubrid (2026-11-11) | 해시 조인과 같은 방식으로 재구현 요청 5항목 | 작성자가 2026-11-12 재구현 후 답글. 리뷰어 재확인 없음 |
| xmilex-git (2026-11-17, 1차) | 주석 NIT, TC 2건 | 작성자 16:17·17:01 KST 답글, 모두 반영 |
