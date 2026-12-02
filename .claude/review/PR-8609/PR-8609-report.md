# PR #8609 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8609](https://github.com/CUBRID/cubrid/pull/8609)
**제목:** [CBRD-28029] Fix the non-crash defects SQLancer found: wrong results, needless errors and debug assertions
**작성자:** soheejung-cs
**HEAD SHA:** `9be024bb5` (develop merge-base `2e67e1d94`)
**JIRA:** CBRD-28029 (SQLancer 비코어 결함 묶음) / 연관: CBRD-27932, CBRD-27904, CBRD-27778; 선행 PR #8590(CBRD-28027)·#8489(CBRD-28019)·#8517(CBRD-28076)·#8581(CBRD-28127), 모두 OPEN
**TC PR:** CUBRID/cubrid-testcases `tc/pr-8609` (`3eeae1c34`) / cubrid-testcases-private-ex#4988 (`eb6948d6e`)
**리뷰 일시:** 2026-11-19
**리뷰 결정:** 엔진 PR #8609 Approve (본문: shell 답안 16개 정렬 요청; Questions 1·2 는 게시하지 않음) / TC 리뷰 없음 — 게시 2026-11-19 review 5970897995

> **TL;DR** (작성자 확인 필요): 엔진 변경에서 새 결함을 찾지 못했다. PR 표의 18번(DML 계획 키에 키 파라미터를 붙임)이 의도한 부수 변화로 shell 16개의 답안(`sql hash text`, SQL_ID, sha1)을 바꾸는데, private-ex #4988 은 그 답안을 맞추지 않아 CI `test_shell` 이 16 NOK 다. 1번은 #8590 이 먼저 들어가야 맞고, 이 PR 만 있으면 다른 오답(3행, develop 1행, 맞는 답 2행)이 된다.

## Summary

- **변경 요약**: 술어 접기·외부 조인 축소·인덱스 정렬 생략·LIKE 재작성·계획 캐시 키 등 15개 파일에서 SQLancer 결함 25항목을 고치고, 외부 조인 축소에 3치 논리 판정 `qo_expr_rejects_null ()` 을 더한다(`query_rewrite_term.c` +901).
- **주요 이슈**: shell 답안 16개 미정렬(TC PRs 절).
- **확인 필요 사항**: 선행 PR 머지 순서(Questions 1), DML 키 파라미터 범위(Questions 2).

---

## Findings

### Questions for the author

1. 1번 수정은 #8590 을 전제로 한다. 이 PR 만 있는 head(`9be024bb5`, optdebug SA)에서 `select count(*) from i1 where (a = null or a = 1) is null` (행 1, 2, NULL)은 3행이고 develop release 는 1행, 맞는 답은 2행이다. `a = 1` 행처럼 술어가 참인 행까지 나오므로 develop 보다 나빠지는 꼴이 생긴다. PR 본문의 "네 PR 뒤에 머지" 를 머지 게이트로 묶을지 확인이 필요하다.
2. 18번 부수 변화: CI 설정(`193="en_US";194="en_US";249="Asia/Seoul"`)에서 모든 INSERT·REPLACE·DELETE 의 `sql hash text` 에 키 파라미터가 붙는다. `timezone` 을 conf 에 둔 사이트는 업그레이드 뒤 DML 전부의 SQL_ID 가 바뀐다. DML 컴파일에 영향을 주는 파라미터(`no_backslash_escapes`, `intl_date_lang` 등)만 붙이는 방법을 검토했는지 묻는다. PR 본문과 JIRA Specification Changes 에는 적혀 있다.

## JIRA -> Engine PR

기준: JIRA Acceptance Criteria(1~4번 재현 답, 5~15번 각 블록의 맞는 답, release·debug·SA·CS 같은 결과)와 JIRA 코멘트 3건이 head 에서 성립하는가. `design.md`·`test.md` 첨부는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 1~15번 재현과 대조 (3·7번 제외) | PR TC 15개(`cbrd_28029_01`~`_27`)와 답안을 맞춘 TC: head optdebug 244/244 OK, merge-base optdebug 27 NOK | 충족 |
| 1번 단독 | #8590 없이 head 3행(맞는 답 2) | 부분 (Questions 1) |
| 3·17번 | CBRD-27483 로 넘김(revert `105fe2f15`), 7번은 #8489 | 해당 없음 |
| 코멘트: 준비문 `not (g between ? and ?)` BIGINT | head 3, develop release 1 (맞는 답 3) | 충족 |
| 코멘트: `NULLIF (o.x, i.a)` 외부 조인 축소 | head 2·2, develop release 0·0 | 충족 |
| 코멘트: OR 안에서만 NULL 열을 읽는 상관 스칼라 부질의 | head LEFT·RIGHT 2·2, develop release 0·0 | 충족 |

판정: 부분(1번은 선행 PR 의존). CBRD-28205·28223·28225·28243·28156 은 inward 연관으로 이 PR 이 닫는다는 기록이 없다.

## TC PRs

