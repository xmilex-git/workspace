# PR-8440 comments (engine PR, event: COMMENT, commit 8da46dcc0)

## top-level
같은 뷰를 여러 번 참조할 때 대표 참조가 결과를 한 번 만들고 나머지 참조가 그 결과를 읽게 한 변경 잘 봤습니다. optdebug 빌드(8da46dcc0)에서 공유가 걸리는 질의들을 develop 과 비교했습니다. UNION 양쪽, SELECT 목록 서브쿼리, 상관 서브쿼리, EXISTS, 참조 3개인 경우와 parallel(4) 질의 8개(각 3회)였고, 결과가 모두 같았습니다. 병렬 스캔 워커가 상관 서브쿼리에서 뷰를 다시 돌리지 않고 공유된 결과를 읽는 것도 trace 로 확인했습니다.

PR 본문은 11-16 커밋 4개(172a742c4, 3e136cb9d, 3a5db2c7c, 8da46dcc0) 전 설계로 남아 있습니다. 아래 문장들이 지금 코드와 다릅니다.
- "서버의 실행 코드는 바꾸지 않았습니다"
- "대표는 최상위 FROM 절의 첫 번째 참조"
- 상관 서브쿼리 안의 참조를 공유하지 않는다는 내용과 `NO_PARALLEL_SCAN` 힌트
- QUERY_CACHE 집합 연산 조건

성능 표도 b2b22fa7b 에서 잰 값이라, head 기준으로 다시 맞춰 주시면 좋겠습니다.

## src/query/query_executor.c:21583
이 그룹을 처음 실행한 스레드가 실패하면 `orig->status` 가 `XASL_FAILURE` 로 남습니다. 그 뒤에 이 그룹을 읽는 다른 스레드(병렬 스캔 워커나 메인 스레드)는 자기 스레드에 에러가 없어서 여기서 `ER_QPROC_INVALID_XASLNODE` 를 세웁니다. 그런데 이 에러는 클라이언트가 xasl_id 를 버리고 다시 prepare 하는 신호입니다(`db_vdb.c`). 그러면 질의 취소나 임시 공간 부족 같은 실제 에러 대신 재컴파일과 재실행이 일어나지 않나요? 실패한 스레드의 에러 코드를 그룹에 남겨 두고, 읽는 쪽이 그 에러를 내게 하는 것은 어떨까요?

## src/parser/view_transform.c:10353
대표는 XASL 을 먼저 만드는 참조로 정해지고, 파생 테이블은 참조가 쓰는 컬럼만 남깁니다. 그래서 먼저 나오는 참조가 컬럼을 덜 쓰면 그룹 전체가 공유되지 않습니다. 아래 질의에서 `a` 는 `k` 만 남습니다. 그러면 `c` 를 쓰는 `b` 가 멤버가 되지 못하고, 뷰가 develop 처럼 두 번 실행됩니다(plan 으로 확인했습니다).
```sql
create view pv (k, s, c) as select k, sum(x), count(*) from px group by k;
select count(*), sum(t.x) from pv a, px t where a.k = t.k and t.x <= (select max(b.c) - 200 + 0 * t.x from pv b);
```
앞에 오는 참조 중 다른 참조들의 컬럼을 모두 가진 참조를 대표로 고르는 방법도 검토해 보셨는지 궁금합니다.
