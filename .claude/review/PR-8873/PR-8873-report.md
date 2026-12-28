# PR #8873 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8873](https://github.com/CUBRID/cubrid/pull/8873)
**제목:** [CBRD-28503] Clear the interrupt of a parallel query's transaction once in run_jobs (), which looped forever past the query timeout while another transaction had an interrupt raised
**작성자:** soheejung-cs
**HEAD SHA:** `f49ec55417` (develop merge-base `6dc6a97ebf`)
**JIRA:** CBRD-28503 (Correct Error, Confirmed) / 연관: CBRD-28519 (이 결함을 찾은 동시성 시험 과제), CBRD-28502 (같은 부하의 `m_qlist_count` assert, 다른 결함)
**TC PR:** CUBRID/cubrid-testcases#4618 (`tc/pr-8873` `84808f4436`, 변경 없는 draft) / CUBRID/cubrid-testcases-private-ex#5327 (`411d9e3397`)
**리뷰 일시:** 2026-12-02
**리뷰 결정:** 엔진 PR #8873 Approve (본문에 NIT 1건) / TC PR #5327 Approve / #4618 변경 없는 draft, 리뷰 없음

> **TL;DR** (Non-blocking): `run_jobs ()` 6단계의 인터럽트 지우기 루프를 한 번 호출로 바꾼 1파일 수정이 원인 그대로를 고친다. develop(debug)에서 TC 가 60초 동안 응답을 받지 못하고, PR head 는 debug·release 모두 OK 4/4 이며, TLA+ 모델도 develop 루프만 끝나지 않음을 보였다. 남은 것은 루프를 전제로 쓴 주석 한 곳이다.

## Summary

- **변경 요약**: `query_executor::run_jobs ()` 6단계가 `logtb_is_interrupted_tran (clear = true)` 를 `continue_checking && is_interrupt` 동안 되풀이하던 루프를 한 번 호출로 바꿈
- **주요 이슈**: 없음
- **확인 필요 사항**: `px_query_task.cpp` 의 주석이 이제 없는 "drain loop" 를 가리킴(Non-blocking 1)

---

## Findings

### Non-blocking (should consider)
1. `src/query/parallel/px_query_execute/px_query_task.cpp:175` — 이 PR 이 지운 루프를 가리키는 주석이 남음: `The root executor's drain loop is the only consumer.` 6단계는 이제 한 번 호출이고 이름도 루프가 아니므로, "root executor 의 step 6 clear" 처럼 바꾸면 다음 독자가 없는 루프를 찾지 않는다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: 제한 시간이 지난 질의가 인터럽트 오류로 끝나고 서버 스레드가 돌아옴 | develop(debug) `TIMEOUT HANG` -> PR head debug(CI)·release(로컬) `TIMEOUT err=-4` | 충족 |
| Expected Result: 서버가 정상 정지 | PR head 실행에서 TC 의 `cubrid server stop` 이 `xkill_pid` 없이 끝남(OK 4/4, 29초) | 충족 |
| 손볼 곳 후보 1: `run_jobs ()` 는 자기 플래그만 한 번 지움 | 구현(diff 1곳) | 충족 |
| 손볼 곳: 같은 꼴로 `continue_checking` 을 받는 다른 호출자 점검 | head 의 `logtb_is_interrupted_tran` 호출 13곳 중 루프는 없음(code-index callers, `while (...continue_check...)` grep 0건). 열린 PR #8440 의 `~query_executor ()` 루프는 PR 본문이 짚음 | 충족 |

`design.md` / `test.md` 첨부 없음(Correct Error, JIRA 본문이 원인·재현을 담음). CBRD-28519 는 이 결함을 찾은 시험 과제로 이 PR 이 닫을 대상이 아니다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 다른 트랜잭션 인터럽트(KILL QUERY u1)가 걸린 채 병렬 부질의 작업 질의가 `setQueryTimeout(1)` 로 -4 로 끝남 | #5327 케이스 2·3 | 통과 |
| 그 연결이 다음 문장에 답함 | #5327 케이스 4 | 통과 |
| 버그 경로가 실제로 병렬 작업인지(양성 대조) | #5327 케이스 1, `SHOW TRACE` 의 `SUBQUERY (uncorrelated)` `parallel workers` | 통과 |

