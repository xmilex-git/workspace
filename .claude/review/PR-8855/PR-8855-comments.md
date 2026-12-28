# PR 8855 post-ready comments

## CUBRID/cubrid#8855 (engine)

- review event: REQUEST_CHANGES
- commit_id: ec6a16d5fc2a122bc16b534693139fcbb26b4fd7

### top-level

JIRA Repro Q1~Q5 를 develop merge-base 와 이 PR 빌드(optdebug, CS 모드)에서 돌려 봤습니다. develop 에서는 5개 모두 틀리고, 이 PR 에서는 5개 모두 Expected Result 대로 나옵니다. 정수, DOUBLE, 문자열 상수와 바인딩처럼 최적화가 남아야 하는 경우도 두 빌드의 plan 이 같습니다.

확인 부탁드립니다
- 아래 인라인에 적은 FLOAT/DOUBLE 컬럼 경우를 이 PR 에서 같이 고치면, JIRA 본문의 원인과 수정 절, 그리고 TC #4594 에도 이 경우를 넣어 주시면 좋겠습니다.

### src/optimizer/rewriter/query_rewrite_term.c:1885 (RIGHT)

`qo_reduce_equality_terms ()` 는 이 함수가 `true` 를 주면 다른 조건의 컬럼을 상수로 바꿉니다. 그런데 식이 FLOAT/DOUBLE 이면 `default` 에서 상수를 보지 않고 `true` 를 줘서, FLOAT 에 다 들어가지 않는 정수 상수가 컬럼 자리에 들어갑니다.
```sql
create table tf (id int primary key, f float); insert into tf values (1, 16777216);
select f, id from tf where f = 16777217 and f <> 16777216;
-- 기대 0행, 이 PR optdebug/release 모두 1행 (rewritten: where 16777217<>16777216 and tf.f= ?:0)
```
DOUBLE 컬럼 = 9007199254740993 도 같습니다. develop 에서도 나오는 결과지만, 이 PR 이 세운 자릿수 규칙을 상수 쪽에 그대로 적용하면 되는 같은 함수의 나머지 절반이라 이 PR 에서 함께 고쳐야 하는 것으로 보입니다. 상수 타입으로 판정하면 `f = 1000` 도 최적화가 빠지고, 상수 값이 FLOAT/DOUBLE 로 바뀌어도 같은 값인지 보면 그 경우는 남습니다.

### src/optimizer/rewriter/query_rewrite_term.c:1876 (RIGHT)

NIT: 같은 값이 `dbtype_def.h` 에 `DB_INTEGER_PRECISION`, `DB_BIGINT_PRECISION` 으로 있고 `query_rewrite_select.c` 도 이 상수를 쓰는데, 아래 NUMERIC 줄의 `DB_MAX_NUMERIC_PRECISION` 처럼 맞추면 어떨까요?
```suggestion
      digits = DB_INTEGER_PRECISION;
```

### src/optimizer/rewriter/query_rewrite_term.c:1879 (RIGHT)

NIT: 위와 같습니다.
```suggestion
      digits = DB_BIGINT_PRECISION;
```

## CUBRID/cubrid-testcases#4594 (TC)

- review event: COMMENT
- commit_id: 89a547462a126a5efb585b4679c2a8ba43b4cd3f
- 기존 요청(soheejung-cs 님의 위치, 머리 블록, Case 라벨, 1002 설명 / Greptile 의 `st2` 뒤 `show trace`)은 다시 쓰지 않음.

### top-level

엔진 PR 에 FLOAT/DOUBLE 컬럼에서 상수 치환으로 틀린 행이 나오는 경우를 남겼습니다. 엔진에서 그 경우를 고치면 `select f, id from tf where f = 16777217 and f <> 16777216` (FLOAT 컬럼에 16777216 저장, 기대 0행) 같은 케이스를 이 TC 에 추가하는 것은 어떨까요?

### sql/_36_guava/cbrd_28449/cases/cbrd_28449.sql:16 (RIGHT)

NIT: 머리 주석 16, 18행에 `;` 가 있는데, CTP 가 `;` 로 문장을 나누니 `/** */` 머리 블록으로 옮기실 때 같이 빼 주시면 좋겠습니다.

## cubrid-testcases-private-ex#5302

리뷰 없음 (develop 대비 변경 파일 0).
