# cubrid-testcases-private-ex #4844 TC 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#4844](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/4844)
**제목:** [CBRD-26863] Add shell testcase for Fix parallel index scan overflow-chain deadlock vs concurrent DML/DDL
**작성자:** ssihil
**HEAD SHA:** `0bd26b5c2` (base develop, develop 보다 48 커밋 뒤)
**JIRA:** CBRD-26863 (Correct Error, 엔진 PR #7239 머지됨, `d979d1bef`)
**리뷰 일시:** 2026-11-18
**리뷰 결정:** Comment, 지적 1~4 제안 + NIT 1건 -- 게시 2026-11-18 review 5951950471

> **TL;DR** (Non-blocking): TC 는 이슈의 Expected Result 1(hang 없음)과 재현 절차의 DML·DROP INDEX·TRUNCATE 변형을 모두 돌리고, 최신 develop optdebug 에서 5/5 OK 였다. 고칠 것은 위치(`_26_1h` -> `_26_2h`)와 2G 데이터 볼륨 두 가지이고, 나머지는 룰북 형식 제안이다.

## Summary

- **변경 요약**: 1,500,000행(키당 7,500행, 모든 키에 overflow 체인) 위에서 병렬 index 스캔 reader 4개와 DML / DROP·CREATE INDEX / TRUNCATE+재적재 writer 를 동시에 돌리고, 세션마다 600초 상한, 값 75,000, 서버 응답, 코어를 판정하는 shell TC 를 새로 추가.
- **주요 이슈**: 위치가 TC 를 쓴 반기와 다름, 데이터 볼륨 2G 를 미리 잡음
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. `shell/_06_issues/_26_1h/cbrd_26863/` -- TC 를 2026-11-11 에 썼는데 상반기 디렉터리에 있다. 룰북(writing-rules "Place and files")은 Correct Error TC 를 "TC 를 쓰는 날의 반기" 디렉터리에 두라고 하고, 이슈 날짜로 고르지 말라고 한다 -> `_26_2h/cbrd_26863/` 로 옮겨야 한다.
2. `cbrd_26863.sh:332` `cubrid_createdb -r ${db} --db-volume-size=2G` (로그는 기본 512M) -- 룰북(Environment)은 큰 크기 자체를 시험하는 TC 가 아니면 `--db-volume-size=20M --log-volume-size=20M` 을 쓰라고 한다. 같은 적재를 20M/20M 으로 만든 DB 는 자동 확장되어 698MB 에서 적재와 질의 40회를 마쳤다(probe, 아래). CI pod 는 DB 를 tmpfs 에 둔다.
3. `cbrd_26863.sh:165-177` `wait_pids` 가 `sleep 1` 을 세는 루프로 상태를 기다리고 sleep 에 사유 주석이 없다. 룰북(Waiting and processes)은 상태 대기를 `wait_until <초> eval '...'` 로 쓰라고 한다 (CTP init.sh 에 있음).
4. `cbrd_26863.sh:255` `judge_load` -- 판정이 reader 와 writer 의 실행 구간이 겹쳤는지를 보지 않는다. test-perspectives "Prove in a verdict that the two operations of a concurrency TC overlapped" -> 예: 먼저 끝난 쪽이 끝날 때 다른 쪽의 출력(값 수 또는 `rows affected` 수)이 0 보다 크고 전체보다 작은지 확인.
5. NIT `cbrd_26863.sh:2` 빈 줄 -- DESCRIPTION 블록이 3행에서 시작한다 (룰북 Script: 2행).

## TC PRs

| 시나리오 (JIRA Expected Result / 재현 절차) | 근거 | 판정 |
|---|---|---|
| ER1 동시 부하에서 hang 없이 완료 | 시나리오 2·3·4: 600초 상한, 서버 응답 확인, 이후 skipped NOK | 통과 |
| ER2 병렬 = 직렬 (overflow 중복키) | 시나리오 1 (75,000 = no_parallel_scan), 동시 쓰기 없는 경우는 cubrid-testcases#3686 | 통과 |
| writer: INSERT/DELETE + vacuum | 시나리오 2 | 통과 |
| writer 변형: DROP INDEX | 시나리오 3 (DROP/CREATE 4회) | 통과 |
| writer 변형: TRUNCATE | 시나리오 4 (TRUNCATE + 재적재 1회) | 통과 |
| 버그 경로 도달 (helper 가 overflow 체인을 나눠 읽음) | 시나리오 1: 워커 rows 에 7,500 의 배수가 아닌 값. develop optdebug 40/40 성립 (probe) | 통과 |
| fail-before | 작성자 표: 수정 전 release 5회 모두 시나리오 2 hang, debug 는 `try_publish` assert | 통과 (작성자 근거) |

- 헤더 주석: shell 이라 `;` 규칙 해당 없음. 검사 수 5 = `Scenarios` 5 줄.
- 판정: 1·2 수정 후 승인.

## TLA+ Verification

면제: TC 파일만 바뀌었고 엔진 diff 가 없다.

## Runtime Verification

- `TC_REF=0bd26b5c2 BUILD=develop 406d2d87a optdebug (gha-ci archive) just ctp shell _06_issues/_26_1h/cbrd_26863`: **5/5 OK**, 코어 0, 191초 (run `shell-20261118T062655Z-1259730`, 호스트 load 62/32 코어).
- 리뷰 전용 probe (커밋 안 함, run `shell-20261118T063013Z-1293686`): 같은 데이터를 `--db-volume-size=20M --log-volume-size=20M` 로 적재 -> 오류 0, DB 698MB, overflow 2,400페이지. 시나리오 1 질의 40회 -> 40회 모두 `parallel workers: 4`, 값 75,000, 워커 rows 에 7,500 의 배수가 아닌 값 (예: `678..56737`, `16100..23859`).
- fail-before(`71387b9`)는 작성자 표를 인용하고 다시 돌리지 않았다.

## Existing Comments

| 작성자 | 내용 | 상태 |
|---|---|---|
| bagus-kim | 주석의 임계값 256 vs 32 | 반영 (두 검사를 나눠 기술) |
| bagus-kim | 조기 종료 경로 본문 기술 | 반영 |
| kwonhoil, bagus-kim | APPROVED (`b68b79765`) | 현재 head 이전 커밋 |
