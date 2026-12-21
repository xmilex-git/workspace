# PR #5259 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#5259](https://github.com/CUBRID/cubrid-testcases/pull/5259)
**제목:** [CBRD-27588] Extend testcase for scalar subqueries under the row-by-row parallel gather with a repeated statement and a join
**작성자:** ssihil
**HEAD SHA:** `fdb09080f3` (testcases develop merge-base `2b41428ea`, fork 브랜치 `ssihil:cbrd_27588`)
**JIRA:** CBRD-27588 (Correct Error, Resolved) / 연관: CBRD-26931, 엔진 PR CUBRID/cubrid#8132 (`1e123acd51`, 2026-10-16 머지)
**TC PR:** 이 PR 자체 (TC 단독 PR, `sql/_13_issues/_26_2h/{cases,answers}/cbrd_27588.*` 두 파일) / private-ex 해당 없음
**리뷰 일시:** 2026-12-21
**리뷰 결정:** TC PR #5259 Approve (인라인 제안 3건: `cbrd_27588.sql:31`, `:36`, `:164`)

> **TL;DR** (Non-blocking): 새 Case 8, 9는 develop optdebug(11.5.0.3621-a06e9f5)에서 `sql`, `sql_by_cci` 모두 통과하고, Case 8이 기대는 XASL 캐시 재사용도 plandump로 성립한다. 주석 두 곳이 실제와 다르다. Case 9 주석은 워커가 `t_small`을 스캔한다고 쓰지만 row by row gather에서는 메인 스레드가 조인을 돌고, 데이터 주석의 페이지 수 193/553은 CTP에서 249/577로 나온다.

## Summary

- **변경 요약**: 같은 문장 재실행(Case 8)과 NL 조인 바깥 병렬 스캔(Case 9)을 더하고, 헤더의 `'` 제거, Case 5와 모든 `no_parallel_scan` 쌍둥이 뒤 `show trace` 추가, 데이터 주석 수정
- **주요 이슈**: 없음 (주석 사실 오류 2건, Non-blocking)
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)
- `sql/_13_issues/_26_2h/cases/cbrd_27588.sql:164` — Case 9 주석 "each worker scans t_small for its rows"가 코드와 다르다. row by row gather(`XASL_SNAPSHOT`, 워커가 행을 하나씩 메인 스레드로 넘기는 방식)에서 워커는 `t_big` 행만 넘기고 NL 조인은 메인 스레드가 돈다. 근거 코드 `px_scan_task.cpp` `task::row_body`:
  ```cpp
  else if constexpr (result_type == RESULT_TYPE::XASL_SNAPSHOT)
    { result_handler_p->write (&thread_ref, m_xasl->val_list); }
  ```
  `join_rows` (워커가 `scan_ptr` 안쪽 스캔을 도는 함수)는 `MERGEABLE_LIST`/`BUILDVALUE_OPT`에서만 불린다. 실행 근거(develop optdebug, 워커 4개): 이 케이스의 `t_small` 스캔은 `readrows: 9, rows: 3`, MEMOIZE `miss: 3`으로 직렬 쌍둥이와 같고, ROWNUM만 뺀 같은 조인(`gather: mergeable list`)은 `readrows: 36, rows: 12`, `miss: 12`(워커마다 3)이다. 케이스의 판정은 맞으므로 주석만 고치면 된다.
- `sql/_13_issues/_26_2h/cases/cbrd_27588.sql:31`, `:36` — PR이 "3586에서 잰 값"으로 고친 페이지 수(193, 553)가 CTP 실행과 다르다. 이 파일의 create/insert/`update statistics` 뒤 `show heap capacity of t_big;` 등을 붙인 케이스를 `just ctp sql`로 돌리면 3586 debug(`c24c5337bc`), 3621 debug와 release(`a06e9f5af5`) 세 빌드 모두 `t_big` 249페이지, 두 파티션 각 577페이지다. 249/32 = 7.8, 577/32 = 18.0이라 고치기 전 주석의 "about 8 times", "about 18 times"가 맞았다. QA 룰북 writing-rules "Make every label, comment ... say what its query and its answer file actually show"에 걸린다.

## develop 대비 달라지는 것

없음. 엔진 코드를 바꾸지 않는 TC 단독 PR이다(diff: `.sql` +55/-12, `.answer` +354/-0).

