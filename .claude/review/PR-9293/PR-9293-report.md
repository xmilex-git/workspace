# PR #9293 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9293](https://github.com/CUBRID/cubrid/pull/9293)
**제목:** [CBRD-29078] Give a HASHBUILD_PROC's output list no share spec, as XASL generation writes its program image without one
**작성자:** soheejung-cs (draft)
**HEAD SHA:** `b4f69892c0` (develop merge-base `71fa3bcf84` = 현재 develop tip)
**JIRA:** CBRD-29078 (Correct Error, Open, assignee soheejung) / 연관: CBRD-28345 (원인 커밋 19d436cc4), CBRD-29073 (SQLancer 사례 모음, 사례 1)
**TC PR:** CUBRID/cubrid-testcases#5157 (`tc/pr-9293` `9e1fa5474c`, 변경 없음) / CUBRID/cubrid-testcases-private-ex#5903 (`27a896186e`, 변경 없음)
**리뷰 일시:** 2026-12-17
**리뷰 결정:** 엔진 PR Approve 6381845381 (지적 없음, 리뷰 세션 판단) / TC PR 두 개는 변경이 없어 리뷰 없음

> **TL;DR** (Non-blocking): 서버가 outptr 에 share spec 을 붙이는 노드 종류를 XASL 생성과 같은 `BUILDLIST_PROC` 하나로 되돌리는 한 줄 수정이다. develop optdebug 에서 assert 로 죽던 8개 꼴이 헤드 optdebug 에서 모두 끝나고, 병렬 HASH BUILD(workers 4)도 서버가 죽지 않는다. release 동작은 코드상 바뀌지 않고 결과도 같다.

## Summary

- **변경 요약**: `qexec_set_expr_share_spec ()` 의 outptr 대상에서 `HASHBUILD_PROC` 을 빼고, 생성 쪽과 노드 종류가 같아야 한다는 주석을 붙임
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음. PR 이 묻는 방향(A: 서버를 되돌림 / B: 생성 쪽에 HASHBUILD 추가)은 A 로 판단 (아래 develop 대비 표)

---

## Findings

없음

## 문제 판정

**실제 문제.** JIRA repro 와 같은 꼴 8개를 develop `71fa3bcf84` CI 타르볼 debug 슬롯(optdebug, `libcubrid.so` sha256 `64879f1a...`)의 SA 로 하나씩 돌리면 8개 모두 `expr_compile.c:10334` `Assertion 'expr_image_same_prog (prog, here)' failed` 로 csql 이 abort(exit 134)한다. 같은 develop 의 CS 서버는 병렬 꼴(`parallel(4)`) 첫 질의에서 죽고 `cub_master` 가 다시 띄운다. release(`4c5477c1...`)는 같은 질의 결과가 `NO_USE_HASH` 와 0줄 차이. debug 빌드의 QA/SQLancer 실행을 막는 회귀라 다른 엔진 비교는 필요 없다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected: assert 없이 `NO_USE_HASH` 와 같은 결과(첫 질의 499행) | 헤드 optdebug SA 8개 꼴 exit 0, Q1 499행 sum 249999, use_hash/no_use_hash/develop release 0줄 차이 | 충족 |
| 수정 방향: 서버 조건을 `BUILDLIST_PROC` 만으로 (release 불변) | `query_executor.c` 12059 한 줄. release 는 image `n_shared` 0 이면 `expr_prog_share_current ()` 가 true 라 다시 컴파일하지 않으므로 develop 도 공유가 없었다 | 충족 |
| 미정: CBRD-28345 가 HASHBUILD 공유를 의도했는지 | 리뷰 세션 판단: A 로 충분 (develop 대비 표 2행) | 충족 |

design.md/test.md 첨부 없음. CBRD-29073 사례 1 이 같은 결함이며 이 PR 로 풀린다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| debug: 해시 키 식 = build 스캔 필터 식 (8개 꼴, 병렬 2개 꼴) | assert abort / 서버 사망 | 끝남, 결과 같음 | 필요 (이 수정 자체) |
| release: 같은 꼴 | image 가 `n_shared` 0 -> 공유 없이 계산 | 같음 (share spec 이 NULL 이어도 image 그대로) | 바뀌는 것 없음 |
| 서버/생성 노드 종류 일치 | outptr: 서버 BUILDLIST+HASHBUILD, 생성 BUILDLIST / agg: 둘 다 BUILDVALUE | outptr 둘 다 BUILDLIST / agg 그대로 | 필요 |

