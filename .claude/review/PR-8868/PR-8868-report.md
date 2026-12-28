# PR #8868 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8868](https://github.com/CUBRID/cubrid/pull/8868)
**제목:** [CBRD-28429] Let the page batch's aggregate, projection and hash GROUP BY read a cached scan's page copy
**작성자:** soheejung-cs
**HEAD SHA:** `bcb153670b` (develop `fc874e82ad` merge, MERGEABLE). 로컬 실측은 `c18bdd3fd7` (merge-base `1b7415b8ff`) 기준
**JIRA:** CBRD-28429 (Improve, Confirmed) / 연관: CBRD-28426 (같은 규칙 "페이지를 쥔 채 다른 문장을 시작하지 않음", develop 2c48c513d8), CBRD-27361 (page batch), CBRD-27041 (cached scan)
**TC PR:** CUBRID/cubrid-testcases#4613 (`tc/pr-8868` `315aec8a68`, draft) / cubrid-testcases-private-ex#5322 (변경 없는 draft)
**리뷰 일시:** 2026-12-03
**리뷰 결정:** 엔진 PR Approve (top-level 코멘트), TC #4613 Approve (코멘트), private-ex #5322 리뷰 없음

> **TL;DR** (Non-blocking): 헤드 코드에서 결함은 찾지 못했습니다. c18bdd3fd 에서 결과 23개 질의가 merge-base 와 같았고 메모리 검사와 TC 도 통과했으며, bcb153670b 의 CI sql, sql_by_cci, medium 도 통과했습니다. 다만 PR 본문의 표와 범위 서술이 develop merge (CBRD-28426) 와 74ef49ad0c (INDEX_CARDINALITY 거절) 뒤의 헤드와 맞지 않아 정정이 필요합니다.

## Summary

- **변경 요약**: cached scan 이 가진 페이지 복사본에서 page batch 청크를 만들고 페이지를 놓아, 부질의가 있는 블록의 집계, 해시 GROUP BY, 프로젝션을 묶음으로 돌린다. 미리 실행된 비상관 스칼라 부질의 값은 필터의 상수 leaf 로 읽는다.
- **주요 이슈**: 없음 (Blocking 없음)
- **확인 필요 사항**: merge 한 헤드에서 PR 표 재측정 (Question 1), 본문의 상관 부질의, INDEX_CARDINALITY 서술 정정, JIRA 범위 축소 기록

---

## Findings

### Non-blocking (should consider)
- PR 본문 Remarks "상관 부질의가 조건에 있는 블록도 cached scan 이라 이제 묶음으로 돕니다 ... 범위가 넓어졌습니다" 는 헤드와 맞지 않습니다. 상관 스칼라, EXISTS 조건 블록 3개(`a > (select min (k) from s where s.w = t.b - 990)` 등)는 merge-base 1b7415b8ff debug 에서도 t 스캔이 `batch pages: 489 (row path: 0)` 이고 c18bdd3fd 도 같습니다. 상관 항은 스캔 필터가 아니라 블록 조건에서 평가되기 때문이고, 스캔 필터 안의 상관 항은 `expr_scan_pred_kid_runs_linked_query ()` 가 거절합니다. TC PR #4613 본문의 같은 문장도 함께 고치는 것이 맞습니다.
- 74ef49ad0c 뒤 `src/query/expr_batch.c` `eb_build_filter ()` 는 복사본 스캔에서 INDEX_CARDINALITY 가 든 비-leaf 항을 LIMIT 유무와 관계없이 거절합니다 (`a filter term runs a subquery or takes a lock ...`). 그래서 PR 본문 표 4번째 줄 (`a < index_cardinality (...) + 10000000` 집계 20.01억 -> 9.33억) 과 Purpose 의 "INDEX_CARDINALITY 가 있는 블록" 은 헤드에서 행 경로로 남습니다. vimkim 리뷰의 재현도 리터럴 인자 형태가 `readrows: 1` (배치 비적용) 입니다. TC #4613 본문의 "INDEX_CARDINALITY ... page batch 로 돕니다" 도 같습니다.

### Questions for the author
1. develop 2c48c513d8 (CBRD-28426) 뒤 `qexec_block_waits_per_row ()` 는 `precomp_owner_regu` 가 있는 부질의를 기다리는 블록으로 세지 않아, 표의 집계 블록이 fixed 스캔으로 열립니다. develop 9bbc50d325 debug 실측: Q1 t 스캔은 `batch: no (a filter term runs another query while the page is held)` 입니다. merge 한 bcb153670b 에서는 표의 앞 세 줄이 복사본이 아니라 fixed 스캔 위 상수 leaf (290feb7e78) 로 묶음이 될 것으로 보이며 (로컬 미측정), 본문 표와 설명은 develop 6dc6a97eb 기준 수치입니다. merge 한 헤드에서 표를 다시 재 달라고 요청합니다. merge 의 충돌 해결 (`EXPR_RUNS_LINKED_QUERY` 도 `expr_block_runs_before_scans ()` 를 거침) 은 맞습니다.

## JIRA -> Engine PR

