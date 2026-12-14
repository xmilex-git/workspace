# PR #9180 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9180](https://github.com/CUBRID/cubrid/pull/9180)
**제목:** [CBRD-28824] Read the predicate columns of a row again from the record its lock returns
**작성자:** soheejung-cs
**HEAD SHA:** `84fb94f089` (r2; develop merge-base `7f707af0ce`. r1 은 `5a88ebf459`)
**JIRA:** CBRD-28824 (Correct Error, Open, 담당 soheejung) / 연관: CBRD-27932 (발견 캠페인, 같은 결함 아님)
**TC PR:** CUBRID/cubrid-testcases#5004 (변경 없음 draft) / CUBRID/cubrid-testcases-private-ex#5751 (`34efb7d4c0`, shell TC 13 판정)
**리뷰 일시:** 2026-12-14 (r1 REQUEST_CHANGES 6327671404, TC COMMENT 6327671607)
**리뷰 결정:** r2 엔진 PR Approve 6328357802, private-ex#5751 Approve 6328358087, testcases#5004 리뷰 없음 (변경 없음)

> **TL;DR** (Non-blocking): r1 의 Blocking(인덱스 조회 경로)이 be2713efa 로 고쳐졌다. 같은 재현(i1 `k` 인덱스, i2 `c1` 인덱스, RR UPDATE)이 새 머리 debug 에서 모두 원래 값으로 나오고, 늘어난 TC 13 판정이 merge-base NOK 3, 인덱스 수정 전 머리 NOK 2, 새 머리 debug/release OK 13 으로 갈린다.

## Summary

- **변경 요약**: 행을 잠그는 힙 스캔과 인덱스 조회의 힙 단계가 락을 얻은 뒤 술어 열을 락이 돌려준 레코드에서 다시 읽는다 (`scan_reread_locked_pred_values ()`).
- **주요 이슈**: 없음 (r1 Finding 1, 2 해소)
- **확인 필요 사항**: 없음

---

## Findings

없음.

r1 항목 처리:
- Finding 1 (인덱스 조회 경로): be2713efa 가 `scan_next_index_lookup_heap ()` 의 락 성공 뒤 같은 helper 를 부른다. diff 는 r1 에서 확인한 한 줄과 같다. 이 함수의 두 호출자 `scan_next_index_scan ()`, `scan_next_index_bitmap ()` 모두 `isidp->scan_pred`/`pred_attrs` 로 데이터 필터를 만들므로 비트맵 힙 스캔의 힙 단계도 같은 호출을 지난다 (develop 병합으로 들어온 CBRD-28805 의 `copy_recdes` 경로 포함, 코드 확인).
- Finding 2 (본문 "INT 열이면 develop 도 맞음"): 본문과 TC DESCRIPTION 에서 지웠다.

## JIRA -> Engine PR

기준: Expected Result 가 JIRA 재현 조건에서 성립, design.md 의 변경 구현, 미정 항목 해소. JIRA 에 첨부(design.md, test.md)는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: FOR UPDATE 가 잠근 행의 값이 최신 버전에서 읽힘 (힙 스캔, JIRA Repro) | 머리에서 `EAB080EB8298EB8BA4`, merge-base 에서 `A40000…` (TC + 프로브 v0) | 충족 |
| 같은 Expected Result, 선택 목록이 `substr`/`nvl`/`case`/`coalesce`/`if`/`trim` 으로 술어 열을 쓰는 경우 | 머리 7/7 맞음, merge-base 6/7 깨짐 (`cast` 만 맞음) | 충족 |
| 같은 Expected Result, 인덱스 조회 경로 (JIRA Additional Information 이 이 호출을 지목) | r2 머리에서 i1, i2 맞음, TC 판정 6-9 OK | 충족 |
| (리뷰에서 찾음) REPEATABLE READ UPDATE 가 깨진 값을 기록 | r2 머리에서 u4 맞음, TC 판정 10-13 OK | 충족 |
| 서버가 내려가지 않음 | 두 경로 모두 값이 맞으므로 assert 조건이 사라짐 | 충족 |
| design.md / 미정 항목 | 첨부 없음 | 해당 없음 |

판정: 충족.

## TC PRs

시나리오: 엔진 PR 검증표의 행 (힙 기다린 행, 기다리지 않은 행, 인덱스 조회, RR UPDATE). JIRA test.md 없음.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 힙 스캔 FOR UPDATE, 기다린 행 / 기다리지 않은 행 | private-ex#5751 판정 1-4 | 충족 |
| 인덱스 조회 (`k` 인덱스, `c0` 데이터 필터) FOR UPDATE | 판정 5 (`;plan detail` 의 `index: i_t1_k`, `sargs:`), 6-9 | 충족 |
| 인덱스 조회 RR `update t2 set c1 = c0` | 판정 10-13 | 충족 |

- 시나리오마다 `lockdb` 의 `X_LOCK`(-w) 과 `Wait_for_row` 로 두 세션이 겹친 것을 확인한 뒤 판정한다. 정리 있음. 본문의 판정(develop NOK 3, 수정 전 NOK 2, PR OK 13)은 로컬 실행과 같다.
- r1 에서 짚은 DESCRIPTION 문장과 깨진 줄바꿈은 고쳐졌다.
- testcases#5004: 변경 없는 draft. 리뷰 대상 아님.

판정: 충족 (Approve).

## TLA+ Verification

해당 없음. diff 는 `locator_lock_and_get_object_with_evaluation ()` 이 돌려준 레코드를 같은 스레드가 한 번 더 디코드하는 호출 하나를 더할 뿐, latch, lock, page fix/unfix 순서, 공유 필드를 바꾸지 않는다 (P39).

## Runtime Verification

r2 (TC `tc/pr-9180` 34efb7d4c0, `just ctp shell _06_issues/_26_2h/cbrd_28824`, PR=9180):
- 새 merge-base `7f707af0ce` CI optdebug (libcubrid `a5bc4ece68e8…`): NOK 3/13 (판정 2, 7, 11).
- r1 머리 `5a88ebf459` CI optdebug (`cd3643d353bc…`, 인덱스 수정 전): NOK 2/13 (판정 7, 11).
- r2 머리 `84fb94f089` CI optdebug (`95eabfdf08d1…`): OK 13/13. CI release (`f7aebc1e1641…`): OK 13/13.
- 두 세션 프로브 (r2 머리 optdebug, CS 모드, UTF-8 DB, 매번 `Wait_for_row` 확인): 힙 v0, 인덱스 i1 (`k` 인덱스), i2 (`c1` 인덱스), RR UPDATE u4 (`c1` 인덱스, `set c0 = c0 || ''`) 모두 `EAB080EB8298EB8BA4`.
- gha-ci run 49258287725 (r2 머리) 는 리뷰 시점에 진행 중이어서 근거로 쓰지 않았다 (P40).

r1 (요약): merge-base `6ec6ac955c` 에서 JIRA 재현과 선택 목록 표현식 변형이 깨지고 r1 머리에서 맞음. r1 머리에서 인덱스 조회 i1, i2 가 깨짐 -> Finding 1. 같은 한 줄을 넣은 로컬 빌드로 수정 확인.

## Existing Comments

| 코멘트 | 내용 | 상태 |
|---|---|---|
| shparkcubrid 리뷰 6327547595 (CHANGES_REQUESTED) + 인라인 4910578790 | 인덱스 조회 경로 미수정, RR UPDATE 깨진 값 기록, 같은 한 줄 수정 제안 | 작성자가 4911005011 로 답하고 be2713efa 로 반영. 해소 |
