# PR #5261 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#5261](https://github.com/CUBRID/cubrid-testcases/pull/5261)
**제목:** [CBRD-27732] Extend testcase for ORDER BY LIMIT in a derived table and with a bound LIMIT over serial and parallel partitions
**작성자:** ssihil
**HEAD SHA:** `902e0a928a36c4dc6ab85ec4aba40c8197bbec35` (develop merge-base `2b41428ea`)
**JIRA:** CBRD-27732 (Correct Error, Resolved) / 연관: 엔진 PR CUBRID/cubrid#8262 (develop `47109dd70`), 기존 TC PR CUBRID/cubrid-testcases#3866, #4484 (CBRD-28221)
**TC PR:** 이 PR 자체 (TC 단독 PR, `sql/_13_issues/_26_2h`) / CUBRID/cubrid-testcases-private-ex: 해당 없음
**리뷰 일시:** 2026-12-21
**리뷰 결정:** TC PR #5261 Approve (인라인 없음, 본문에 작성자 질문에 대한 개발자 답)

> **TL;DR** (Non-blocking): 새 Case 12, 13은 수정 전 optdebug 빌드에서 직렬 행 `(1, -1)`을 잃고 최신 develop optdebug 빌드에서 짝과 같아, #8262가 고친 경로를 두 새 입력(최상위가 아닌 XASL (서버가 실행하는 질의 계획 트리의 노드), 호스트 변수 LIMIT)으로 지킨다. 헤더와 주석 변경은 엔진 코드와 답지에 맞는다. 작성자가 물은 큰 파티션 16384행 축소는 같은 두 빌드에서 버그 경로를 그대로 지나 받아들인다.

## Summary

- **변경 요약**: merge 파일에 derived table 안의 `ORDER BY ... LIMIT`(Case 12)와 `EXECUTE ... USING`의 `LIMIT ?`(Case 13)를 더하고, 두 파일의 헤더와 `--` 주석을 실제 데이터와 답지에 맞춘다. `cbrd_27732_merge.answer` numstat `146 0`, `cbrd_27732.answer` 변경 없음.
- **문제 판정**: 엔진 PR #8262의 판정을 따른다. 실제 문제 (수정 전 `f6cac31231` optdebug에서 JIRA Repro 형태인 기본 Case 5가 `1001..1005`를 돌려줌).
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음. 작성자 질문(큰 파티션 축소)은 개발자 답으로 리뷰 본문에 적는다.

---

## Findings

없음

## develop 대비 달라지는 것

없음. 엔진 코드는 바뀌지 않고 TC 두 파일과 답지 하나만 바뀐다 (`gh pr view 5261 --json files`: 3 files, 엔진 경로 0).

## TC PRs

시나리오는 JIRA 본문(Repro, Expected Result, trace 서술)과 이 PR이 더한 두 형태다. #8262 본문에는 검증 표가 없고 JIRA 첨부는 없다 (`cubrid-jira attachment`: no attachments).

| 시나리오 | 근거 | 판정 |
|---|---|---|
| JIRA Repro: 작은 첫 파티션(직렬) + 큰 파티션(병렬) `ORDER BY v LIMIT 5` -> id 1..5 | 기본 Case 5: 수정 전 `1001..1005`, develop `1..5` (짝과 같음) | 충족 |
| JIRA trace: p0 직렬, p1 `parallel workers`, `topnsort: true`, `gather: mergeable list` | 기본 Case 1~4 단독 대조, 5~16 trace (Case 1, 3만 병렬 줄 없음) | 충족 |
| 신규: derived table 안의 `ORDER BY ... LIMIT` (scan을 가진 XASL이 최상위가 아님) | merge Case 12: 수정 전 `(1, -1)` 빠짐, 짝은 맞음 / develop 짝과 같음, trace `SUBQUERY` 아래 `topnsort: true, gather: mergeable list` | 충족 |
| 신규: `LIMIT ?`를 `EXECUTE ... USING 3`으로 줌 (flush가 leader `VAL_DESCR` (호스트 변수 값을 담은 실행 문맥)의 호스트 변수로 `orderby_num()` 술어를 평가) | merge Case 13: 수정 전 `(1, -1)` 빠짐, 짝은 맞음 / develop 짝과 같음 | 충족 |

