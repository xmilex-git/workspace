# PR #5391 comments

## CUBRID/cubrid-testcases#5391

- event: APPROVE
- commit_id: `eeef590706f30dd30cddade48e6553ce236bd6fe`

### top-level

이 TC 를 수정 직전(a9940d6)과 develop(2c4a5ae) 빌드에서 돌려 봤습니다.

수정 전 release 에서는 3회 모두 Case 1 ~ 10 이 답지와 다르고, 다른 블록 수도 본문의 표와 같습니다. 수정 전 debug 는 Case 1 에서 `db_get_int`, `db_get_numeric_precision` assert 로 서버가 멈춥니다. develop 에서는 debug(3회)와 release(1회), `sql_by_cci` 가 모두 통과합니다.

Case 8 에 대조군 한 쌍을 제안드리고, 나머지는 주석 문구입니다.

### `sql/_13_issues/_26_2h/cases/cbrd_27580.sql:139`

이슈에 첨부된 test.md 의 Case 8(조인에서 하한과 상한의 타입 구성이 같은 경우)이 빠져 있습니다. 아래 한 쌍을 대조군으로 넣는 것은 어떨까요?

```sql
select /*+ ordered use_nl */ o.k, t.g, t.a from t_outer o, t_base t force index (i_base_ga) where t.g = 2.0 and t.a between o.i and 40 order by 1, 2, 3;
select /*+ ordered use_nl */ o.k, t.g, t.a from t_outer o, t_base t where t.g = 2.0 and t.a between o.i and 40 using index none order by 1, 2, 3;
```
이 자리에 넣어 돌려 보면 두 질의의 결과가 a9940d6 release 와 develop 2c4a5ae(debug, release)에서 모두 같고, 다른 블록은 바뀌지 않습니다.

### `sql/_13_issues/_26_2h/cases/cbrd_27580.sql:140`

NIT: 이 설명은 수정 전 동작입니다. 지금 develop 은 값이 아니라 타입으로 정해서(`domain_key_rule`), INT 컬럼에 오는 DOUBLE 은 모든 outer 행에서 DOUBLE 로 남습니다. "before the fix" 를 붙이면 어떨까요? 21행의 Case 8 설명도 같습니다.

### `sql/_13_issues/_26_2h/cases/cbrd_27580.sql:16`

NIT: `10` 과 `10.5`, `40` 과 `40.5` 는 다른 값이라 "other types of the same values" 와 맞지 않습니다. 66행 라벨처럼 "executed with values of other types" 는 어떨까요?
