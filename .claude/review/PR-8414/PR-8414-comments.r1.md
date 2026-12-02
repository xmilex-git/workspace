# PR #8414 게시용 리뷰 코멘트

게시 전 확인용. 사용자 승인 뒤에만 GitHub 에 올린다.

## 1. CUBRID/cubrid#8414 (엔진)

- 이벤트: COMMENT
- commit_id: `e604c3c69c35775d59ec819a93689938928016a0`

### Top-level

해시 리스트 스캔·해시 조인·CONNECT BY 변경을 head(`e604c3c69`) 기준으로 읽고 돌려 봤습니다. 타입 10개(SMALLINT, INT, BIGINT, NUMERIC(38,0)/(38,2)/(18,2)/(30,20)/(38,-5), 부동 NUMERIC, DOUBLE)를 서로 짝지어 해시를 쓰는 질의와 쓰지 않는 질의 768쌍을 비교했는데, 이 PR 의 debug·release 빌드는 모두 같은 결과이고 merge-base(`98b892cf4`) debug 빌드는 62쌍이 다릅니다(해시 리스트 스캔 54, 해시 조인 8). 같은 타입·scale 키의 명령어 수(release, NUMERIC(15,2) 1,048,576행, 3회 중앙값)는 해시 리스트 스캔 +0.02%, 해시 조인 +0.13% 였습니다.

확인 부탁드립니다.
- gha-ci `test_sql` 이 `sql/_36_guava/cbrd_27505` 하나로 NOK 입니다. 이 PR 이 `qo_hq_is_inexact_numeric_pair ()` 가드를 지워 Case 23 의 `hs_nl`·`hs_nq` 가 해시 리스트 스캔을 쓰는데, 답지는 단일 테이블 플랜입니다. 자세한 내용은 CUBRID/cubrid-testcases#4043 에 남겼습니다. 답지를 고친 뒤 `/run sql` 을 다시 돌려 주세요.
- shell NOK 3건(`bug_bts_9491`, `cbrd_20149_filter`, `_01_compatible_check_01`)은 다른 PR 실행에서도 떨어지는 케이스라 이 PR 과 무관해 보입니다.

### Inline

**`src/parser/xasl_generation.c:7305`** (RIGHT)

NIT: `cost a scan over such a pair a tenth more instructions` 는 측정값이라 코드가 바뀌면 맞지 않게 됩니다. 수치는 PR 본문에 있으니 주석에서는 "변환이 비용만 든다"까지만 남기는 것은 어떨까요?

## 2. CUBRID/cubrid-testcases#4043 (TC)

- 이벤트: REQUEST_CHANGES
- commit_id: `7cf57bdbb01e3d0321364c63b70fc48e804fe1f9`

### Top-level

`cbrd_27798` 은 merge-base(`98b892cf4`) debug 빌드에서 NOK, 엔진 PR(`e604c3c69`) debug 빌드에서 OK 인 것을 확인했습니다. `_13_issues/_26_2h` 111개도 엔진 PR 빌드에서 모두 OK 입니다.

그런데 엔진 PR 이 CONNECT BY 의 NUMERIC PRIOR 가드를 지우면서 기존 `sql/_36_guava/cbrd_27505/cases/cbrd_27505.sql` 의 Case 23 이 바뀝니다. `hs_nl`(NUMERIC(14,0) = NUMERIC(18,4))과 `hs_nq`(NUMERIC(38,0) = NUMERIC(38,-5))의 CONNECT BY 가 이제 해시 리스트 스캔을 써서 `show trace` 2곳이 답지와 다릅니다. gha-ci run 43186696567 의 `test_sql` 이 이 케이스로 NOK 이고, 로컬에서도 같습니다.

```
-      SCAN (table: dba.hs_nl), (heap time: ?, fetch: ?, ioread: ?, readrows: ?, rows: ?)
+      SCAN (hash temp(m), build time: ?, time: ?, fetch: ?, ioread: ?, readrows: ?, rows: ?)
```

이 브랜치에서 `cbrd_27505.answer` 의 두 trace 와 Case 23 의 제목 `(single table plan)` 을 함께 고쳐야 하는 것으로 보입니다.

### Inline

**`sql/_13_issues/_26_2h/cases/cbrd_27798.sql:100`** (RIGHT)

이 질의는 sql_by_cci 에서 NOK 입니다(run 43186696567 shard 03). `k` 가 부동 NUMERIC 이라 CCI 드라이버가 `-9.007199e+15`, `1.234568e+31` 로 찍어 `.answer` 와 다릅니다. 같은 날 다른 PR 의 sql_by_cci 에서 떨어진 20건에는 이 케이스가 없습니다. `cbrd_27798.answer_cci` 를 더하거나 `k` 를 고정 NUMERIC 으로 CAST 해서 찍는 것은 어떨까요?

## 3. CUBRID/cubrid-testcases-private-ex#4750

리뷰 없음 (변경 파일 없음).
