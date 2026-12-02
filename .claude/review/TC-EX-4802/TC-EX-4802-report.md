# cubrid-testcases-private-ex #4802 TC 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#4802](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/4802)
**제목:** [CBRD-26839] Enhancing testcase scenarios for wrong trace output of parallel heap scan
**작성자:** ssihil
**HEAD SHA:** `4786159d6` (base develop, develop 보다 66 커밋 뒤)
**JIRA:** CBRD-26839 (Correct Error, 엔진 PR #7219 머지됨) / 원 TC: #4357 (머지됨)
**리뷰 일시:** 2026-11-18
**리뷰 결정:** Approve, 검사 9 제안 1건 (lookup 괄호는 결함 아님) -- 게시 2026-11-18 review 5951950852

> **TL;DR** (Non-blocking): 검사 6~8 과 `gather:` 패턴 좁히기에서 결함을 찾지 못했다. 최신 develop optdebug 에서 9/9 OK 다. 검사 9 는 검사 3 과 같은 코드 줄을 지나고, 워커가 없는 covered 스캔이 lookup 괄호를 찍는 지금의 불일치를 기대값으로 고정한다.

## Summary

- **변경 요약**: `cbrd_26839` 에 워커가 도는 대조군(검사 6), temp 스캔 text/JSON(검사 7·8), covered 인덱스 스캔(검사 9)을 더하고, `gather:` 를 세 값으로 좁혔다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 검사 9 가 고정하는 lookup 괄호를 결함으로 볼지 (엔진 담당 판단, grill)

---

## Findings

### Non-blocking (should consider)

1. `cbrd_26839.sh:262` 검사 9 -- develop `dump_stats_text()` 의 빈 분기는 covered 여부를 보지 않고 `(lookup time: 0..0, rows: 0..0)` 를 늘 찍는다. 그래서 검사 9 는 검사 3 과 같은 코드 줄을 지나 새로 덮는 경로가 없다. 그리고 같은 스캔의 `SCAN` 줄은 `covered: true` 인데 병렬 줄은 lookup 을 찍는 불일치(본문도 언급)를 기대값으로 고정한다 -> 나중에 빈 분기가 covered 를 반영하면 검사 9 만 NOK 가 된다. lookup 괄호를 선택으로 받거나(`( \(lookup time: 0\.\.0, rows: 0\.\.0\))?`), 결함이면 이슈 키와 `known wrong result` 를 헤더에 적어야 한다 (writing-rules "Answer files").

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 빈 분기 heap / index, text / JSON | 검사 2~5, 원 TC | 통과 |
| 빈 분기 temp (`scan_type_str` 의 세 번째 값) | 검사 7·8: `temp time: 0..0`, `"paralleltemp"` | 통과 |
| `0..0` 이 빈 분기에서 나왔음을 같은 실행 안에서 보임 | 검사 6: `parallel workers: 4`, readrows 최댓값 > 0 | 통과 |
| `gather:` 값이 `unknown` 으로 빠지는 회귀 | 검사 2~9 의 패턴이 세 값만 받음. `m_result_type` 은 생성자에서 받는 값이라 워커 없이도 정해진다 (코드 확인) | 통과 |
| covered 인덱스 스캔 | 검사 9 (Findings 1) | 부분 |

- 본문의 "검사 7·8 은 수정 직후 커밋 `85984d18d` 에서 실패할 것" 이라는 예상은 #4357 을 쓸 때의 측정과 맞다: `85984d18d` optdebug 에서 파생 테이블 13가지 모양 모두 list 스캔이 병렬로 열리지 않았다 (2026-10-08).
- 판정: 승인 가능 (검사 9 는 제안).

## TLA+ Verification

면제: TC 파일만 바뀌었고 엔진 diff 가 없다.

## Runtime Verification

- `TC_REF=4786159d6 BUILD=develop 406d2d87a optdebug (gha-ci archive) just ctp shell _06_issues/_26_2h/cbrd_26839`: **9/9 OK**, 코어 0, 18초 (run `shell-20261118T062655Z-1259727`).
- pre·fix 지점 실행은 PR 본문에도 없고 리뷰에서도 돌리지 않았다 (검사 1~5 의 pre/fix 근거는 #4357).

## Existing Comments

| 작성자 | 내용 | 상태 |
|---|---|---|
| bagus-kim | 검사 7 NOK 메시지에 `reached` 수 포함 | 반영 |
| bagus-kim, kiho-um | APPROVED (kiho-um 은 현재 head `4786159d6`) | - |
