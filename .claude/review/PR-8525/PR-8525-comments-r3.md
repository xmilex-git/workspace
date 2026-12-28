# PR #8525 리뷰 코멘트 초안 (3차, 증분)

## 1. CUBRID/cubrid#8525

- **Target PR:** `CUBRID/cubrid#8525`
- **Commit ID:** `2ac2d3e7cced2da57031907d9886b4123ad89dd1`
- **Review Event:** `COMMENT`

### Top-level body

`24facb184` 이후 커밋 12개를 확인했습니다. `955d513cc`로 `COALESCE (b.s, ?)`, `NVL (b.s, ?)`에 `1`, `'a'`를 바인딩하는 6가지 조합이 debug 빌드에서 이제 `Cannot coerce value of domain "set" to domain "character varying".`로 끝나고, `49ab94740` 이후 `SET (INT)`와 `SEQUENCE (NUMERIC (10, 2))` 조인은 HASH JOIN, HASH LIST SCAN, NL 모두 2행으로 같습니다. 이번 커밋들에서 더 고칠 곳은 찾지 못했습니다. `2ac2d3e7c` debug 빌드에서 `tc/pr-8525`(`07e4072da`)로 sql 17,958건과 medium 975건이 모두 통과했고, `use_system_malloc=yes`로 다시 돌린 smoke도 결과가 같았습니다.

확인 부탁드립니다:
- 지금 head는 develop과 충돌해서 CI가 돌지 않았습니다. 충돌하는 develop 커밋 가운데 `6f5ac7a9f9` (CBRD-28289)는 고정 NUMERIC의 헤더에 자릿수를 싣고 `db_get_numeric_precision_and_scale ()`의 인자를 바꿨고, `3a15f089f9` (CBRD-28181)는 hash GROUP BY의 넘친 그룹을 해시로 파티션에 나눕니다. develop을 병합하신 뒤 `numeric_db_value_hash ()`와 hash GROUP BY의 파티션 선택이 이 PR의 64비트 해시와 맞는지 봐 주시고 `/run all` 결과를 올려 주실 수 있을까요?

---

## 2. CUBRID/cubrid-testcases#4190

- **Target PR:** `CUBRID/cubrid-testcases#4190`
- **Commit ID:** `07e4072da7b75a1923dcb433dd16283977fe7527`
- **Review Event:** `APPROVE`

### Top-level body

요청드린 `COALESCE`/`NVL` 스칼라 바인드 케이스(`cbrd_28060_collection_host_variable.sql` Case 6, 7)와 원소 타입이 다른 두 컬렉션 케이스, `LIKE ESCAPE` 케이스가 들어간 것을 확인했습니다. 64비트 해시에 맞춰 고친 파티션 TC 30건도 원래 확인하던 파티션 결과를 그대로 확인합니다. 엔진 `2ac2d3e7c` debug 빌드에서 이 브랜치로 sql 17,958건과 medium 975건이 모두 통과했습니다. 엔진 PR이 develop을 병합하면서 답지가 다시 바뀌면 그때 한 번 더 보겠습니다.

---

## 3. CUBRID/cubrid-testcases-private-ex#4897

- **Target PR:** `CUBRID/cubrid-testcases-private-ex#4897`
- **Commit ID:** `f7edad160aa53545a43ff94b2d284b1192c6db91`
- **Review Event:** `REQUEST_CHANGES`

### Top-level body

엔진 `2ac2d3e7c`가 값 해시를 64비트로 바꾸면서 `mht_valhash ()`가 고르는 HASH 파티션이 달라졌습니다. 그래서 파티션 이름이나 파티션별 행 수, unload 순서를 답지에 적어 둔 아래 14건이 `2ac2d3e7c` debug 빌드에서 실패합니다. `24facb184` CI(run 45761850260)에서는 모두 통과하던 케이스입니다. 예를 들어 `bug_bts_11407`은 `insert into t1 values (2,2)` 뒤에 `select * from t1__p__p0`가 `There are no results`를 냅니다. 행이 이제 `p1`에 들어가기 때문입니다.

- `_06_issues/_14_1h/bug_bts_11407`
- `_06_issues/_14_1h/bug_bts_10794_2`
- `_06_issues/_13_1h/bug_bts_9771`
- `_06_issues/_13_2h/bug_bts_11093`
- `_01_utility/_18_unloaddb/itrack_10010`
- `_35_cherry/issue_21654_server_side_loaddb/loaddb_CS/_01_utility/_18_unloaddb/itrack_10010`
- `_26_apricot_qa/_03_performance/_04_partition_enhancement/_00_promote_01`
- `_35_cherry/issue_21654_server_side_loaddb/loaddb_CS/_26_apricot_qa/_03_performance/_04_partition_enhancement/_00_promote_01`
- `_35_cherry/issue_21654_server_side_loaddb/partition_tbls`
- `_37_elderberry/cbrd_23889_partition_loaddb`
- `_30_banana_qa/issue_13637_show_index_header/_02_partition`
- `_30_banana_qa/issue_13637_show_index_header/_03_index_types`
- `_32_features_930/issue_12506_show_heap_header/_03_partition_basic`
- `_38_fig/cbrd_24916_check_index_ovfps`

지난번에 말씀드린 `cbrd_27361`(`batch_agg.answer`, `batch_serial.answer`)과 `cbrd_20510`(`plandump1.answer`, `plandump2.answer`)도 아직 그대로라 같은 차이로 실패합니다. 16건 답지를 함께 다시 만들어 주실 수 있을까요? 이 중 행 위치를 확인하려던 케이스는 `#4190`에서 하신 것처럼 값을 바꿔 원래 확인하던 파티션 결과를 지키는 편이 좋겠습니다.
