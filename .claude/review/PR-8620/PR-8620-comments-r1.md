# PR #8620 리뷰 코멘트 초안 (게시 완료)

## 1. Engine PR: `CUBRID/cubrid#8620`
- **Target commit_id:** `ea498226f869c7871dd4fcc760abd175064e0af5`
- **Review event:** `REQUEST_CHANGES`

### Top-level comment body
통계 기반으로 group-by placement 대상을 고르는 구조와 `NO_PUSH_GROUP_BY` 힌트 구성을 확인했고, `optdebug` 빌드에서 `cubrid-testcases#4310` 35건과 `use_system_malloc=yes` 점검까지 통과했습니다. 다만 외부 조인 앞 다중 테이블 축약, `CAST` 반올림 자리올림, `orderby_for` 누락, `MONETARY`/`DOUBLE` 대표값 치환 등 4건의 버그가 재현되어 인라인으로 남깁니다.

확인 부탁드립니다:
- 위 4건 수정 후 최신 HEAD에서 `/run all` CI를 다시 실행해 주세요.
- JIRA(`CBRD-28183`) 본문과 `design.md`가 아직 플래너 비용 비교(`qo_gbp_plan_cost`) 기준으로 적혀 있어 통계 휴리스틱 구현과 맞추는 편이 좋아 보입니다.
- PR 본문에 적힌 대로 `CBRD-28181`(`#8663`) 선병합 뒤 파생 테이블에 `PT_SELECT_INFO_GBY_ORDER_FREE`를 마킹할 때 본 PR 후속 처리도 함께 확인 부탁드립니다.
- `cubrid-testcases-private-ex#5000`은 현재 Draft에 변경 파일이 0건인데, 32K/shell 케이스를 넣을 예정인지 닫을 예정인지 알려주세요.

### Inline comments

#### 1) `src/optimizer/rewriter/query_rewrite_select.c:6827` (`side: "RIGHT"`)
`qo_gbp_transform`이 집합 `C`에 테이블을 2개 이상 묶을 때 첫 `spec` 자리에 `dspec`을 두고 나머지 `C` 항목을 `FROM`에서 뺍니다. 이때 뒤에 남은 `LEFT OUTER JOIN` `spec`의 `info.spec.location`과 `on_cond`의 `location`을 새 `FROM` 위치로 고치지 않아 `query_graph.c:2829`(`QO_ASSERT`)가 `qo_abort()`로 빠집니다. `debug`/`optdebug`/`release` 빌드 모두 `l, o, c LEFT OUTER JOIN n` 형태가 `2e67e1d94`에서는 5행을 돌려주지만 이 PR(`ea498226f8`)에서는 `ERROR: Outer join query optimization failed.`로 실패합니다. `FROM` 축약 뒤 남은 `spec`과 `on_cond`의 `location`을 다시 매겨야 하는 것으로 보입니다.

#### 2) `src/optimizer/rewriter/query_rewrite_select.c:5458` (`side: "RIGHT"`)
`qo_gbp_exact_digits`가 `PT_CAST`를 정수부 자릿수(`p1 - s1 <= *prec - *scale`)만으로 통과시킵니다. 소수부가 줄면서 반올림 자리올림이 나면 `999.99`(`NUMERIC(5,2)`)를 `NUMERIC(3,0)`이나 `NUMERIC(4,1)`로 바꿀 때 `1000`(정수 4자리)이 되어 overflow가 납니다. 바깥 `WHERE`에서 걸러지는 행에 `999.99`가 있을 때 `2e67e1d94`에서는 `'A' | 1000`이 나오지만 이 PR(`ea498226f8`)에서는 모든 빌드에서 `ERROR: Data overflow on data type "numeric".`이 납니다. `s1 > *scale`일 때 `p1 - s1 + 1 <= *prec - *scale`을 요구하거나 거부해야 하지 않나요?

