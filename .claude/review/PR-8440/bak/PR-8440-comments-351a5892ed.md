# PR-8440 post-ready comments (2nd round, 2026-11-25)

이전(11-16) 코멘트 초안은 `bak/PR-8440-comments-8da46dcc0.md`.

## CUBRID/cubrid#8440 — 엔진 PR

event: COMMENT (push 후 top-level 코멘트, `<SHA>` = push 한 커밋)

본문 Remarks 의 알려진 버그 1, 2 를 이 PR 에서 고치는 커밋을 올렸습니다 (`<SHA>`, maintainer 수정 허용으로 push).

병렬 스캔 worker 는 XASL 을 통째로 복제(`px_scan_task::clone_xasl ()`)해서 돌리고, 메인이 미리 계산한 값 중 복제본에 넘겨주는 것은 스칼라 부질의 값(`precomp_owner_regu`)뿐입니다. 그래서 worker 가 predicate 의 부질의를 다시 실행하면, 그 부질의가 읽는 CTE 는 복제본 쪽 사본이라 한 번도 실행되지 않은 빈 list 를 읽습니다. 이 PR 이 공유 뷰를 문장 최상위 CTE 로 돌리면서, develop 에서 맞던 뷰 질의도 이 경로로 들어옵니다.

```sql
-- v: select k, sum(y) s from u group by k   (t, u 각 300000행)
select count(*) from t, v a where t.k = a.k and (t.k in (select b.k from v b) or t.x = -1);
select count(*) from t, v a where t.k = a.k and t.x >= (select min(b.s) / 1000 from v b);
```

develop(8e052e99c) optdebug 에서는 300000 / 255151 행, 이 PR head(351a5892) 에서는 0 / 0 행입니다(CS, 3회). 두 번째 질의의 t 스캔은 hash join 입력의 병렬 부질의 job 안에서 돕니다.

고친 방법은 joined scan 이 leader 의 list 를 읽는 방식(`pre_execution_info::capture_pre_execution_info ()`)을 그대로 따릅니다. leader 가 scan 을 시작하기 전에 실행을 마친 CTE 의 결과 list 를 header.id 로 담아 두고(`capture_cte_lists ()`), worker 는 복제본의 CTE 가 그 list 를 소유하지 않은 채 가리키게 했다가(`bind_cte_lists ()`), `finalize ()` 에서 복제본을 clear 하기 전에 자기 list 로 되돌립니다(`unbind_cte_lists ()`). leader 가 자기 트리의 CTE 를 찾도록 `XASL_STATE` 에 루트를 담았습니다.

- 위 두 질의와 같은 질의의 WITH 형태(develop 에서도 0 행): optdebug, release 모두 3회 맞는 결과. optdebug 에 `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 로 직렬 1회, 동시 4 세션 2회 돌려 결과 같고 assert, core 없음.
- CTP: <최종 CTP 결과로 채움>

## CUBRID/cubrid-testcases#4075 — TC PR

event: COMMENT

`sql/_36_guava/cbrd_28126/answers/cbrd_28126.answer` (파일 코멘트)

Case 1, 2, 5 는 `v_both` 를 두 번 읽어서, 이 PR 에서는 두 참조가 공유 CTE 하나로 바뀝니다. 그래서 answer 에서 `SUBQUERY` 아래 UNION 이 하나로 줄고, Case 1 이 보려던 CBRD-27823 모양(FROM 의 UNION 이 끝난 뒤 WHERE 부질의의 UNION 이 늦게 만든 실행기)이 사라집니다. 두 번째 참조를 같은 본문의 다른 뷰나 인라인 UNION 으로 바꿔 develop 의 모양을 지키고, 공유되는 모양은 `cbrd_27351` 쪽 케이스로 옮기는 건 어떨까요?

`sql/_13_issues/_26_2h/answers/cbrd_28247.answer` (파일 코멘트)

이 케이스 헤더는 "parallel workers under SUBQUERY shows the jobs ran" 으로 병렬 부질의 job 이 돈 것을 trace 로 보는데, 이 PR 에서는 `v_pb` 가 공유되면서 그 줄이 빠집니다. 지금 answer 로는 CTE 와 병렬 부질의 job 이 함께 도는 cached plan 재실행을 더는 보지 않습니다. `v_pb` 참조 하나를 공유되지 않는 형태로 바꿔 `parallel workers` 줄이 남게 하는 건 어떨까요?

`sql/_36_guava/cbrd_27351/cases/cbrd_27351_wrong_result.sql` (파일 코멘트)

엔진 PR 코멘트의 두 질의(병렬 스캔 worker 가 다시 실행하는 IN 부질의, hash join 입력의 스칼라 부질의)를 이 파일에 넣어 주실 수 있을까요? 이 PR head 에서는 0 행이 나오던 모양이라, 고친 뒤 회귀를 이 케이스가 잡게 됩니다. t 는 병렬 스캔이 붙을 만큼(300000 행 정도) 커야 합니다.
