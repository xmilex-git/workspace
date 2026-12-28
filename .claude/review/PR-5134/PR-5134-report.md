# PR #5134 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#5134](https://github.com/CUBRID/cubrid-testcases/pull/5134)
**제목:** [CBRD-26889] Add sql testcase for low NDV index scan
**작성자:** kiho-um
**HEAD SHA:** `fc63bd016925f9b3bbe0e74f4a32aaf874b18ccc` (base develop)
**JIRA:** CBRD-26889 (Correct Error, Resolved, 담당 shpark) / 연관: CBRD-26903 (근본 원인, 별도), CBRD-25276 (페널티 도입), CBRD-28032 (bitmap heap scan)
**TC PR:** 이 PR 자체가 TC PR (엔진 PR CUBRID/cubrid#7262 는 2026-06-15 머지, 커밋 b9450b9) / private-ex 변경 없음
**리뷰 일시:** 2026-12-16
**리뷰 결정:** testcases#5134 Approve (NIT 1건, top-level)

> **TL;DR** (Non-blocking): 새 파일 `cbrd_26889_low_ndv.sql` 은 선두 컬럼 NDV 가 낮아 선택도가 1/NDV 로 부풀려진 경우를 재현하고, 페널티 20 (Case 2) 과 5 (Case 1) 의 plan 을 가른다. develop 075eb7b optdebug/release 와 sql_by_cci 에서 answer 와 일치하고, 수정 전 커밋 ffdfdf7 에서는 Case 1 형태가 sscan, 수정 커밋 b9450b9 에서는 iscan 으로 나온다. 막는 항목은 없고, PR 본문 형식 NIT 1건만 있다.

## Summary

- **변경 요약**: `sql/_36_guava/cbrd_26889/` 에 `cbrd_26889_low_ndv.sql` 과 answer 를 추가한다. 기존 `cbrd_26889.sql` 은 그대로다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. PR 본문 - `sql/AGENTS.md` "The PR" 규칙은 본문 첫머리에 `Engine PR: CUBRID/cubrid#NNNN` 를 두라고 하는데, 본문에 #7262 가 없다. `sql/rules/test-perspectives.md` 는 `/*+ recompile */` 을 쓴 이유를 PR 에 적으라고 하는데, 그 문장도 없다. NIT.

## develop 대비 달라지는 것

없음. 이 PR 은 엔진 코드를 바꾸지 않고, 새 TC 파일 2개 (`.sql` 57줄, `.answer` 113줄) 만 추가한다.

## TC PRs

기준: 시나리오는 JIRA Acceptance Criteria 와 PR 본문의 Case 표에서 가져온다. 각 시나리오는 answer 와 실행 근거로 판정한다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| AC1: 선두 컬럼 NDV 가 낮은 (pkeys[0] >= 3) 선택적 비커버링 질의가 자연 plan 에서 iscan | Case 1 (NDV 5, no histogram, 기본 페널티 5) -> `iscan` on `i_ln_t_k`. develop 075eb7b PASS | 충족 |
| 수정 전 페널티 20 이면 같은 질의가 sscan (fail-before) | Case 2 -> `sscan` (develop). 수정 전 커밋 ffdfdf7 release 에서 Case 1 -> `sscan` (Runtime 참조) | 충족 |
| 대조군: 추정이 정확하면 페널티 20 이어도 iscan | Case 3 (histogram 통계) -> `iscan` | 충족 |
| AC2: 넓은 범위 비커버링은 여전히 sscan | 기존 `cbrd_26889.sql` Case 2 (50% range) | 충족 (기존 TC) |

TC 파일 검토:
- header 블록 주석에 `;`, `'`, `?`, `--` 가 없다. `--@queryplan` 은 정해진 형태이고, evaluate label 은 ASCII `Case N:` 형식이다. 파일은 ASCII 와 LF 로만 되어 있다.
- 끝에서 `cost_heap_fetch_per_oid=default` 로 되돌리고 (`PRM_FOR_CLIENT`, `PRM_USER_CHANGE`) 두 테이블을 지운다.
- `FOR UPDATE` 는 bitmap heap scan 을 끈다. `qo_bitmap_heap_allowed ()` 는 `PT_SELECT_INFO_FOR_UPDATE` 이면 false 를 돌려준다. 같은 일을 하는 hint 나 parameter 는 develop 에 없다. FOR UPDATE 를 빼면 develop 은 `iscan ... (bitmap heap scan)` 을 고른다 (probe).
- 임계값 여유: no histogram 통계에서 `cost_heap_fetch_per_oid` 를 8 로 두면 iscan, 11/14/17 이면 sscan 이다 (develop optdebug, `;plan detail`). 전환점은 8 과 11 사이에 있어서, Case 1 의 5 와 Case 2 의 20 모두 전환점에서 떨어져 있다.
- 위치: 규칙상 Correct Error 이슈의 TC 는 `_13_issues/_26_2h/` 에 둔다. 이 PR 은 같은 이슈의 기존 TC 디렉터리 (#3720, 룰북보다 먼저 머지) 에 `_low_ndv` 파일로 넣었다. 이슈의 TC 가 한 곳에 모이므로 지적하지 않는다.
- 판정: 충족. Approve.

## TLA+ Verification

해당 없음. 이 PR 은 sql TC 파일만 추가하고, 엔진 diff 가 없다.

## Runtime Verification

| 실행 | 빌드 | TC ref | 결과 |
|---|---|---|---|
| `just ctp sql _36_guava/cbrd_26889` | develop 075eb7b CI optdebug (libcubrid sha256 3d336a08...) | pull/5134/head fc63bd01 | PASS 2/2 |
| 같은 실행 | develop 075eb7b CI release (1c65342e...) | 같음 | PASS 2/2 |
| `just ctp sql_by_cci _36_guava/cbrd_26889` | develop 075eb7b CI optdebug | 같음 | PASS 2/2 |
| SA `;plan detail` probe (Case 1 형태, 페널티 5/8/11/14/17/20) | develop 075eb7b CI optdebug | - | 5, 8: iscan / 11 이상: sscan |
| SA probe, 수정 전 (통계 줄 `with fullscan`, Case 1 형태) | ffdfdf7 release 로컬 빌드 (`ISCAN_OID_ACCESS_OVERHEAD 20`, optdebug preset 없음, fe221409...) | - | sscan (sel 0.2, FOR UPDATE 유무 모두) |
| 같은 probe, 수정 후 | b9450b9 release (같은 tree 에서 incremental 빌드, 55e7783f...) | - | iscan on `i_ln_t_k` |

수정 전후 빌드에는 `no histogram` 문법도, `cost_heap_fetch_per_oid` 파라미터도 없다. 그래서 작성자처럼 통계 줄을 `with fullscan` 으로 바꿔 Case 1 형태만 돌렸고, PR 본문의 2248/2251 결과와 같았다. 두 빌드 모두 release 라서 assert 는 돌지 않았다. 이 확인은 plan 선택만 보므로 release 로 충분하다.
