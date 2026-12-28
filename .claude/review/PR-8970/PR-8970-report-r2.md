# PR #8970 코드 리뷰 보고서 (라운드 2)

**PR:** [CUBRID/cubrid#8970](https://github.com/CUBRID/cubrid/pull/8970)
**제목:** [CBRD-28637] Leave a value out of the plan cache key only when its string is long, so a long folded expression no longer keeps the statement from being prepared
**작성자:** soheejung-cs
**HEAD SHA:** `4d1b8c5858` (develop merge-base `173b906e72`) / 라운드 1 `3c37a5287e`, 이번 증분 `679e3775ee`(주석만) + develop merge
**JIRA:** CBRD-28637 (Correct Error, 담당 soheejung) / 연관: CBRD-28426 (Regress), CBRD-28019 (Relates)
**TC PR:** CUBRID/cubrid-testcases#4748 (`tc/pr-8970` `4554a3ecc0`, 이번 증분 `6526807e63` + develop merge) / cubrid-testcases-private-ex#5477 (draft `03c139ba56`, develop 대비 변경 파일 0)
**리뷰 일시:** 2026-12-08
**리뷰 결정:** 엔진 PR #8970 새 게시 없음 (r1 Approve 6234561005 유지) / TC #4748 Approve 6235094673 (2026-12-08, `4554a3ecc0`, 본문만, 읽어 온 본문 = payload) / private-ex#5477 리뷰 없음

> **TL;DR** (Non-blocking): r1 의 두 지적이 모두 반영됐습니다. TC `cbrd_28019` 는 CASE 둘째 갈래를 256바이트 리터럴로 바꿔, 이 PR 이후에도 Case 1·3·5·20·31 이 CBRD-28019 결함(`-10012`)을 잡습니다. 엔진은 주석 두 곳과 PR Remarks 만 바뀌었고 코드는 r1 과 같습니다.

## Summary

- **변경 요약 (증분)**: 엔진 `679e3775ee` 는 `pt_print_value ()` 두 갈래의 주석을 "리터럴의 텍스트는 따옴표를 넣은 꼴, 한계 바로 아래 리터럴은 이제 키에 전체가 찍힘" 으로 고침. TC `6526807e63` 는 `cbrd_28019` 의 CASE 12곳 둘째 갈래를 `'y' x 256` 리터럴로 바꾸고 헤더·Case 1 주석을 맞춤
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

r1 판정과 같습니다(코드 diff 가 r1 과 같음: `git diff 46a1e782fb 3c37a5287e` 와 `git diff 173b906e72 4d1b8c5858` 의 차이는 주석 두 곳 4줄 -> 8줄뿐).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: 갈래 수와 상관없이 같은 결과 | head `4d1b8c5858` debug: `cbrd_28637` OK (세 꼴 모두 -181) | 충족 |
| r1 Non-blocking: 주석 "judged as before", Remarks 비트열 설명 | `679e3775ee` 주석, PR Remarks "254~255바이트 문자열 리터럴과 253~255자리 비트열 리터럴" 로 고침 | 충족 |

- CBRD-28426 (Regress), CBRD-28019 (Relates): r1 과 같음. CBRD-28019 커버리지는 아래 TC 표.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 갈래 셋·둘·하나가 같은 결과 | `cbrd_28637` (#4748): r1 merge-base NOK, r2 head OK | 통과 |
| `cbrd_28019` 답지 유지 | 답지 파일 변경 없음, head debug 에서 결과-답지 차이 0줄 | 통과 |
| `cbrd_28019` 가 CBRD-28019 결함을 계속 잡음 | `85d4b5876a` + #8970 diff 빌드: 새 TC 는 Case 1·3·5·20·31 `Error:-10012`, r1 TC 팁은 그 다섯이 답지와 같음 | 통과 (r1 Finding 1 해소) |

- 12곳의 리터럴은 모두 256바이트(`'y'` 256개). 헤더 주석과 `--` 주석에 `;` 없음. PR 본문의 "리뷰 반영(6526807e6)" 설명이 위 측정과 맞음.
- 판정: #4748 Approve. private-ex#5477 은 변경이 없어 리뷰 없음.

## TLA+ Verification

해당 없음: diff 는 `src/parser/parse_tree_cl.c` 의 `pt_print_value ()` 조건 두 곳(클라이언트 파서 출력, `{sa,cs}`)과 주석뿐이고, 스레드나 트랜잭션이 공유하는 상태를 건드리지 않습니다.

## Runtime Verification

- head: CI debug 슬롯(optdebug) tarball `4d1b8c5858` (`11.5.0.3290-4d1b8c5`, libcubrid `b0b923d6`). `just ctp sql cbrd_28019.sql cbrd_28637.sql`, `PR=8970` -> `tc/pr-8970` `4554a3ecc0`: 2/2 PASSED, `cbrd_28019` 결과-답지 `diff -B` 0줄.
- CBRD-28019 직전 + 이 PR: worktree `85d4b5876a` 에 `git diff 173b906e72 4d1b8c5858 -- src/parser/parse_tree_cl.c` 적용, `just build optdebug` (`11.5.0.2987-85d4b58`, libcubrid `9b404133`).
  - 새 TC (`tc/pr-8970` `4554a3ecc0`): NOK. 어긋난 Case 30개 = 아래 25개 + Case 1·3·5·20·31 (각각 `Error:-10012`, 답지는 0행/결과 행).
  - r1 TC 팁 (`TC_REF=247cc16e3b`): NOK. 어긋난 Case 25개(6~8·10~14·16~19·21~23·25~30·32~35, CBRD-28019 수정이 없는 빌드라 두 런 공통). Case 1·3·5·20·31 은 답지와 같음.
  - 두 런의 답지 파일은 같음(`cmp`). 차이 집합 {1,3,5,20,31} 이 TC 수정의 효과이고, r1 TC 가 같은 빌드에서 이 다섯을 통과하는 것이 PR 코드가 빌드에 들어간 증거.
- CI gha-ci run 47995779280 (head `4d1b8c5858`) 은 리뷰 시점 진행 중, 판정 근거로 쓰지 않음 (P40).
- 증거: `.claude/review/PR-8970/evidence/r2-*` (provenance, `.result`, 케이스별 비교 `r2-percase.txt`).

## Existing Comments

- 엔진 인라인 4836151213: 작성자 답글 4836430999 가 `679e3775e` 주석과 Remarks 수정을 설명. diff 로 확인, 추가 답글 불필요.
- TC 인라인 4836151405: 작성자 답글 4836431200 이 커버리지 확인을 리뷰어 측정에 맡김. 위 Runtime Verification 이 그 확인이며 Approve 본문에 적음.