기준: JIRA 의 Expected Result 가 재현 조건에서 성립하고, design.md 의 변경이 구현되었으며, 미정 항목이 닫혔는가.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC 1: 표의 형태가 `batch pages`, 결과는 상수로 바꾼 질의와 같음 | c18bdd3fd optdebug 실측 Q1, Q2, Q3 `batch pages: 489`, 결과 Q1c 와 같음. INDEX_CARDINALITY (test.md T5) 는 74ef49ad0c 뒤 행 경로 | 부분 (Non-blocking 2, Question 1) |
| AC 2: 페이지를 쥔 채 다른 문장을 시작하지 않음 (28426 재현 1~4) | 복사본 경로는 행을 모으면 페이지를 놓음 (TLA+ C1); bcb153670b CI sql pass (28426 의 `cbrd_28426` 포함) | 충족 (CI) |
| AC 3: 상수 조건 fixed 스캔의 명령어 수가 늘지 않음 | PR 본문 3회 중앙값(release): 집계 2.83->2.82억, 해시 GROUP BY 9.11->9.14억 (+0.3%), 프로젝션 같음 | 충족 (작성자 수치, merge 전) |
| design [1] 복사본에서 수집, 행을 모으면 페이지를 놓음 | `heap_page_collect_visible ()`, `heap_page_collect_let_go ()` | 충족 |
| design [2] 컨슈머가 cached scan 을 받음, `cached_ok` 제거 | `scan_batch_open_internal ()`; COPY 모드 cached scan 은 거절 | 충족 |
| design [3] 필터의 "runs another query" 거절을 복사본에서 풂 | 잠금 없는 저장소 읽기 연산자만 풂; 연결 질의 (c18bdd3fd, hornetmj) 와 INDEX_CARDINALITY (74ef49ad0c, vimkim) 는 다시 거절 | 부분: JIRA Specification 2번째 항목 (부질의 결과 목록 비교) 과 INDEX_CARDINALITY 범위가 줄었음을 JIRA 에 남길 것 |
| 미정: 행 경로 인계, `next_oid` | consumer 경로는 같은 복사본을 이어 읽음, 이터레이터, 워커는 `local_cache_vpid` 를 지우고 새로 복사 | 닫힘 |
| 미정: `scan_batch_copy_kept ()` 제거 여부 | 남김 (결과 같음) | 닫힘 |
| 미정: 상수 leaf 로 부질의 값 계산 | 290feb7e78 에서 구현 | 닫힘 |
| 미정: 병렬 워커, 파티션 | 워커 assert 추가, TC case 9, 12 | 닫힘 |

판정: 구현은 design 과 맞음. 범위가 두 번 줄어든 것 (목록 비교, INDEX_CARDINALITY) 을 PR 본문과 JIRA 에 반영해야 함.

## TC PRs

기준: 시나리오는 JIRA test.md 에 있거나 TC PR 이 다루면 통과.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| T1 비상관 스칼라 부질의 집계 | #4613 case 1 (결과만, 트레이스는 CTP sql 에서 안 보임) | 통과 |
| T2 해시 GROUP BY | case 3 | 통과 |
| T3 LIMIT 아래 필터 | case 4 | 통과 |
| T4 표 부질의 (`> ALL`) | case 2 (IN/SOME/NOT IN); `> ALL` 은 해석 필터라 행 경로로 남음 | 통과 |
| T5 INDEX_CARDINALITY | case 6 (결과 동일성; 헤드에서는 행 경로) | 통과 |
| T6 부작용 (시리얼, 저장 함수) | case 7 (시리얼); 저장 함수 없음 | 통과 (시리얼) |
| T7 스캔 중 다른 세션 UPDATE | TC 없음, PR 본문의 로컬 480회 실행 | test.md 에만 있음 |
| PR 표: 상관 부질의, 병렬 스캔, 바깥 행 부질의 상수 | case 5, 12, 13 | 통과 |

TC 파일: 케이스마다 답안 있음(`.answer`, CCI 자릿수 차이로 `.answer_cci`), 머리 주석에 `;` 없음, `cbrd_27567` 답안은 `SUBQUERY_CACHE` 한 줄 삭제. 783e8c65a9 -> 315aec8a68 은 develop sync 뿐이고 두 케이스는 그대로. bcb153670b CI sql, sql_by_cci pass 로 merge 한 엔진에서도 답안이 맞음. private-ex #5322 는 변경이 없고, test.md 가 shell 에 두기로 한 트레이스 판독, T7 두 세션, INDEX_CARDINALITY 잠금 케이스는 없음 (로컬 기록, 게시 안 함). 판정: #4613 Approve, 본문 서술 정정 요청.

## TLA+ Verification