#5327 파일 검토: 답 파일이 없는 shell 케이스, `change_db_parameter` 는 CTP 가 `cubrid.conf.org` 로 되돌림, 수정 전 빌드의 돌고 있는 서버는 이 TC 가 띄운 pid 만 `xkill_pid` 로 내림. 본문의 판정 주장(develop NOK 2, PR debug·release OK 4/4)은 아래 실행과 맞음. #4618 은 변경 없는 draft 라 따로 볼 것이 없다(머지 때 닫음).

## TLA+ Verification

```
TLA+ 검증: 통과 — .claude/review/PR-8873/tla/run-jobs-clear/
- 속성: C1 liveness(6단계가 끝남, JIRA Expected) TLC 통과 / IndInv 귀납성 해당 없음(liveness)
        C2 safety(실패한 작업 뒤 6단계가 끝나면 자기 플래그가 지워져 있음, 6단계 주석·PR 본문) TLC 통과, IndInv 귀납성 Apalache
        C3 safety(num_interrupts == 걸린 플래그 수) TLC 통과, IndInv 귀납성 Apalache
        C4 equivalence(제한 시간이 없으면 develop 루프도 한 번만 지움, PR 본문) TLC 통과(KILL 이 없을 때)
- 결함: 없음
- mutant: 4개 모두 위반 검출 — base(develop 루프: liveness), noclear·early(ClearedAtEnd), baddec(NumConsistent) / 살아남은 mutant: 없음
- 경계: 다른 트랜잭션 2, 작업 2; scale 3·3. IndInv 귀납성은 Apalache 한 걸음(역할 집합 크기 고정); liveness 는 TLC 경계 안에서만. TLAPS 요청 없음
- trace validation: 수용 3건(양성 대조, 제한 시간, KILL 시나리오), 거부 3건 — PR head 계측 optdebug(libcubrid.so 48239a84...)
- 반례: head 변형 없음. witness-base-late-kill(develop 루프의 첫·두 번째 호출 사이에 같은 트랜잭션 KILL 이 오면 develop 은 지우고 PR 은 남김)은 의도된 차이로 분류 — 남은 플래그는 그 트랜잭션의 다음 검사가 가져가며, develop 직렬 경로에서 마지막 검사 뒤 도착한 KILL 과 같은 결과
- RESULT: OK (run .git_ignored_dir/scratch/tla/run-jobs-clear-20261202-171824-908843)
```

## Runtime Verification

- CI(gha-ci run 46656374571, 엔진 `f49ec55417` optdebug/release, TC `tc/pr-8873`): build 2종, sql 17979·sql_by_cci 17979·medium 975 통과. shell 3754 중 NOK 1(`bug_bts_13242`) -> rerun run 46808554595 에서 OK. `cbrd_28503` 은 shard 26 에서 OK 4/4(18.1초, optdebug).
- 로컬 `just ctp shell _06_issues/_26_2h/cbrd_28503`, TC `tc/pr-8873` `411d9e3397`:
  - develop `6dc6a97ebf` CI debug(optdebug) tarball(`libcubrid.so` sha256 `b3beb09582b9f4a1...`): NOK — 케이스 1·2 OK, 케이스 3 `TIMEOUT HANG`(60초), 실행 153.9초(run `shell-20261202T075240Z-705019`).
  - PR head `f49ec55417` CI release tarball(`642e6e46a0cef305...`): OK 4/4, 29.1초(run `shell-20261202T075240Z-705020`). release 는 assert 가 꺼져 있고, assert 경로는 CI optdebug 실행이 덮음.
- TLA+ trace 녹화: PR head `f49ec55417` 계측 optdebug(`libcubrid.so` `48239a841b2b...`), `just ctp shell` 리뷰용 케이스 2개 OK(TC 시나리오 그대로 4/4, KILL 시나리오 1/1). 계측 diff 는 `tla/run-jobs-clear/traces/instrumentation.diff`.
