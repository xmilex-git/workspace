---
status: accepted
date: 2026-12-24
---

# 플랜 캐시를 꺼도 문장은 켰을 때와 같은 컴파일로 실행한다: 계획을 서버에 두지 않을 뿐이다

`max_plan_cache_entries=0`이면 실행이 이미 타입을 정하고 다시 쓴 트리에 값을 넣고 타입을 한 번 더 정했다(`db_execute_and_keep_statement_local_internal ()`). 두 번째 타입 결정은 첫 번째가 정한 타입과 뺀 컬럼을 그대로 이어받아 틀린 결과, csql 비정상 종료, 정상 문장의 오류를 냈다(CBRD-29394).

## 결정

1. **준비할 수 있는 SELECT, INSERT, UPDATE, DELETE, MERGE는 컴파일한 트리의 사본을 그대로 실행한다.** 값은 호스트 변수로 서버에 보낸다. 사본인 이유는 XASL을 만들 때 트리가 바뀌기 때문이다. 원본을 그대로 쓰면 CTE가 있는 문장의 두 번째 실행이 `parser_generate_xasl_post ()`의 assert에 걸린다.
2. **값의 타입이 바뀌면 드라이버 세션은 그 타입으로 다시 컴파일한다.** 캐시를 켰을 때와 같다(`db_needs_bind_signature_plan ()`).
3. **CREATE TABLE ... AS SELECT는 원본 트리를 실행하고, SET과 DO 같은 나머지 문장은 지금처럼 값을 넣어 계산한다.**
4. **캐시를 껐을 때만 되던 문장은 기본 설정과 같은 오류를 낸다**(사용자 결정, 2026-12-24). 예: `prepare c from 'with t as (select a, ? x from d1 where a < ?) select x, count (*) from t group by x having count (*) >= ?'`는 `can not be a GROUP BY column` 오류가 된다.

## Considered Options

- **서버가 이 문장만 쓰는 캐시 항목을 둔다**: 기각. 항목은 SHA1로 세션들이 나누어 쓰므로 한 문장만의 항목은 새 장치가 필요하다.
- **실행마다 SQL 문장에서 값과 함께 다시 컴파일한다**: 기각. 실행마다 파싱과 이름 찾기까지 되풀이한다.
