# PR-9191 post-ready comments

## CUBRID/cubrid#9191 (engine)

- event: APPROVE
- commit_id: f29cb750240f9f41fddca4635245426b038502ec

### top-level

merge-base(d0cfb4d37e)와 이 PR(f29cb75024)의 debug 빌드로 같은 데이터에서 SELECT 28 개를 비교했습니다. NL·해시·머지 조인, 외부 조인의 null 쪽 열을 읽는 부질의, 부질의 안의 ORDER BY ... LIMIT 블록, 바깥 행마다 다시 실행되는 블록, QUERY_CACHE 두 번 실행, 한 페이지를 넘는 22,400 바이트 튜플에서 결과가 같았습니다. CS 서버(`use_system_malloc=yes`, `MALLOC_PERTURB_=165`)에서도 결과가 같고 서버 로그에 assert 나 leak 은 없었습니다. 이슈의 Q1, Q2 는 s5b 를 500,000 행만 읽습니다(부질의 10 회).

### inline: src/query/query_executor.c:578

NIT: `qexec_orderby_post_output ()` 정의는 `qexec_precompute_output_subqueries ()` 바로 뒤에 있는데 prototype 은 `qexec_add_composite_lock ()` 뒤에 있습니다. `qexec_precompute_output_subqueries ()` 와 `qexec_execute_mainblock_internal ()` prototype 사이로 옮기는 건 어떨까요?

## CUBRID/cubrid-testcases#5015 (TC)

- event: APPROVE
- commit_id: bef81d7b328a00fe0181444ad4b057b9ef3d6e94

### top-level

`just ctp sql _36_guava/cbrd_28839` 로 두 빌드에서 돌렸습니다. merge-base(d0cfb4d37e) debug 빌드에서는 `Error:-459` 가 29 건(답지 7 건)으로 22 문장이 더 실패하고, 엔진 PR(f29cb75024) debug 빌드에서는 답지와 같습니다. 본문의 수정 전/후 설명과 맞습니다.

## CUBRID/cubrid-testcases-private-ex#5765

변경 파일 0 개의 draft 라 리뷰를 남기지 않는다.
