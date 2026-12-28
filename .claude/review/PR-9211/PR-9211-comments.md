# PR-9211 post-ready comments

## CUBRID/cubrid#9211 (engine)

- event: REQUEST_CHANGES
- commit_id: f99a8c0af0c34c7b2004e09afa85199b2967c50d
- 기존 hornetmj 코멘트 2건(4922194258, 4922194273)은 다시 올리지 않고, 본문에서 재현 결과만 덧붙인다.

### top-level body

파생 테이블 ORDER BY 의 리스트 파일 A, B 를 건너뛰는 경로를 develop 빌드(45176d7d4f)와 이 PR 빌드(f99a8c0af0)의 CI tarball 로 비교해 봤습니다.

hornetmj 님이 남긴 두 건(재귀 CTE 재귀 부분, ALL 상위 클래스 조인)은 f99a8c0af0 release 빌드 SA 모드에서도 그대로 납니다. develop 빌드는 1, 2, 3, 4 와 (2, 2), (1, 1) 을 내고, 이 PR 빌드는 두 질의 모두 `ERROR: Internal system failure` 로 끝납니다. 이 두 건이 고쳐질 때까지 변경 요청으로 남겨 두겠습니다.

그 밖의 형태는 develop 과 결과가 같았습니다. 파생 테이블 안의 CONNECT BY, set 컬럼, 32K 넘는 키, 긴 비키 컬럼, 서브 블록 안 해시 조인, 부모의 NL/해시/merge 조인, 조기 중단, INSERT SELECT, UNION ALL, CTE 두 번 참조, 중첩 ORDER BY, UPDATE/DELETE 조인, MERGE USING 을 돌렸습니다. optdebug SA(정렬 버퍼 64K, 2M), CS(`parallelism=1`, 기본 병렬), CS `use_system_malloc=yes` 에서 결과가 같았습니다. 다른 줄은 NULL 2,061 행끼리 동순위 순서에 따라 바뀌는 체크섬 하나인데, develop 도 정렬 버퍼 크기에 따라 같은 줄이 바뀝니다. SA 와 CS(`parallelism=1`) 프로파일에 `sort_stream_add`, `qfile_sort_push_descr`, `qfile_sort_stream_next` 가 나와 두 단계가 실제로 실행된 것도 확인했습니다.

instructions:u 는 SA release, 600k 행 INT 키 질의에서 3회 중앙값 4,560M -> 4,301M 이었습니다. 5행 파생 테이블 질의 3,000회는 3,379M -> 3,336M 이고 페이지 폴트도 비슷해서, push 가 정렬 버퍼 전체를 잡는 비용은 작은 입력에서 보이지 않았습니다.

### inline: src/query/query_executor.c:4743 (RIGHT)

`any_pages` 를 `INT_MAX` 로 두어서 기본 `parallelism=4` 에서는 `compute_parallel_degree ()` 가 입력 크기와 관계없이 4 를 돌려주고, push 는 늘 꺼집니다. PR 설명의 "블록 스캔이나 정렬이 병렬이 될 수 있는 크기면 2단계(push)는 쓰이지 않고" 는 크기에 따라 갈리는 것처럼 읽힙니다. "`parallelism` 이나 `PARALLEL` 힌트가 2 이상이면 2단계는 쓰지 않는다" 로 고치고, 성능 표의 1+2단계 수치가 SA 모드와 `parallelism<=1` 서버의 값이라는 것도 함께 적어 두면 어떨까요?

## CUBRID/cubrid-testcases#5039 (TC)

- event: COMMENT
- commit_id: bc1a2dc0b8346a54db561142b7ca0d94b1e5b072

### top-level body

Case 1~8 은 CI(gha-ci 49252752742, `tc/pr-9211` bc1a2dc0b8) sql 에서 통과했고, sql_by_cci 실패 목록에도 없습니다.

엔진 PR 에 hornetmj 님이 남긴 두 회귀(재귀 CTE 재귀 부분 안의 ORDER BY 파생 테이블, ALL 상위 클래스를 안쪽에 둔 조인의 바깥 ORDER BY 파생 테이블)는 develop 에서 결과가 나오고 f99a8c0af0 에서는 오류가 나는 질의입니다. 엔진 수정과 함께 이 두 질의를 Case 9, 10 으로 넣어 두면 같은 판정 누락이 다시 들어올 때 이 TC 가 잡을 수 있을 것 같은데 어떨까요?

## CUBRID/cubrid-testcases-private-ex#5789

- 변경 파일 없는 draft. 리뷰 없음.

## 기존 코멘트 처리

- greptile 4921713194(push 구간 정렬 통계), 4921713201(`sort_inphase_add ()` 선언의 `bool one`): 이미 지적됨, 다시 올리지 않음.