#### 3) `src/optimizer/rewriter/query_rewrite_select.c:5876` (`side: "RIGHT"`)
`qo_gbp_analyze`, `qo_gbp_needed_columns`, `qo_gbp_transform`이 `having`과 `order_by`만 걷고 `query->info.query.orderby_for`를 보지 않습니다. `ORDER BY 2 DESC FOR ORDERBY_NUM() <= 5 AND o.cust_id > 0`은 `2e67e1d94`에서 5행을 돌려주지만 이 PR(`ea498226f8`)에서는 `[o].[cust_id]`가 남아 `ERROR: Execute: Internal error- reporting semantic error.`가 나고, `... AND sum(o.amount) > 0`은 `6885`행이 `PT_SELECT_INFO_HAS_AGG`를 지워 `Semantic` 오류 대신 `(NULL, NULL)` 1행을 돌려줍니다. `orderby_for`도 함께 검사·치환하거나 단순 제한 외에는 건너뛰는 편이 좋아 보입니다.

#### 4) `src/optimizer/rewriter/query_rewrite_select.c:5476` (`side: "RIGHT"`)
`PT_IS_NUMERIC_TYPE`(`parse_tree.h:133-141`)에 `PT_TYPE_MONETARY`와 `PT_TYPE_DOUBLE`이 들어 있어 `qo_gbp_is_image_equal`이 참을 돌려줍니다. CUBRID는 `MONETARY`를 통화 단위 없이 액수만 비교하고 `-0.0`과 `0.0`도 같게 보므로, `id=1..50`(`cust_id=2`, `$10`, `-0.0`)과 `id=51..100`(`cust_id=1`, `\10`, `0.0`)에 `MIN`/`MAX`를 실행하면 `2e67e1d94`와 `NO_PUSH_GROUP_BY`에서는 `$10.00`과 `-0.0`이, 이 PR에서는 `\10.00`과 `0.0`이 나옵니다. `qo_gbp_is_image_equal`에서 `PT_TYPE_MONETARY`, `PT_TYPE_FLOAT`, `PT_TYPE_DOUBLE`을 빼는 것은 어떨까요?

#### 5) `src/optimizer/rewriter/query_rewrite_select.c:5570` (`side: "RIGHT"`)
`NIT:` `ea498226f8`에서 `sum_digits`가 빠지면서 `prec`/`scale`이 쓰기 전용 변수로 남았습니다. 같은 파일에서 `5`/`10`/`19`(5379-5385행)는 `DB_SMALLINT_PRECISION`/`DB_INTEGER_PRECISION`/`DB_BIGINT_PRECISION`(`dbtype_def.h:651-657`)을 쓰고, 전방 선언 목록(5157-5187행)에 `qo_gbp_exact_digits`/`qo_gbp_widen_sum_arg` 보완 및 `qo_gbp_is_connected`/`qo_gbp_is_candidate` 순서 맞춤, `6677-6678`행의 사본 주석 정리를 함께 보면 좋겠습니다.

#### 6) `src/optimizer/rewriter/query_rewrite.c:736` (`side: "RIGHT"`)
`NIT:` `4d111b734c`에서 플래너 비용 비교가 빠졌는데 주석이 여전히 `"the planner can cost it as it is"`로 남아 있습니다.

---

## 2. TC PR: `CUBRID/cubrid-testcases#4310`
- **Target commit_id:** `dab87e8b95722b63d64faf99aa0afa1aaca8ef8d`
- **Review event:** `REQUEST_CHANGES`

### Top-level comment body
엔진 PR `#8620`(`ea498226f8`) 로컬 `optdebug` 빌드 기준 CTP 35건 통과를 확인했고, 기준선(`2e67e1d94`)에서는 플랜/trace 차이로 `cbrd_24252_31`과 `cbrd_28183` 2건만 실패해 데이터 행 차이는 없었습니다. 답변 파일 권한 수정과 엔진 수정 이후 회귀 케이스 보강을 부탁드립니다.

### Inline comments

#### 1) `sql/_36_guava/cbrd_28183/answers/cbrd_28183.answer:1` (`side: "RIGHT"`)
`NIT:` 파일 권한이 실행 비트(`100755`)로 들어가 있어 `100644`로 바꾸는 것이 좋겠습니다.

#### 2) `sql/_36_guava/cbrd_28183/cases/cbrd_28183.sql:114` (`side: "RIGHT"`)
엔진 PR `#8620`에서 외부 조인 앞 다중 테이블 축약, `NUMERIC CAST` 반올림 자리올림, `ORDER BY ... FOR ORDERBY_NUM() ... AND` 조건, `MONETARY`/`DOUBLE` `MIN`/`MAX` 케이스 수정이 반영되면 해당 회귀 케이스도 함께 추가하는 것은 어떨까요?