TC 파일 검토:
- 답지: develop optdebug `sql`, `sql_by_cci` 모두 답지와 0줄 차이. `.answer_cci` 불필요.
- 헤더 블록에 `;`, `'`, `?` 없음. `prepare` 문의 `?`는 작은따옴표 안. 두 prepared name 모두 `deallocate prepare`, 끝에 `set trace off`, `drop table t_chain`.
- 주석 사실 확인: p_small 999행 5쪽, 큰 파티션 1805~1873쪽 (`show heap capacity`, develop optdebug). CTP `test_mode`가 기본값인 `parallel_scan_page_threshold`를 32로 바꾼다 (`system_parameter.c`). "첫 병합이 heap을 비운다"(merge 113행)는 병합 끝의 `qexec_clear_topn_items`가 `topn_items`를 해제해 이후 직렬 행이 list로 바로 가는 것과 맞고, 수정 전에도 Case 11이 맞는 것으로 확인된다.
- 헤더 "Except in Case 5 and Case 7 ... mergeable list token": 답지에서 병렬 줄이 없는 케이스는 merge Case 5, 7뿐 (Case 12, 13 짝의 trace는 짝이라 제외).
- PR 본문 주장(수정 전 NOK 목록 기본 5, 7, 8, 13 / merge 1, 4, 6, 8, 9, 12, 13)은 이번 수정 전 optdebug 실행과 같다.

작성자 질문 (큰 파티션 축소, 개발자 답):
- 두 파일의 doubling insert 네 줄을 빼고 기본 Case 9를 `limit 16382, 5`로 바꾼 16384행 사본을 같은 두 빌드에서 돌렸다. 큰 파티션 117~121쪽, 병렬 케이스 집합은 지금과 같다(기본 1, 3과 merge 5, 7만 직렬).
- 수정 전: 지금 틀리는 케이스가 모두 그대로 틀리고 기본 Case 9도 틀린다. develop: 모든 짝이 같다.
- 시간(이 호스트, develop optdebug, 부하 평균 37~57): 지금 크기 19.0초 + 11.6초, 16384행 1.7초 + 1.2초. CI optdebug(run 50750845574)에서 지금 크기는 8.6초 + 5.5초로 sql 19911개 중 218위, 297위다.
- 결정: 16384행 축소에 동의한다. 버그 경로와 수정 전 검출력이 그대로이고 로컬 실행이 10배 줄어든다.

판정: 통과. 모든 시나리오 행에 수정 전/develop 실행 근거가 있다.

## TLA+ Verification

해당 없음. TC 단독 PR로 엔진 diff가 없다 (변경 파일 3개 모두 `sql/_13_issues/_26_2h/`).

## Runtime Verification

모든 실행은 `just ctp` 컨테이너, testcases는 PR head `902e0a928`의 두 파일을 담은 adhoc 트리(`--testcases-as-is`), 고정 파라미터 `data_buffer_size=512M parallelism=4 max_parallel_workers=100`.

| 빌드 | 종류 | 실행 | 결과 |
|---|---|---|---|
| develop `a06e9f5af5` (11.5.0.3621, gha-ci tarball, `libcubrid.so` sha256 `ce4843e7...`) | optdebug | `sql` head 2파일 | OK 2/2 (19.0 s, 11.6 s), 답지 차이 0줄 |
| 같음 | optdebug | `sql_by_cci` head 2파일 | OK 2/2 (17.2 s, 12.1 s), 답지 차이 0줄 |
| 같음 | optdebug | 16384행 사본, `show heap capacity` 프로브 | 모든 짝 같음, 쪽수 위 표 |
| 수정 전 `f6cac31231` (11.5.0.2710, 로컬 install 하드링크 사본, sha256 `42ed5d2e...`, campaign conf + 위 고정값) | optdebug | `sql` head 2파일 + 16384행 사본 | head NOK 2/2 (답지 차이 32, 28줄), 짝 비교 DIFF: 기본 5, 7, 8, 13 / merge 1, 4, 6, 8, 9, 12, 13. 16384행: 기본 5, 7, 8, 9, 13 / merge 같음 |

- 수정 전 빌드에서 merge Case 13 `EXECUTE`의 trace에 `Query Plan:` 줄이 없는 것은 그 빌드의 trace 형식 차이로, 행 판정과 무관하다. merge Case 8의 rewritten query 한 줄 차이는 PR 본문대로 CBRD-28221(#4484) 몫이다.
- 증거: `.git_ignored_dir/scratch/pr5261/evidence/` (`.result`, 로그, `twins-summary.txt`). CI 실행은 이 PR에 없다 (TC 단독 PR, Greptile check만).
