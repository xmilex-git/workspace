# PR 9584 comments, round 2

## CUBRID/cubrid#9584 — event: REQUEST_CHANGES, commit bc09e705cc

### top-level

앞서 적은 서버 중단은 없어졌습니다. 이 head 를 develop ae0b53d0a8 에 합쳐 (아래 코멘트의 인자만 맞춤) 케이스 10, 11 의 질의를 debug, release 각 5회 돌렸고, 모두 형변환 에러만 나고 서버가 살아 있었습니다. `KILL QUERY` 로 끊어도 약 1초 안에 끝나고 같은 연결의 다음 문장이 정상입니다.
그런데 기다리는 동안 원래 에러가 바뀌는 경우가 있고, 지금 develop 에 합치면 컴파일되지 않습니다. 해당 라인에 적었습니다.

### src/query/parallel/px_query_execute/px_query_executor.cpp:198 (RIGHT)

`run_jobs ()` 가 실패하면 클라이언트는 처음 난 에러를 받습니다. 그런데 여기서는 interrupt 를 세운 뒤 큐에 남은 job 을 이 스레드가 `execute_job_internal ()` 로 꺼내고, 그 함수가 첫머리에서 `ER_INTERRUPTED` 를 세웁니다. 이 스레드가 들고 있던 원래 에러가 그 값으로 덮입니다.
아래 질의에서 develop 은 형변환 에러를 내고, 이 PR 은 `Has been interrupted.` 를 냅니다 (debug, release 각 5회 모두).
또 develop 에서 #9330 이 `execute_job_internal ()` 에 `rtmem_account` 인자를 더해서, 텍스트 충돌은 없지만 지금 develop 에 합치면 이 줄에서 컴파일이 되지 않습니다.
이 job 은 어차피 돌지 않으니 부르지 말고 `j.m_join_context->sub_running_jobs ();` 만 하는 것은 어떨까요? develop 에 합쳐 그렇게 빌드해 보니 아래 질의와 케이스 10, 11 의 질의가 debug, release 각 5회 모두 형변환 에러를 내고 서버도 살아 있었습니다.

```sql
-- big, mid 는 TC 의 big_29397, mid_29397 과 같은 테이블
select /*+ no_merge ordered */ p.c c1, q.c c2, r.c c3
from (select count(*) c from mid) p,
     (select count(*) c from big) q,
     (select /*+ no_parallel_subquery */ max(cast(s as int)) c from mid) r;
```

## CUBRID/cubrid-testcases#5501 — event: COMMENT, commit 32796428f

32796428f 가 이전 head (befc8402a9) 에서는 케이스 10 에서 서버가 죽어 실패하고, 새 head 에서는 debug, release 모두 통과하는 것을 확인했습니다 (둘 다 develop ae0b53d0a8 에 합친 빌드).
케이스 10, 11 은 에러가 날 때 큐에 남은 job 이 없는 모양입니다. 엔진 PR 코멘트에 적은 질의(job 두 개 뒤에 형변환 에러가 나는 최상위 SELECT)도 케이스로 하나 넣는 것은 어떨까요? worker 가 뜨기 전에 에러가 나서 결과가 타이밍을 타지 않고, `Error:-181` 이 나와야 합니다.
