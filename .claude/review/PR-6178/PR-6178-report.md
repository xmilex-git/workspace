# PR #6178 / #5412 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#6178](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/6178), [CUBRID/cubrid-testcases#5412](https://github.com/CUBRID/cubrid-testcases/pull/5412)
**제목:** [CBRD-27041] Revise and extend testcase for cbrd_27041 / [CBRD-28684] Revise sql testcase cbrd_27041
**작성자:** ssihil
**HEAD SHA:** 6178 `8838aa2060` (merge-base `ac7fd4faa8`), 5412 `88b7472069` (merge-base `e70702ee3d`)
**JIRA:** CBRD-27041 (Improve, Test), CBRD-28684 (Correct Error, Resolved) / 연관: CBRD-27590
**TC PR:** 이 두 PR이 TC PR이다. 엔진 PR은 CUBRID/cubrid#7441, CUBRID/cubrid#9011 (머지됨)
**리뷰 일시:** 2026-12-24
**리뷰 결정:** 6178 Approve / 5412 Approve

> **TL;DR** (Non-blocking): 새 검사 6~9는 복사를 끈 엔진에서 모두 실패하고, 틀린 버전을 돌려주는 엔진에서는 검사 7, 8이 실패한다. 다만 6178은 세션 하나를 닫지 못해 매번 60초를 기다린 뒤 `kill -9`로 끝낸다. 한 곳만 고치면 93초가 23초로 줄어든다.

## Summary

- **변경 요약**: 6178은 단일 테이블 스캔, 다른 트랜잭션의 변경, standalone 모드 검사를 더한다. 5412는 Case 13의 주석만 고친다.
- **주요 이슈**: `cbrd_27041.sh:292`의 csql이 fd 3을 물려받는다.
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)
1. `cbrd_27041.sh:292` (6178): RR 세션 csql이 `writer.fifo`의 쓰기 쪽인 fd 3을 물려받는다. `exec 3>&-` 뒤에도 쓰는 세션은 EOF를 받지 못한다. 그래서 `wait_until 60`이 다 지나고 `kill -9`가 불린다. 근거: `exec 3> writer.fifo`(291행) 뒤에 `stdbuf -oL csql ... < rr.fifo > rr.out 2>&1 &`가 온다. 292행에 `3>&-`를 더하면 두 세션 모두 스스로 끝난다.
2. `cbrd_27041.sql:29` (5412): Case 13의 조인은 `_db_serial` 힙이 아니라 `db_serial` 뷰의 결과(파생 테이블)를 바깥 입력으로 읽는다. "db_serial as the outer"라는 이름과 모양이 다르다. 174, 175행이 `_db_serial`을 읽으면 이름과 맞고, 답지는 그대로 통과한다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 단일 테이블 스캔의 fix 횟수 (CS, SA) | 검사 6, 9. 복사를 끈 엔진에서 6186 / 186, 6372 / 334로 NOK | 통과 |
| 다른 트랜잭션의 변경, RR과 RC | 검사 7, 8. 두 변형 엔진에서 모두 NOK | 통과 |
| MVCC 없는 클래스는 복사본을 읽지 않음 | 5412 머리말. 두 질의 모두 asked_cached=1, cached=0 | 통과 |
| TPC-H q12 실행 시간 (A/C 3) | PR 본문이 범위 밖이라고 적음 | 해당 없음 |

- 기존 판정 5개는 그대로 남아 있다. 답지 변경은 없다.
- 판정: 둘 다 승인.

## TLA+ Verification

해당 없음. 두 PR 모두 테스트 파일만 바꾸고 엔진 코드는 바꾸지 않는다.

## Runtime Verification

엔진은 develop `531e34d0c7`의 CI tarball이다. TC ref는 `pull/6178/head`, `pull/5412/head`이다. 모두 `just ctp` 컨테이너 실행이고 함께 돌렸다.

| 실행 | 빌드 | 결과 | 시간(초) |
|---|---|---|---|
| 6178 | release / optdebug | OK x9 / OK x9 | 93 / 98 |
| 6178 + `3>&-` | release / optdebug | OK x9 / OK x9 | 23 / 22 |
| 6178, 페이지 복사를 끈 변형 | optdebug | 검사 1, 5만 OK, 2~4와 6~9 NOK | 98 |
| 6178, 안 보이는 버전을 돌려주는 변형 | optdebug | 검사 7, 8만 NOK | 86 |
| 6178, 표시 파일 없는 변형 빌드 (대조군) | optdebug | OK x9 | 87 |
| 5412 | release / optdebug (`sql`), release (`sql_by_cci`) | 각 2/2 통과 | - |
| 5412, Case 13이 `_db_serial`을 읽는 사본 | release / optdebug (`sql`) | 각 2/2 통과 | - |

- `kill -9`는 6178 그대로인 두 실행의 로그에 있고, `3>&-`를 넣은 두 실행에는 없다.
- 안 보이는 버전을 돌려주는 변형에서 K2의 QN, QP는 6300행이고 QS는 6000행이다.
- 수정 전 실제 빌드(2322)는 보관소에 없어 돌리지 않았다. 작성자의 수치를 다시 재지 않았다.
