# PR #8525 리뷰 코멘트 초안 (4차, 증분)

3차 코멘트는 `PR-8525-comments-r3.md`에 있다.

## 1. CUBRID/cubrid#8525

- **Target PR:** `CUBRID/cubrid#8525`
- **Commit ID:** `dc8165cb13b76352e2f1cc736ecc580910f2ee13`
- **Review Event:** `APPROVE` (2차 Request changes `6070943431`이 남긴 상태를 푼다)

### Top-level body

`2ac2d3e7cc` 이후 커밋을 확인했습니다. develop 병합으로 들어온 새 해시 조인(CBRD-28345)에서도 `hjoin_hash_key_values ()`가 키를 64비트로 결합한 뒤 32비트로 접고, runtime filter와 batch 경로가 행 경로와 같은 `mht_valhash64 ()` 값을 씁니다. `dc8165cb13` CI debug 빌드를 CS 모드로 띄워 키 타입이 다른 13쌍(SMALLINT=BIGINT, BIGINT=NUMERIC(20,2), `utf8_en_ci` 대소문자, CHAR=VARCHAR, DOUBLE `-0.0`/`0.0` 포함)을 `USE_HASH`와 `USE_NL`로 돌렸고, 병렬 probe와 직렬 batch probe 모두 `COUNT`, `SUM`이 같았습니다. `use_system_malloc=yes`로 다시 돌려도 결과가 같았습니다. CI(run 47330389538)에서는 sql 18,039건과 medium 975건이 통과했습니다.

남은 CI 실패 3건은 이번 엔진 커밋 때문이 아닙니다.
- shell `cbrd_24501_cubrid`: `_05_cubrid_dblink_ddl.answer`가 FLOAT 변환 변경(`c8bd766284`)을 따라가지 않았습니다. `#4897`에 남겼습니다.
- shell `cbrd_28491`: 엔진 수정 `2e2092fc5d` (CBRD-28491)가 이 브랜치의 develop 기준 `19d436cc48`보다 18분 늦게 들어가 head에 없고, TC만 `tc/pr-8525`에 들어와 있습니다. 다음 develop 병합 때 풀릴 것으로 보입니다.
- sql_by_cci `_36_guava/cbrd_26258/join_orderby_skip.sql`: 12-03 이후 다른 PR까지 합친 CI run 207개 중 38개에서 같은 차이(spill trace의 `reversed: true`)로 실패하고, develop TC 브랜치 run에서도 나옵니다.

---

## 2. CUBRID/cubrid-testcases-private-ex#4897

- **Target PR:** `CUBRID/cubrid-testcases-private-ex#4897`
- **Commit ID:** `41a13f7e030201e715e8b4336acdcd3a52e7d852`
- **Review Event:** `REQUEST_CHANGES`
- **Inline:** 없음 (`_05_cubrid_dblink_ddl.answer`가 이 PR의 diff에 없어 본문에 쓴다)

### Top-level body

지난번 16건과 `58773441ba`에서 다시 만드신 shell 답지들이 CI에서 통과하는 것을 확인했습니다. 그런데 `cbrd_24501_cubrid`는 답지가 하나 더 바뀝니다. 엔진 `c8bd766284` 이후 `_02_cubrid_dblink_dml_type.sql`의 `insert into type_support@srv1 (T_FLOAT) values(-3.402823467E+38)`, `values(3.402823467E+38)` 두 문장이 overflow로 실패하지 않고 `±FLT_MAX`로 들어가서, `type_support`에 행이 2개 늘어납니다. `_02` 답지는 이에 맞게 고치셨는데, 이 테이블을 복사한 `new_new_type_support`를 조회하는 `_05_cubrid_dblink_ddl.sql`의 답지는 그대로입니다. 그래서 id 5..9 대신 5..11이 나오고 `X'bb'` 행이 id 8에서 10으로 밀려, CI 두 번(run 47272606453, 47330389538) 모두 `_05_cubrid_dblink_ddl`에서 실패했습니다.

```
답지   8  X'80'  X'bb'   9  X'80'  X'aa'
결과   8  X'80'  X'aa'   9  X'80'  X'aa'  10  X'80'  X'bb'  11  X'80'  X'aa'
```

`_05_cubrid_dblink_ddl.answer`도 다시 만들어 주실 수 있을까요?

---

## 3. CUBRID/cubrid-testcases#4190

- **Target PR:** `CUBRID/cubrid-testcases#4190`
- **Commit ID:** `d792331598a10bc965d52a14ff1ccb7eb11babde`
- **Review Event:** 게시하지 않음. 3차 Approve(review `6106451204`, commit `e966954129`)가 살아 있고, 그 뒤 증분(trace 답지 43개, 주석, `cbrd_25054`)은 결과 행을 바꾸지 않으며 CI sql이 통과했다.
