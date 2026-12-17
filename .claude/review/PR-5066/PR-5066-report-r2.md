# PR #5066 코드 리뷰 보고서 (2차, 증분)

**PR:** [CUBRID/cubrid-testcases#5066](https://github.com/CUBRID/cubrid-testcases/pull/5066)
**제목:** [CBRD-27485] Extend sql testcase for [NOT] EXISTS on a partitioned inner when an outer row matches no partition
**작성자:** ssihil
**HEAD SHA:** `c408cebacdfe4c94cc26e189c52b60b5c5a328ca` (1차 `d55ca40218` 위 커밋 1개 "xmilex-git's review")
**JIRA:** CBRD-27485 / 엔진 PR CUBRID/cubrid#8011 머지 완료
**리뷰 일시:** 2026-12-16
**리뷰 결정:** TC PR #5066 Approve (새 head에서 다시). 인라인 없음. 1차 보고서: `PR-5066-report.md`.

> **TL;DR** (Non-blocking): 1차 제안(greptile 스레드 4922457930)대로 Case 9 언네스트와 Case 10 파티션 프루닝을 trace 질의로 답지에 남겼다. 최신 develop `2da3f51ce3`의 optdebug·release `sql`, optdebug `sql_by_cci`에서 통과한다. 새 지적 없음.

## Summary

- **변경 요약**: Case 9, 10 끝에 `count(*)` 형태 recompile 질의 + `show trace`를 하나씩 더하고, 헤더와 `evaluate` 라벨에 trace로 보는 내용을 적음
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

1차와 같음(엔진 PR 머지 완료, 이번 커밋은 TC 두 파일만 바꿈). 1차 표 4행 모두 충족.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| IN 언네스트 (1차 Finding 1) | Case 9 trace: `NESTED LOOPS (semi join)`, `semi join [dba.part_gap] s on o.k=s.k` | 충족 |
| 상수 프루닝 (1차 Finding 1) | Case 10 trace: `PARTITION` 줄이 `__pm`, `__ph` 둘. 같은 조인을 조건 없이 도는 Case 6은 `__pl`까지 셋(답지 192~194행) | 충족 |
| 1차 나머지 시나리오 | 1차 표와 같음 | 충족 |

- 새 `count(*)` 값은 위의 행별 결과 합과 맞다: Case 9 16667+16666=33333, Case 10 NOT EXISTS 2+16666+16667=33335.
- 헤더(1~43행)에 `;`, `'`, `?`, `--` 없음. 새 `--` 줄 두 개는 질의 밖 주석이고 CTP가 문장으로 잡지 않는다.
- 새 trace 블록의 `parallel workers`, `MEMOIZE ... enabled: true` 줄은 머지된 Case 5, 6, 11과 같은 모양이다.
- `set trace on`/`off`가 새 질의마다 짝을 이룬다.

판정: Approve.

## TLA+ Verification

해당 없음: TC 저장소의 `.sql`/`.answer` 두 파일만 바꾸며 엔진 코드 변경이 없다.

## Runtime Verification

| 실행 | 빌드 | 테스트케이스 ref | 결과 |
|---|---|---|---|
| `just ctp sql _36_guava/cbrd_27485` (`EXCLUDE=''`) | develop `2da3f51ce3` optdebug CI 타르볼 (11.5.0.3492, `libcubrid.so` sha256 `87f33b3f...`) | `c408cebacd` | PASS 1/1, core 0 (`sql-20261216T015159Z-1973095`) |
| 같음 | develop `2da3f51ce3` release CI 타르볼 (`libcubrid.so` sha256 `51f2f7d7...`) | `c408cebacd` | PASS 1/1, core 0 (`sql-20261216T015159Z-1973096`) |
| `just ctp sql_by_cci _36_guava/cbrd_27485` | develop `2da3f51ce3` optdebug | `c408cebacd` | `:OK:` 1/1 (`sql_by_cci-20261216T015359Z-1983943`) |

- develop이 1차 `3ba0ee2234` 이후 움직여 최신 develop으로 다시 돌렸다(P1). 결과 요약은 `.claude/review/PR-5066/evidence/r2-ctp-summary.txt` (run 디렉터리는 리뷰 뒤 정리).
- 작성자 검증(11.5.0.3478-b6b1a0b release `sql`/`sql_by_cci`, debug `sql`)과 결과가 같다.

## Existing Comments

| 작성자 | 위치 | 내용 | 처리 |
|---|---|---|---|
| ssihil | 4939594579 (4922457930 답글) | 제안 반영, 3478 빌드 통과 | 반영 확인, Approve 본문에서 답 |