## TC PRs

TC 기준: 시나리오는 JIRA 본문 항목(첨부 `test.md` 없음, 엔진 PR #8132 본문에 검증 표 없음)과 PR 본문이 든 수정 코드 경로다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| Repro: 집계 + ROWNUM, serial 1회 | Case 1 (develop 실행 90000/10001, serial 1, workers 4, row by row) | 통과 |
| GROUP BY + ROWNUM / ROWNUM 하한 / PARALLEL_ENABLE 없는 함수 | Case 2, 3, 4 | 통과 |
| INSERT ... SELECT 저장 값 | Case 5 (+ trace 추가) | 통과 |
| 실행할 때마다 결과가 달라짐(같은 질의 재실행) | Case 8: 두 번째 실행이 같은 캐시 항목과 clone 5개를 재사용(plandump) | 통과 |
| 결과에 영향 없는 부질의도 1회 | Case 6 | 통과 |
| NO_PARALLEL_SCAN이면 맞음 / trace의 `gather: row by row` | Case 1-9 쌍둥이와 trace | 통과 |
| 파티션 테이블 / NL 조인 바깥 병렬 스캔 | Case 7, 9 | 통과 (Case 9 주석 Finding 1) |
| SA 모드 미재현, NOT IN 리스트 부질의 | PR 본문 "넣지 않은 것" (CTP sql은 CS 전용, #8132 Remarks의 별도 경로) | 제외 타당 |

TC 파일 검토: 헤더 26줄, 블록 주석 안 `;`/`'`/`?` 0건, `--` 0건, Case 1-9 연속, `set trace on/off` 1/1, `show trace`가 읽는 질의 중 `recompile`이 없는 것은 Case 8 두 쌍뿐이고 `--` 주석으로 이유를 적었다(sql-rules 10 예외). Case 8의 문장은 Case 1과 `recompile`만 다르고 XASL 캐시 키(sha1 `6ec6862e...`)도 같지만, Case 1 뒤 `drop serial s_seq`가 serial을 쓰는 계획을 지운다(`xserial_decache` -> `xcache_remove_by_oid`, plandump `Deletes: 2`). 그래서 Case 8 첫 실행은 새로 컴파일하고(time_stored 새 값), 두 번째 실행이 그 항목을 재사용한다(reference count 6 -> 12). 주석 "the second run ... can reuse the plan that the first run compiled"는 맞다. 답지 `.answer_cci` 불필요(sql_by_cci 통과). PR 본문의 numstat(354/0)과 diff가 일치한다.

판정: TC 승인. 주석 2곳은 제안으로 남긴다.

## TLA+ Verification

해당 없음. TC 파일 두 개만 바꾸는 PR이라 엔진의 공유 상태나 스레드 간 순서를 바꾸는 diff가 없다.

## Runtime Verification

- develop optdebug `a06e9f5af5` (gha-ci tarball, 11.5.0.3621, libcubrid sha256 `ce4843e7...`), testcases: PR head 파일을 adhoc 트리(`_99_review_adhoc/cbrd_27588`)로 `--testcases-as-is`: `sql` OK (run `sql-20261221T080207Z-115692`), `sql_by_cci` OK 4405 ms (run `sql_by_cci-20261221T080414Z-182326`).
- 같은 install 복사본의 CS 서버(test_mode=yes, parallelism=4)에서 csql -C 프로브: Case 1 `parallel workers: 4, gather: row by row`; Case 8 두 실행 90000/10001, 80000/20001, serial 2, plandump로 캐시 재사용 확인; Case 9와 ROWNUM 뺀 변형의 trace 원래 숫자(위 Finding 1).
- 페이지 수: 측정용 adhoc 케이스 `pages`를 `just ctp sql`로 3586 debug(`c24c5337bc`), 3621 debug, 3621 release에서 실행, 세 빌드 모두 249/577/577.
- 수정 전 빌드: 아카이브에 1e123acd51 이전 빌드가 없어 새로 돌리지 않았다. 작성자가 PR 본문에 적은 2683-4adcd40 release 실행(Case 1-9 모두 NOK, Case 8 serial 10, Case 9 serial 5)을 근거로 쓴다. 이 근거는 release 빌드라 assert는 거치지 않았다(결함은 결과 오류라 판정에는 영향 없음).