기준: JIRA 항목과 PR 표의 시나리오가 TC 에 있고, merge-base 에서 NOK, head 에서 OK 이며, CI 가 통과하는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 1~25번 sql 재현 | `tc/pr-8609` 의 `cbrd_28029_*` 15개 | 충족 |
| 의도한 변화로 바뀐 기존 sql 답안 | `3eeae1c34`: `cbrd_24843_4`, `cbrd_26265`, `cbrd_27361_string_leaves`, `like_rewrite`, `_t4_01`·`_02`·`_03`·`_14`, `date_format`, `trac_344_02`(cci) | 충족 |
| 바인드 LIKE(`oracle_style_empty_string`), binary LIKE(`ignore_trailing_space`) | #4988 `cbrd_28029.sh` | 충족 |
| 18번이 바꾼 shell 답안 | 맞춘 것 없음, CI 16 NOK | 미충족 |

shell 16 NOK(`cbrd_20149_*` 6개, `bug_bts_8511`·`8662`·`20303`·`11351`·`5744`·`8377`, `cbrd_20510`, `cbrd_24501_cubrid`, `_03_eventlog_tempvolume`, `issue_11202_temp_volume_create`)는 같은 gha-ci 서버의 다른 실행 28개 어디에서도 실패하지 않았다. shard 06 의 diff 는 `sql hash text` 끝의 `?193=...;249="Asia/Seoul";`, 그에 따른 SQL_ID·sha1·캐시 항목 순서뿐이다(그 shard 에서 250줄).
판정: TC 보강 필요(shell 답안 16개).

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8609/tla/null-eval/`
- 속성: C1 safety(`qo_expr_rejects_null` 이 NULL 거부라고 한 항은 NULL 로 채운 행에서 참이 아님, PR 표 5·6) TLC 통과 / C2 completeness(NULL 비교, NULL 의 NOT IN, 원소가 모두 또는 하나 NULL 인 행 값은 계속 거부, 리뷰 대응 30281506c) TLC 통과. IndInv 귀납성: TLC(재귀 레코드라 Apalache 미적용). TLAPS 요청 없음.
- 결함: 없음.
- mutant: 6개 모두 위반 검출(develop 의 NULLIF·IS FALSE·NOT BETWEEN 판정, 행 `<>` 누락, 빈 부질의 NOT IN, 모두 NULL 인 행 규칙 누락). 살아남은 mutant 없음.
- 경계: 대상 열·다른 열 둘·상수·NULL, CAST·`+`·NULLIF·COALESCE·CASE, 비교·IS·[NOT] BETWEEN·[NOT] IN·빈 부질의·2원소 행 값, NOT·IS 6종·AND/OR/XOR 2단; scale 128,864항.
- trace validation: 수용 2건(PR TC 5개의 호출 121개 중 문법 안 57개, 연산자 모음 15개 중 13개), 거부 3건. `9be024bb5` + TLATRACE, optdebug, SA.
- 범위: 1·2·4·8~25번의 나머지(상수 접기, LIKE, 캐시 키, merge join, 문자열 숫자 변환)는 모델 밖이며 TC 와 리뷰 실행으로 확인했다.
- `RESULT: OK` (17 cfg, 2026-11-19)

## Runtime Verification

- CI (run 44454817963, head `9be024bb5`): build debug·release, medium 통과. sql 5 NOK·sql_by_cci 7 NOK 는 옛 TC `04271a50` 기준이고, 작성자가 `3eeae1c34` 에서 답안을 맞췄다. shell 16 NOK 는 `eb6948d6e` 기준이며 위 TC PRs 절의 원인이다.
- 리뷰 CTP(`just ctp sql`, `PR=8609`, `tc/pr-8609` `3eeae1c34`, PR TC 와 답안 정렬 TC 6경로 244개, CI 타볼): head optdebug(`libcubrid.so` `ea43c1e1`) 244/244 PASSED; merge-base optdebug(`ee3d490b`) 27 NOK: PR TC 15개, 답안을 바꾼 기존 TC 9개, 그리고 같은 shard 에서 core 1개(`core.transaction`) 뒤 `-581`(갱신 금지 상태)로 실패한 `cbrd_28030`·`_28044`·`_28049`. head 는 core 0. CI sql NOK 5개는 모두 이 244개 안에서 head OK. sql_by_cci 의 `cbrd_28029_15`·`trac_344_02` 는 CCI 로 다시 돌리지 않았다.
- 리뷰 smoke(SA, CI 타볼 head optdebug, develop release `6d379399`): JIRA 코멘트 3건과 1번 단독(위 표). 함수 60개에 NULL 첫 인자를 준 조사에서 59개가 NULL, `NVL` 만 아니며 `NVL` 은 ANY 목록에 있다(`qo_null_eval_expr` 기본 갈래의 가정 확인).
- trace 기록 run: 위 TLA+ 항목의 계측 빌드(`libcubridsa.so` `0b76c2a4`, `libcubridcs.so` `a9edcc70`).

## Existing Comments

리뷰 스레드 9건(shparkcubrid 3, greptile 1, 작성자 자기 리뷰 4 + 답)은 모두 커밋으로 답이 달렸다. shparkcubrid 의 CHANGES_REQUESTED 는 아직 걷히지 않았다.