TLA+ 검증: 미완 -- `.claude/review/PR-8868/tla/page-batch-copy/` (모듈 `PageBatchCopy`, `BatchFilterDecision`, c18bdd3fd 기준)
- 속성 (claim 별, 출처는 MAP.md):
  - C1 safety (청크 평가 중 페이지를 쥐지 않음, JIRA AC 2) TLC 통과, IndInv 귀납성 Apalache 통과
  - C2 safety (청크의 행 바이트가 청크 끝까지 그대로, design [4]) TLC 통과, Apalache 통과
  - C3 equivalence (실행마다 스냅샷이 보는 행을 한 번씩, JIRA Specification) TLC 통과, Apalache 통과
  - C4 equivalence (LIMIT/ROWNUM/EXISTS 조기 종료에서도 답과 오류가 행 경로와 같음, hornetmj 리뷰) TLC 통과, Apalache 통과
  - C5 safety (부작용 항의 실행 횟수가 행 경로와 같음, PR 본문) TLC 통과, Apalache 통과
  - C6 safety (놓았다 다시 잡는 페이지는 해제될 수 없음) TLC 통과, Apalache 통과
  - C7 safety (페이지 방문당 복사 1회, 첫 청크는 새 복사) TLC 통과, Apalache 통과
  - C8 safety (페이지를 쥔 스캔에서 질의, 저장소 읽기 평가 없음, 재사용 계획은 같은 복사 모드에서만) TLC 통과, Apalache 통과
  - C9 equivalence (미리 계산된 부질의 값을 열 때마다 읽음, 다른 타입은 행 경로) C4 의 불변식 안에서 TLC 통과
  - liveness `Terminates` 두 모듈 TLC 통과. TLAPS 요청 없음
- 결함: 없음
- mutant: 10개 모두 위반 검출 (`no_let_go`, `live_page`, `let_go_always`, `recopy_each_chunk`, `stale_copy`, `no_linked_decline` = cd2ae51b1 동작, `no_side_decline`, `keep_ignores_copy`, `cache_at_build`, `no_type_check`) / 살아남은 mutant: 없음
- 경계: NP 2, NS 3, Cap 1, 실행 2, 쓰기 2 / scale NP 3, NS 4, Cap 2, 쓰기 3; N 3, L 1 / scale N 4, L 2. IndInv 귀납성은 Apalache 로 Cap, MaxW, L 전 범위 (페이지, 슬롯, 실행, 행 수는 고정)
- trace validation: 미완 (계측 빌드 중단). 계측 diff (5개 파일, 추가 106줄, 삭제 0줄) 와 trace spec 2개는 작성됨, 기록된 실행 없음
- 반례: 없음
- 모델에 없는 것: 필터 이터레이터의 행 복사, 병렬 워커의 sector 순서, 출력 행 순서, fixed 스캔의 `page_was_unfixed` 검사 (변경 없음), 74ef49ad0c 의 잠금 연산자 거절 (거절이 늘어나는 쪽이라 C4, C8 을 약하게 하지 않음), develop merge 뒤 fixed 스캔 위 상수 leaf 경로
- 최종 실행: 전체 `RESULT: FAILED (5)` (trace 완결성 2줄 + dead expression 설명 누락 3개), MAP.md 에 설명을 넣은 뒤 `--only 'PageBatchCopy*'` 는 trace 완결성 2줄만 실패 (`RESULT: PARTIAL`)

## Runtime Verification

- CI: bcb153670b gha-ci run 46883533814 (`tc/pr-8868` 315aec8a68) build debug, release, sql, sql_by_cci, medium pass. shell 실패 2건 `cbrd_28270`, `cbrd_27139` 는 다른 PR 의 run 10곳 이상 (46994206489, 47001853967, 47015204791 등) 에서도 실패하는 flake. 이전 run 46692376342 (cd2ae51b1) 도 sql, cci, medium pass.
- 빌드: c18bdd3fd optdebug `libcubrid` `aa9167ad...`, release `05e91383...` (로컬 `just build`); merge-base 1b7415b8ff debug `1fe8e674...`, develop 9bbc50d325 debug `e4d69644...` (CI tarball). bcb153670b 는 로컬 빌드 없음 (CI 와 정적 확인만).
- 결과 동일성 (c18bdd3fd, CS, optdebug, 20만 행, `;plan detail` 트레이스): 16개 질의 (test.md Q1~Q6, `> ALL`, IN, 상관 EXISTS, hornetmj 형태 4개) 의 결과가 merge-base 와 헤드에서 같음, 시리얼 값 200001 같음. 상관 부질의 3개 질의도 같음.
- hornetmj 재현 (3만 행): merge-base 5 / 5 / 1 / 형 변환 오류, c18bdd3fd 같음, 트레이스 `batch: no (a filter term runs a subquery on rows the row path may not reach)`.
- 메모리 검사: c18bdd3fd optdebug 사본에 `use_system_malloc=yes`, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 로 위 16개 + 병렬 스캔 3개 (`parallel workers: 4`) 를 돌려 결과 같음, abort, assert, 코어 없음.
- TC: `just ctp sql _36_guava/cbrd_28429 _36_guava/cbrd_27567` (c18bdd3fd optdebug, PR=8868) 2/2 PASS.
- develop drift: develop 9bbc50d325 debug 에서 Q1 t 스캔 `batch: no (a filter term runs another query while the page is held)` (fixed 스캔).