B 방향(생성 쪽 `xts_process_xasl_node ()` 에 `HASHBUILD_PROC` 추가)은 19d436cc4 이전 해시 조인 입력이 `BUILDLIST_PROC` 이라(81da1ce21 `query_hash_join.c` 입력 검사 `input->type == BUILDLIST_PROC`) 받던 공유를 되살리는 일이다. 얻는 것은 키 식이 필터 식과 같은 행마다 식 한 번이고, page batch build 와 병렬 협력 교환에서 필터 직후 같은 행의 outptr 을 계산하는지 따로 검증해야 한다. 그래서 A 가 맞다.

## TC PRs

시나리오 출처: PR 검증 목록(SA 8개 assert 꼴, 공유 7개 꼴) + JIRA test.md(없음).

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 해시 키 = 필터 식 꼴이 debug 에서 assert 없이 끝남 | 두 TC PR 모두 변경 없음. PR 본문에 "TC 추가 아직" | 미충족 (작성자 예정) |
| 공유가 일어나는 다른 꼴의 출력 불변 | 기존 TC (아래 CTP 113/113) | 통과 |

두 TC PR 은 변경이 없어 파일 검토 대상이 없다. 작성자가 이미 남은 일로 적었으므로 코멘트로 다시 요청하지 않는다(P19).

## TLA+ Verification

해당 없음. diff 는 한 스캔을 여는 스레드가 자기 XASL 노드의 `outptr_list->eval_prog_share_spec` 에 넣는 포인터의 조건 한 줄이고, 병렬 워커는 자기 clone 에서 같은 함수를 부른다(`parallel_scan::task::clone_xasl`). 스레드 사이에 공유되는 상태나 순서는 바뀌지 않는다(P39).

## Runtime Verification

- CI: 정적 검사(code-style, cppcheck, license, pr-style)만 통과. gha-ci build/test 없음(draft). 판정 근거로 쓰지 않음.
- 헤드 빌드(로컬): optdebug `~/optdebug/CUBRID-pr9293` (`libcubrid.so` `f2c2fc1e...`, `libcubridsa.so` `e52b9410...`), release `~/release/CUBRID-pr9293` (`libcubrid.so` `be06186d...`, `libcubridsa.so` `de5aec90...`).
- SA repro(3000행 u, 3000행 t): develop optdebug 8/8 abort -> 헤드 optdebug 8/8 exit 0. 헤드 optdebug use_hash vs no_use_hash 0줄, 헤드 optdebug vs develop release 0줄. 헤드 release: use_hash vs no_use_hash 0줄, develop release 와 0줄(17줄 중), exit 0.
- CS optdebug 헤드(포트 1702, `parallelism=24`): 작은 꼴 trace 에 `HASH BUILD #1 ... rows: 499, method: memory` 와 그 아래 `SCAN (table: dba.u) ... rows: 499`. 30만 행 p 에서 `parallel(4)` semi join 과 `use_hash` 내부 조인: `HASH BUILD #1 (parallel workers: 4)`, build 스캔 `parallel workers: 4`, 결과 149999행 / sum 22499999999 / sum(y.b) 22499850000 (데이터에서 센 기대값과 같음), 서버 pid 1032862 그대로. develop optdebug 는 같은 질의에서 서버 사망.
- CTP: `just ctp sql` 헤드 optdebug, testcases `tc/pr-9293` `9e1fa5474c`, ctp `01c8d8f`, `_36_guava/cbrd_28345 cbrd_28060 cbrd_26719 cbrd_25717 cbrd_27515 cbrd_27379`, `_35_fig_cake/cbrd_25382` (USE_HASH 를 쓰는 디렉터리 상위 7개): run `sql-20261216T223313Z-1040299` PASSED 113/113, cores 0.
- 메모리 체크(`use_system_malloc`)는 돌리지 않음: 할당/해제가 바뀌지 않는 조건 한 줄.
