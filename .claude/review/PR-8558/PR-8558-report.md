# PR #8558 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8558](https://github.com/CUBRID/cubrid/pull/8558)
**제목:** [CBRD-28121] Do not let a heap scan estimated to return few rows drive a parallel nested-loop chain
**작성자:** shparkcubrid
**HEAD SHA:** `92c4c2dce` (develop merge-base `5755e1c95`)
**JIRA:** CBRD-28121 (Correct Error, Develop, CBRD-27474 회귀) / 연관: CBRD-28112 (빈 build 에도 probe 전체를 읽는 hash join, Open, PR 없음)
**TC PR:** CUBRID/cubrid-testcases#4229 (`tc/pr-8558` `27df7ecf5`) / cubrid-testcases-private-ex#4933 (빈 draft)
**리뷰 일시:** 2026-11-20
**리뷰 결정:** 엔진 PR #8558 Approve / TC #4229 Approve (JIRA 시간 미충족은 게시 안 함)

> **TL;DR** (Non-blocking): 새 결함을 찾지 못했다. 추정 256행 미만의 힙 스캔은 병렬 chain 을 구동하지 않고, 바깥 스캔 자신의 할인과 `parallel sscan` 표시는 남는다. JIRA 재현(찾는 키 0건)은 기본키 조회로 바뀌지만, 1M 행 이하에서는 hash join 이 probe 쪽을 다 읽어(CBRD-28112) develop 보다 느리다. HyunukLee 님이 이미 짚었고 작성자가 CBRD-28112 로 넘겼다.

## Summary

- **변경 요약**: `qo_plan_drives_parallel ()` 에 행 수 문턱(`QO_PARALLEL_DRIVE_MIN_ROWS` 256)을 두고, 바깥 힙 스캔 할인을 `parallel_driven` 과 떼어 두며, 직렬 NL 의 병렬 바깥 스캔을 `parallel sscan` 으로 표시한다(+30 -11).
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음(0건 형태의 지연은 기존 리뷰 스레드에서 CBRD-28112 로 합의)

---

## Findings

없음

## JIRA -> Engine PR

기준: JIRA Expected Result 가 재현 조건에서 성립하는가. `design.md`·`test.md` 첨부는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected 계획: t3 를 `pk_t3_b_c` 로 조회 | TC #4229 Q1~Q3 head CI ok. merge-base optdebug 는 Q1~Q3 이 t3 `TABLE SCAN`, Q4 가 `parallel idx-join` 으로 NOK | 충족 |
| Expected 시간: 11.4 수준(1 ms) | PR 본문·HyunukLee 측정: 찾는 키 0건, t3 1M 행에서 develop 9~10 ms -> PR 26 ms(`PARALLEL(0)` 0 ms). 1건 이상이면 2.5배 빠름. 원인은 PR 이 고른 hash join 의 CBRD-28112 | 부분 (기존 코멘트, CBRD-28112) |
| JIRA 제안: 할인은 driving scan 의 행 수가 충분할 때만 | 구현(256행 문턱) | 충족 |

판정: 부분. 연관 CBRD-28112 는 이 PR 이 해결하지 않는다(별도 이슈, JIRA 연결됨).

## TC PRs

기준: PR 본문 검증 표의 시나리오가 TC 에 있는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 3-table, ON / WHERE 전이 / 행 선택 | #4229 Q1~Q3 | 통과 |
| 추정 255행 -> 직렬 NL + `parallel sscan` | #4229 Q4 | 통과 |
| 추정 261행 -> `parallel idx-join` | #4229 Q5 | 통과 |
| 기존 답안 재기준선(`bug_bts_13148`, `cbrd_24874`) | 플랜 라벨만 바뀜 | 통과 |

케이스·답안 짝, 머리 주석(`--`)에 `;` 없음. 판정: 승인 가능.

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8558/tla/parallel-drive/`
- 속성: C1 safety(256행 미만 힙 스캔은 병렬 chain 을 만들지 않음, JIRA·PR) TLC 통과 / C2 safety(병렬로 읽히는 바깥 힙 스캔은 자기 비용 할인 유지, PR Implementation 2) TLC 통과 / C3 equivalence(나머지 NL 은 merge-base 와 같은 결정, PR Remarks) TLC 통과 / C4 safety(덤프가 비용의 할인을 그대로 보여 줌, PR Implementation 3) TLC 통과. IndInv 귀납성: Apalache. TLAPS 요청 없음.
- 결함: 없음
- mutant: 4개 모두 위반 검출(merge-base, 문턱 제거, 바깥 할인을 parallel_driven 에 묶음, `parallel sscan` 표시 제거). 살아남은 mutant 없음.
- 경계: 바깥 힙·인덱스·NL·물질화, 페이지·행 문턱 각 2, 병렬 차수 1·2·4(scale 1·2·3·4·8)와 LIMIT 유무, 바깥 NL 구동 여부.
- trace validation: 수용 1건(`Nl` 45, `Mark` 15: Q4 `rp=1 big=0 drv=0` + `m=scan`, Q5 `rp=1 big=1 drv=1` + `m=block`), 거부 3건. `92c4c2dce` + TLATRACE, optdebug, CS 모드.
- 반례: 없음. 첫 계측이 `Nl` 이벤트를 할인 블록 안에 넣어 일부만 기록한 계측 오류를 고쳐 다시 기록함.
- `RESULT: OK` (13 cfg, 2026-11-20)

## Runtime Verification

- CI (run 44504006926, head `92c4c2dce`): build, sql(`tc/pr-8558` `27df7ecf5`), medium, shell, sql_by_cci 통과.
- fail-before: merge-base `5755e1c95` optdebug CI 타볼, `just ctp sql _36_guava/cbrd_28121`(PR=8558): NOK. Q1~Q3 t3 `TABLE SCAN`, Q4 `parallel idx-join`.
- 시간 측정은 하지 않았다. PR 본문과 HyunukLee 리뷰(release, 5회 중앙값)를 인용한다.
- develop 드리프트: merge-base 이후 `src/optimizer` 커밋 3개(CBRD-26357, CBRD-28089 힌트, CBRD-27998). TC 의 `USE_NL`·`ORDERED` 힌트는 CBRD-28089 이후에도 적용되는 형태다.

## Existing Comments

| # | 코멘트 | 상태 |
|---|---|---|
| 1 | HyunukLee review(11-19): 0건 형태가 1M 이하에서 develop 보다 느림, CBRD-28112 연결 요청 | 작성자 답(본문 Remarks 반영, JIRA 연결), HyunukLee 승인(11-20) |
| 2 | HyunukLee 4625092121: 직렬 NL 의 할인된 바깥 스캔 표시 | 92c4c2dce 반영 |
