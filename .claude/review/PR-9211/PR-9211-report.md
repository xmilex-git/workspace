# PR #9211 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9211](https://github.com/CUBRID/cubrid/pull/9211)
**제목:** [CBRD-28697] Stream ORDER BY sort input and output without intermediate list files
**작성자:** HyunukLee
**HEAD SHA:** `f99a8c0af0` (develop merge-base `45176d7d4f`)
**JIRA:** CBRD-28697 (Improve Function/Performance, Confirmed, 담당 hulee, 첨부 없음) / 연관: CBRD-28360
**TC PR:** CUBRID/cubrid-testcases#5039 (`tc/pr-9211` `bc1a2dc0b8`) / cubrid-testcases-private-ex#5789 (변경 없는 draft)
**리뷰 일시:** 2026-12-15
**리뷰 결정:** 엔진 PR Request changes 6343043486 (hornetmj 회귀 2건 재현 + 인라인 1) / TC PR #5039 Comment 6343043700 (회귀 2건 케이스 추가 요청) / private-ex #5789 리뷰 없음

> **TL;DR** (Blocking): hornetmj님이 남긴 회귀 2건(재귀 CTE 재귀 부분, ALL 상위 클래스 조인)이 head `f99a8c0af0` release 빌드에서도 재현됩니다. develop에서 결과가 나오던 두 질의가 `Internal system failure`로 끝납니다. 이 두 건 말고는 직접 돌린 20개 형태(문 38개)에서 develop과 결과가 같고, push/stream 경로가 실제로 실행되는 것도 확인했습니다.

## Summary

- **변경 요약**: 파생 테이블 ORDER BY 정렬의 입력(리스트 파일 A)과 출력(리스트 파일 B)을 생략합니다. 부모 스캔이 결과를 한 번 읽을 때만 적용합니다.
- **주요 이슈**: `qexec_spec_reads_list_once ()` (부모가 결과를 한 번만 읽는지 판정)가 다시 읽는 두 형태를 거르지 못합니다(기존 리뷰 2건, 아직 미해결).
- **확인 필요 사항**: 기본 설정 CS 서버에서 2단계(push)가 크기와 관계없이 꺼진다는 점을 PR 설명에 적을지

---

## Findings

### Non-blocking (should consider)
- `src/query/query_executor.c:4743-4747` — 크기 대신 `any_pages = INT_MAX`로 정렬 병렬 차수를 구합니다. 기본 `parallelism=4`면 `compute_parallel_degree ()`가 항상 4를 돌려주므로 push는 입력 크기와 관계없이 꺼집니다. PR 설명의 "블록 스캔이나 정렬이 병렬이 될 수 있는 크기면"은 크기에 따라 갈리는 것처럼 읽힙니다. 실제 조건은 "`parallelism`이 2 이상이거나 `PARALLEL` 힌트가 2 이상이면 2단계는 쓰지 않음"이고, 성능 표의 1+2단계 수치는 SA 모드와 `parallelism<=1` 서버에만 해당합니다.

## JIRA -> Engine PR

JIRA에 design.md/test.md 첨부가 없어, 본문의 Implementation과 Acceptance Criteria를 항목으로 삼았습니다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1 네 정렬 키의 행당 명령어 수 감소, 프로파일에서 A 쓰기와 `qexec_ordby_put_next` 사라짐 | PR 표 -4.6~-8.7%. 리뷰: INT 키 600k 행 SA release 3회 중앙값 4,560M -> 4,301M. head 프로파일에 `qexec_ordby_put_next`, `qfile_generate_tuple_into_list` 없음 | 충족 |
| AC2 형태별 결과가 develop과 같음(키 4종, 비키 컬럼, LIMIT/OFFSET, orderby_num, DISTINCT, 병렬 정렬, NL 안쪽 재독) | 리뷰 스모크 20형태(문 38개) SA/CS 일치. 재귀 CTE 재귀 부분과 ALL 상위 클래스 조인은 head에서 오류 | 부분 (hornetmj 2건) |
| Implementation: 다시 읽는 스캔은 B를 씀 | ALL 상위 클래스 조인의 바깥 되감기, 재귀 부분 반복 재독을 못 거름 | 부분 (hornetmj 2건) |
| Implementation: 직렬일 때만 push, 병렬 워커 제외 | `qexec_orderby_can_push ()`, `thread_is_px_worker ()` 확인. CS `parallelism=1`에서 push 심볼 확인 | 충족 |
| TDE 로그 이름 유지 | `sort_param_init ()`의 `tde_er_log ("sort_listfile(): ...")` | 충족 |

