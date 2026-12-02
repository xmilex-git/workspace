# PR #8525 리뷰 코멘트 초안

## 1. CUBRID/cubrid#8525

- **Target PR:** `CUBRID/cubrid#8525`
- **Commit ID:** `24facb184d398f8bc8226f5c158de879443924b3`
- **Review Event:** `REQUEST_CHANGES`

### Top-level body

1차 리뷰에서 짚었던 `pt_comparison_keeps_key ()` 파티션 프루닝, `lang_mht2str_utf8_exp ()` 역방향 2차 가중치 후행 공백, `mht_valhash ()` 이중 혼합, static 프로토타입 순서를 `37d85cef35`, `850ebca59e`, `24facb184d`가 모두 바로잡았고 CS optdebug 및 `utf8_fr_exp_ab` 실행에서도 정상 동작을 확인했습니다. 다만 `domain_hashable_resolve ()`의 새 단언문이 `COALESCE`/`NVL` 컬렉션-스칼라 바인드 조합에서 `optdebug` 클라이언트를 `SIGABRT`로 종료해 한 건 추가 수정이 필요합니다.

확인 부탁드립니다:
- `src/query/domain_rules.c:3327` 수정 후 `cubrid-testcases#4190`의 `cbrd_28060_collection_host_variable.sql`에 `COALESCE(b.s, ?)`/`NVL(b.s, ?)` 스칼라 바인드 회귀 케이스도 함께 추가해 주시면 좋겠습니다.

### Inline comments

#### 1) `src/query/domain_rules.c:3327` (`side: RIGHT`)

`domain_hashable_resolve ()`는 컬렉션과 비컬렉션 쌍을 `false`로 거르며 `37d85cef35`에서 `DB_TYPE_NULL`만 들어온다고 보고 이 단언문을 뒀습니다. 그런데 비병합 파생 테이블의 `SET`/`MULTISET`/`SEQUENCE` 열을 `COALESCE(b.s, ?)`나 `NVL(b.s, ?)`에 스칼라 호스트 변수(`1`, `'a'`)로 바인딩해 조인하면 식이 `DB_TYPE_VARCHAR` 도메인을 받아, `qo_can_hash_terms ()`와 `pt_decide_hash_list_keys ()`가 `(컬렉션, VARCHAR)` 쌍으로 이 함수를 부릅니다. `debug 빌드`에서는 시험한 10개 조합 모두 `csql`이 L3327 단언문 실패(`rc=134`, `SIGABRT`)로 종료하고(merge-base `4ebd7020f0`은 10건 모두 `rc=0`, `Cannot coerce value of domain ... to domain "character varying".`), `release 빌드`는 단언문을 건너뛰고 `false`를 반환해 정상 오류로 내려갑니다. L3327 단언문을 지우고 `false`만 반환해야 하는 것으로 보입니다.

```sql
CREATE TABLE tb_set (id INT, s SET OF INT);
INSERT INTO tb_set VALUES (1, {1, 2}), (2, {3, 4});
PREPARE p FROM 'SELECT /*+ ORDERED USE_NL */ a.id FROM tb_set a JOIN (SELECT s FROM tb_set LIMIT 2) b ON a.s = COALESCE(b.s, ?)';
EXECUTE p USING 1;
```

---

## 2. CUBRID/cubrid-testcases#4190

- **Target PR:** `CUBRID/cubrid-testcases#4190`
- **Commit ID:** `f3c2d655cdba84ffae061b22e1d4781e25742ce0`
- **Review Event:** `COMMENT`

### Top-level body

1차 리뷰에서 요청한 `cbrd_28060_subquery_cache_collection.answer_cci` 재생성(`9db8e38df5`), `cbrd_28060_memoize.sql`의 `SHOW TRACE` 검증 추가(`71f48001f4`), 숫자/날짜 파티션 프루닝 및 컬렉션-NULL 바인드 회귀 TC 추가를 확인했습니다. `gha-ci` run `45761850260`에서 `test_sql` (17,967건), `test_sql_by_cci` (17,967건), `test_medium` (975건)이 모두 통과합니다.

엔진 PR `#8525`의 `domain_rules.c:3327` 수정과 함께 `cbrd_28060_collection_host_variable.sql`에 `COALESCE(b.cb, ?)`/`NVL(b.cb, ?)` 스칼라 바인드 회귀 케이스를 추가해 주시면 바로 승인하겠습니다.

### Inline comments

#### 1) `sql/_36_guava/cbrd_28060/cases/cbrd_28060_collection_host_variable.sql:90` (`side: RIGHT`)

Case 4는 `b.cb - ?`에 `NULL` 바인드만 검증합니다. 엔진 PR `#8525`의 `domain_rules.c:3327` 수정과 함께 아래처럼 `COALESCE(b.cb, ?)`/`NVL(b.cb, ?)`에 스칼라 값(`1`, `'a'`)을 바인딩하는 케이스(`ORDERED USE_NL` 및 `USE_HASH`)도 같이 넣는 것은 어떨까요?

```sql
prepare st_coal from 'SELECT /*+ ORDERED USE_NL NO_PARALLEL_SUBQUERY */ a.ca FROM t_multiset_int a JOIN (SELECT cb FROM t_multiset_int LIMIT 3) b ON a.cb = COALESCE(b.cb, ?) ORDER BY 1';
execute st_coal using 1;
deallocate prepare st_coal;
```

---

## 3. CUBRID/cubrid-testcases-private-ex#4897

- **Target PR:** `CUBRID/cubrid-testcases-private-ex#4897`
- **Commit ID:** `f7edad160aa53545a43ff94b2d284b1192c6db91`
- **Review Event:** `REQUEST_CHANGES`

### Top-level body

추가된 `shell/_40_guava/cbrd_28060/` 4개 디렉터리(`trailing_space`, `locale`, `result_cache`, `float_loaddb`)는 `gha-ci` run `45761850260` (`test_shell` shards 15, 19, 20, 24)에서 모두 통과했고, `cbrd_27744_sa`와 `apis_1125` 실패는 다른 PR과 `develop` 런에서도 반복되는 flake입니다. 다만 로컬 컨테이너 `just ctp shell` A/B 비교에서 아래 두 기존 TC가 merge-base(`4ebd7020f0`)에서는 통과(2/2 OK)했지만 PR head(`24facb184d`)에서는 실패(0/2 OK)해 답지 갱신이 필요합니다.

1. `shell/_06_issues/_26_2h/cbrd_27361/cases/{batch_agg.answer,batch_serial.answer}` (L342, L350): 엔진 PR의 `numeric_round_quotient_to_real ()`가 `7000 / 7.0` (`NUMERIC -> DOUBLE`)을 `1.000000000000000e+03`(merge-base `9.999999999999999e+02`)으로 계산하면서 `batch_agg.sql` L85-86 결과가 `7000 / 73493527`, `0 / NULL`에서 `7001 / 73500527`, `1 / 7000`으로 바뀌어 두 답지 갱신이 필요합니다.
2. `shell/_06_issues/_16_2h/cbrd_20510/cases/{plandump1.answer,plandump2.answer}` (L24): 엔진 PR이 `XASL_CACHE_ENTRY`에서 `param_compares`, `n_param_compares`를 제거해 `Usage Percent`가 `0.02%`에서 `0.01%`로 줄었습니다. 답지 갱신이 필요하며, 최신 `develop`의 `59e357e086` (`CBRD-28032`)이 `src/query/xasl.h`에 필드를 추가했으니 `develop` 병합 시 `0.01%` 유지 여부를 한 번 더 확인해 주시면 좋겠습니다.
