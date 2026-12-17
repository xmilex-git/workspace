# PR-9191 post-ready comments (2차)

## CUBRID/cubrid#9191 (engine)

- event: APPROVE
- commit_id: 7f6e99a4051e45bc27f5b34bb7f13081fa14f702

### top-level

7f6e99a405 를 develop c05ce4c 와 합친 debug 빌드(gha-ci 49977345011)를 f29cb75024, develop d0cfb4d37e debug 빌드와 CS 서버에서 비교했습니다. Hamkua 님 재현 SQL 은 f29cb75024 에서 둘째 행이 12(정답 22)로 나오고, trace 에서 바깥 부질의가 결과 캐시에서 앞 행의 값을 받습니다(`SUBQUERY_CACHE hit: 1, miss: 2`). 이 PR 에서는 그 항목이 행에서 평가되고 바깥 부질의를 캐시하지 않아 develop 과 같은 값이 나옵니다.

블록을 읽는 부질의에 바깥 컬럼을 더한 항목, 바깥만 읽는 부질의와 블록을 읽는 부질의를 함께 둔 항목, 중첩 부질의만 블록을 읽는 항목, UNION 부질의, 조인 블록, offset 을 넣은 SELECT 10 개가 develop 과 같고, `max_subquery_cache_size=0` 에서도 같습니다. 바깥만 읽는 부질의는 캐시를 꺼도 정렬 행 수와 상관없이 한 번 돌아서(sb 1,000 행을 1 번) 이번에 미루지 않게 된 항목에서 잃는 것은 없습니다. 이슈의 Q1 과 CTE 형태는 그대로 부질의 5 번입니다(develop 2,000 번). `use_system_malloc=yes`, `MALLOC_PERTURB_=165` 에서도 결과가 같고 서버 로그에 assert 는 없었습니다. prototype 위치도 확인했습니다. TC 는 CUBRID/cubrid-testcases#5015 에 따로 남겼습니다.

## CUBRID/cubrid-testcases#5015 (TC)

- event: REQUEST_CHANGES
- commit_id: 4d6d48581151bc9eb17f56edd9094d1a9720e26b

### top-level

`just ctp sql _36_guava/cbrd_28839` 를 4d6d48581 로 돌렸습니다. 엔진 PR(7f6e99a405 + develop c05ce4c) debug 빌드는 통과합니다. 그런데 Hamkua 님 재현이 틀리던 f29cb75024 debug 빌드에서도 통과해서, Case 17 이 그 결함을 잡지 못합니다. 이유와 고칠 곳은 인라인에 적었습니다.

### inline: sql/_36_guava/cbrd_28839/cases/cbrd_28839.sql:218

Case 16 이 만든 `i28839_a_v` 가 남아 있어서 Case 17 의 블록은 `t28839_a` 를 covering index 로 읽고 ORDER BY 를 건너뜁니다(trace 에 `covered: true`, ORDERBY 없음). 그래서 첫 문장은 f29cb75024 에서도 답지와 같은 행이 나오고, 셋째 문장도 develop 과 같은 경로로 부질의를 6 번 돌립니다.
이 줄 앞에 `drop index i28839_a_v on t28839_a;` 를 넣고 답지에 그 문장의 `0` 블록을 하나 더하면, f29cb75024 에서는 첫 문장의 id 2, 3, 5 행이 197, 197, 195 로 나와 실패하고, 이 PR 빌드에서는 통과합니다. develop d0cfb4d37e 에서도 Case 17 은 지금 답지와 같은 행이 나옵니다. 셋째 문장도 정렬 뒤 평가를 타서 부질의가 6 번 돕니다(develop 60 번).
이 한 줄을 넣어야 Case 17 이 헤더에 적힌 결과 캐시 결함을 잡는 것으로 보입니다.

## CUBRID/cubrid-testcases-private-ex#5765

변경 파일 0 개의 draft 라 리뷰를 남기지 않는다.

## 기존 스레드

- 엔진 4911275473(prototype NIT): 작성자가 7f6e99a405 에서 옮겼다고 답했고 diff 로 확인했다. 엔진 top-level 본문에서 확인을 적으므로 따로 답하지 않는다.