연관 CBRD-28360(PR 8906)은 정렬 모듈 안쪽 비용을 다루는 별개 작업이고, 같은 결함을 다루지 않습니다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 기본 병렬 설정의 정렬 결과 순서 | #5039 Case 1 | 통과 |
| 직렬 push + 병합 스트리밍 | #5039 Case 2 | 통과 |
| 비키 넓은 컬럼, 32K 넘는 키 | #5039 Case 3, 4 | 통과 |
| ORDERBY_NUM, LIMIT/OFFSET | #5039 Case 5 | 통과 |
| NL 조인 안쪽에서 재독 | #5039 Case 6 | 통과 |
| 단일 튜플 부질의(CONNECT BY, ORDER BY+LIMIT) | #5039 Case 7, 8 | 통과 |
| DISTINCT, CTE, 상관 부질의, DML 부모, NUMERIC/3컬럼 키 | PR 본문 224건 검증에만 있음, TC 없음 | 부분 (게시 안 함) |
| 재귀 CTE 재귀 부분, ALL 상위 클래스 조인 | 엔진 수정 후 TC 필요 | 미충족 |

케이스마다 answer가 있고, 헤더 주석에 `;`가 없습니다. CI(실행 49252752742, `tc_sha` bc1a2dc0b8)에서 sql 통과, sql_by_cci 실패 목록에도 이 케이스는 없습니다. private-ex #5789는 변경 파일이 없어 따로 리뷰할 것이 없습니다.
판정: 다루는 범위는 맞습니다. 엔진 수정과 함께 회귀 2건의 케이스를 더해야 합니다.

## TLA+ Verification

해당 없음. 새 `QFILE_SORT_STREAM`은 한 XASL 노드가 소유하고 그 질의를 실행하는 스레드만 씁니다. push/stream은 `thread_is_px_worker ()`이거나 병렬 정렬/스캔이 될 수 있으면 열리지 않습니다. `sort_listfile_parallel_degree ()`는 기존 차수 판정을 함수로 뺀 것입니다. 여러 스레드가 공유하는 상태나 그 순서를 바꾸는 diff가 없습니다.

## Runtime Verification

- CI: gha-ci 실행 49252752742(head `f99a8c0af0`, `tc/pr-9211`) build debug/release, sql, medium 통과. sql_by_cci 57건 실패 중 54건이 shard 06에 몰려 있고, shell 실패는 1건(`cbrd_28270`). 리뷰 판정 근거로 쓰지 않았습니다.
- 빌드: CI tarball optdebug/release, head `f99a8c0af0`(libcubrid sha256 `984640c9...`/`293e66c2...`), base `45176d7d4f`(`0bef73a4...`/`646ef2de...`).
- 차등 스모크(20형태, 문 38개, `q.sql`): CONNECT BY가 있는 파생 테이블, set 컬럼, 32K 넘는 키, 긴 비키 컬럼, 서브 안 해시 조인, 부모 NL/해시/merge 조인, 조기 중단, EXISTS, INSERT SELECT, UNION ALL, 부모 GROUP BY/분석 함수, CTE 2회 참조, 중첩 ORDER BY, DISTINCT, 상관 스칼라 부질의, UPDATE IN. SA optdebug(정렬 버퍼 64K, 2M), CS optdebug(`parallelism=1`, 기본 병렬), CS `use_system_malloc=yes` + `MALLOC_CHECK_=3`에서 base와 head를 비교했습니다. 다른 줄은 NULL 2,061행끼리 동순위 순서에 따라 바뀌는 체크섬 1줄뿐입니다. develop도 정렬 버퍼 크기에 따라 같은 줄이 바뀌므로(base 2M 대 64K 2줄) 결함이 아닙니다. 서버 에러 로그에 assert와 누수 기록이 없습니다.
- DML 부모(UPDATE/DELETE 조인, MERGE USING, INSERT SELECT): SA optdebug에서 base와 head가 같습니다(0줄).
- 경로 실행: SA release와 CS optdebug(`parallelism=1`)의 `perf record -e instructions:u`에 `sort_stream_add`, `qfile_sort_push_descr`, `qfile_sort_stream_next`가 나옵니다.
- 성능(SA release, `instructions:u`, base/head 번갈아 3회): 600k 행 INT 키 질의는 중앙값 4,560M -> 4,301M입니다. 작은 파생 테이블(5행) 3,000회는 3,379M -> 3,336M, 페이지 폴트도 비슷해 정렬 버퍼 전체를 잡는 push의 추가 비용은 보이지 않습니다. 호스트 load가 26~64라 경과 시간은 쓰지 않았습니다.
- 기존 리뷰 2건 재현(release, SA): base는 1-4와 (2,2),(1,1)을 내고, head는 두 질의 모두 `ERROR: Internal system failure`로 끝납니다.

## Existing Comments

| 코멘트 | 작성자 | 상태 |
|---|---|---|
| 재귀 CTE 재귀 부분 안 ORDER BY 파생 테이블의 두 번째 반복 실패 (4922194258) | hornetmj | 답변 없음, head에서 재현 |
| ALL 상위 클래스 안쪽 조인에서 바깥 스트림 되감기 실패 (4922194273) | hornetmj | 답변 없음, head에서 재현 |
| push 구간 정렬 통계 누락 (4921713194) | greptile | 답변 없음 |
| `sort_inphase_add ()` 전방 선언에 `bool one` 누락 (4921713201) | greptile | 답변 없음 |
