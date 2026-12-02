# TC Review: cubrid-testcases #4320 (CBRD-28031)

**PR:** CUBRID/cubrid-testcases#4320 (head `81c821640`)
**제목:** [CBRD-28031] Read the table before sleeping in the isolation TCs where DML waits for a covered index scan
**작성자:** zionyun
**JIRA:** CBRD-28031 (엔진 수정 #8490 = develop `6a1bb273f`, 이미 merge)
**리뷰 일시:** 2026-11-19
**리뷰 결정:** TC #4320 Approve (본문 없음) — 게시 2026-11-19 review 5970899129

> **TL;DR** (Non-blocking): 바꾼 두 질의는 sleep 하는 SELECT 가 표를 `LIMIT` 있는 derived table 로 먼저 다 읽게 해서, CBRD-28031 이후 리프 latch 를 쥔 채 sleep 하던 것을 피한다. 이것은 CBRD-28031 이전에 covering 리스트를 먼저 만들고 페이지를 놓던 순서와 같아서 TC 가 확인하던 것은 줄지 않는다. 결함을 찾지 못했다.

## Summary

- **변경 요약**: `update_select_22` 의 C3 와 `insert_insert_04` 의 C1 이 `(select ... limit 100) x` 를 거친 뒤 행마다 `sleep ()` 한다. 답안은 그대로다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## TC PRs

기준: 두 isolation TC 가 CBRD-28031 이 들어간 develop 에서 결정적으로 OK 이고, TC 의 시나리오(긴 SELECT 도중의 DML·commit, insert-select 의 중복 없음)가 남아 있는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| C3 가 도는 동안 C2 의 UPDATE 가 latch 에서 기다리지 않음 | 리뷰 재현(develop release `2e67e1d94`, 7행, `sleep (1)`): 옛 질의는 C2 UPDATE 가 5.526초, 새 질의는 0.020초. 두 질의 모두 7행 | 충족 |
| derived table 이 바깥 질의와 합쳐지지 않음 | `LIMIT` 이 있는 derived table 은 합치지 않는다(위 재현의 대기 시간 차이) | 충족 |
| 결과 보존 | 표 행이 7개와 4개라 `limit 100` 은 결과를 바꾸지 않음. answer 변경 없음 | 충족 |
| TC 의도 보존 | CBRD-28031 이전 엔진도 covering 리스트를 다 만든 뒤 sleep 했으므로, 실행 중 DML 이 보이지 않는다는 확인의 강도는 그때와 같다 | 충족 |
| `/*+ NO_COVERING_IDX */` 를 쓰지 않은 이유 | ctltool 이 `/* */` 와 `--` 주석을 지운다(PR 본문). 확인하지 않았지만 판정에 영향 없음 | 해당 없음 |

파일 검토: `.ctl` 2개, 질의 한 줄씩. 헤더 주석 변경 없음.
판정: 충족.

## TLA+ Verification

면제: TC 파일만 바꾼다(엔진 diff 없음). 엔진 쪽 동작(CBRD-28031 의 리프 latch 아래 행 처리)은 이미 merge 된 #8490 에서 다뤘다.

## Runtime Verification

- isolation 스위트는 gha-ci 와 `just ctp` 가 돌리지 않는다. 그래서 작성자의 결과를 인용한다: 수정 전 2950 debug `update_select_22` NOK 3/3, `insert_insert_04` NOK 2/3; 수정 후 2950 debug·release 각 10/10 OK, 2930 3/3 OK.
- 리뷰 재현은 `update_select_22` 의 꼴만 CS 로 돌렸다(develop release CI 타볼 `libcubrid.so` `6d379399`, 서버 `cubrid-server-control`, 포트 해제 완료). `insert_insert_04` 는 돌리지 않았다.
