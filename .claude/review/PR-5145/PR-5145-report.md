# PR #5145 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#5145](https://github.com/CUBRID/cubrid-testcases/pull/5145)
**제목:** [CBRD-27509] Extend testcase for parallel GROUP BY with other distributions of the non-NULL operand
**작성자:** ssihil
**HEAD SHA:** `65bb469e3b` (base develop `02e50a8d66`)
**JIRA:** CBRD-27509 (Correct Error, Resolved) / 연관: CBRD-27583 (PR #8213, 도메인 결정을 컴파일로 옮기며 #8058의 코드를 없앰)
**TC PR:** 이 PR (TC만 바꾸는 후속 PR, 엔진 PR #8058 은 2026-10-08 머지)
**리뷰 일시:** 2026-12-16
**리뷰 결정:** TC PR #5145 Approve

> **TL;DR** (Non-blocking): 지적할 것이 없다. 새 case 6, 7 은 각각 따로 돌려도 수정 전 optdebug 빌드에서 `qfile_set_layout` assert로 서버가 멈추고, 최신 develop optdebug/release 와 sql_by_cci 에서는 통과한다.

## Summary

- **변경 요약**: `cbrd_27509` 를 `_13_issues/_26_2h` 로 옮기고, 헤더의 `'?'` 를 빼고, non-NULL 행이 많은 그룹(case 6)과 다른 그룹에 행을 더한 테이블(case 7)을 더함
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## develop 대비 달라지는 것

없음. TC 파일만 바뀐다(엔진 diff 없음). 기존 case 1~5 의 질의와 답지 줄은 그대로다(diff: 답지에 준비 문장 결과 5줄과 case 6, 7 블록만 추가).

## TC PRs

시나리오는 JIRA 본문(Reproduction, Acceptance Criteria, Definition of Done의 "데이터 구성을 달리한 변형 케이스")과 QA 코멘트(헤더 표준)에서 왔다. JIRA `test.md` 첨부는 없다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 이슈 재현 질의, hash 집계 / NO_HASH_AGGREGATE coercion | 기존 case 1, 2 (변경 없음) | 통과 |
| "flag=1 행 수를 여러 단계로 늘려도" | case 6: `tm` grp 0 의 1000행 flag=1, hash/sort, `parallel(0)` 짝 | 통과 |
| "다른 group에 행을 추가했을 때" | case 7: `tg` = `t` + grp 5 200000행, hash/sort, `parallel(0)` 짝 | 통과 |
| A/C: 직렬과 같은 결과 | 모든 병렬 질의에 `parallel(0)` 짝 | 통과 |
| QA 코멘트: 헤더 블록의 `'`, `?` 금지 | 헤더 1~37행에 `;`, `'`, `?` 없음(grep) | 통과 |
| 배치 규칙 (Correct Error -> `_13_issues/_<yy>_<1\|2>h`) | `writing-rules.md` 9행, 2026-12 작성 -> `_26_2h` | 통과 |

- 헤더 주장 확인: `t` 441 pages(`show heap capacity`), test_mode 에서 `parallel_scan_page_threshold` 256 -> 32 (`system_parameter.c` test_mode 분기), case 4 만 `hash: partial`(답지 208행), 나머지 `hash: true`, NO_HASH_AGGREGATE 는 `hash: false`. 모두 맞다.
- `tm` 의 flag=1 1000행은 heap 순서 rownum 100091..199991 으로 주석 "second half" 와 맞다.
- `tg` 의 추가 200000행 중 35909행은 bestspace 재사용으로 `t` 페이지들 사이에 들어간다(rownum <= 200000 인 grp 5 = 55909). 주석 "after them" 은 insert 순서를 말하고 케이스 판정과 무관해 지적하지 않는다.
- 옛 경로 `_36_guava/cbrd_27509` 를 가리키는 파일은 PR head 에 없다(`git grep`).
- 판정: 통과 (Approve).

## TLA+ Verification

해당 없음. TC 파일만 바꾸는 PR 이라 공유 상태나 동작 순서를 바꾸는 엔진 diff 가 없다.

## Runtime Verification

TC ref: PR head `65bb469e3b` 의 `sql/` 을 adhoc 트리로 풀어 `_99_review_adhoc/` 아래에서 `just ctp` (컨테이너) 로 실행.

| 빌드 | 대상 | 결과 |
|---|---|---|
| develop `5ec2446b1c` optdebug (gha-ci run 49765288217) | sql `cbrd_27509` | OK 1/1 |
| develop `5ec2446b1c` release (같은 run) | sql `cbrd_27509` | OK 1/1 |
| develop `5ec2446b1c` optdebug | sql_by_cci `cbrd_27509` | OK (`:OK:17258`) |
| 수정 전 `b53085b45a` optdebug (로컬, 11.5.0.2650, libcubrid `17a4885a`) | 전체 파일 | NOK, case 1 첫 병렬 질의에서 -21019, core 1 |
| 같은 빌드 | 준비문 + case 6 만 | NOK, 첫 병렬 질의 -21019, core 1, `qfile_set_layout` assert |
| 같은 빌드 | 준비문 + case 7 만 | NOK, 첫 병렬 질의 -21019, core 1, `qfile_set_layout` assert |

- 수정 빌드(#8058 merge `8e79ac3dab`)는 돌리지 않았다. 그 코드는 CBRD-27583 이 없앴고, 지키는 대상은 최신 develop 이다.
- `_13_issues/_26_2h` 디렉터리 전체 실행은 작성자 PR 본문의 3478 release 실행을 인용하고 다시 돌리지 않았다.
- 증거: `.git_ignored_dir/scratch/pr5145/evidence/pre-*.result`.
