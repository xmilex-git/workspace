# PR #8603 게시용 리뷰 코멘트

## 1. CUBRID/cubrid#8603 (엔진)

- 이벤트: APPROVE
- commit_id: `f5e605f9831b63a3bfa15c3eb6479717de5f45e0`

### Top-level

파티션을 옮길 때 `qexec_reset_regu_variable ()` 이 `arithptr->pred` 아래 열 캐시까지 비우는 것을 확인했습니다. develop(`5755e1c95`) debug 빌드는 TC #4291 의 첫 질의에서 assert 로 내려가고, 이 PR 의 debug 빌드는 JIRA 재현 꼴 모두 같은 정의의 일반 테이블과 결과가 같습니다(`case when b = 1 ...` 286, `(x.a + 1 = -1) is null` 60600).

### Inline

없음

## 2. CUBRID/cubrid-testcases#4291 (TC)

- 이벤트: APPROVE
- commit_id: `78dcd002a55159948b06b04c962b65eb121c7901`

### Top-level

develop debug 빌드는 Case 1 의 첫 질의에서 서버가 assert 로 내려가 NOK 이고, 이 PR 의 debug 빌드에서는 OK 입니다. JIRA 에 11-18, 11-19 에 더해진 두 꼴은 TC 에 없는데, 이 PR 빌드에서 둘 다 정답(60600, 286)이 나오니 Case 로 더하는 것은 어떨까요? 11-18 꼴은 JIRA 에 적힌 대로 새 세션의 첫 질의일 때 develop 에서 틀립니다.

```sql
select sum(x.id) from fzp x where (x.a + 1 = -1) is null;               -- 60600
select count(*) from zp where (case when b = 1 then 1 else 0 end) = 1;  -- 286
```

### Inline

없음
