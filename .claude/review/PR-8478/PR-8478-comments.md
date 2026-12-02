# PR #8478 게시용 리뷰 코멘트

게시 전 확인용. 사용자 승인 뒤에만 GitHub 에 올린다.

## 1. CUBRID/cubrid#8478 (엔진)

- 이벤트: APPROVE
- commit_id: `47cf0d54bf2be94e585562aa7a2b63c4cfab7572`

### Top-level

`db_width_bucket_calculate_numeric ()` 의 두 커밋을 head(`47cf0d54b`) 기준으로 읽고 돌려 봤습니다. merge-base(`6a54287e7`) debug 빌드는 `cbrd_28024` Case 1 첫 질의에서 `cub_server` 가 SIGFPE 로 죽고(core 1개), 이 PR 빌드는 3 을 돌려줍니다. 값 0..149, 범위 1..150, 버킷 수 18종(2~2147483646)을 정수 계산 `(v*k) div n + 1` 과 대조하면(BIGINT·NUMERIC(12,2), 오름·내림 각 203,850 호출) 불일치가 merge-base 560건, 이 PR 510건이고 모두 버킷 수 2000 이상에서 한 칸 낮은 값입니다. 본문 "남은 것" 에 적으신 부류이고, 버킷 수 1000 이하에서는 두 빌드 모두 0건입니다.

확인 부탁드립니다.
- JIRA CBRD-28024 본문이 `Specification Changes: None`, `Implementation: TBD` 로 남아 있습니다. PR 본문의 AS-IS/TO-BE 네 줄과 경계값 변화, 그리고 내림차순 판정 수정(커밋 2)을 JIRA 본문에도 옮겨 주시면 좋겠습니다.

### Inline

없음.

## 2. CUBRID/cubrid-testcases#4127 (TC)

- 이벤트: APPROVE
- commit_id: `c4a817c06ac867322ca61cd52691a2783e5a9b88`

### Top-level

`cbrd_28024` 는 merge-base(`6a54287e7`) debug 빌드에서 NOK(서버 SIGFPE, core 1개), 엔진 PR(`47cf0d54b`) 빌드의 gha-ci `test_sql` 에서 OK 인 것을 확인했습니다.

### Inline

**`sql/_13_issues/_26_2h/cases/cbrd_28024.sql:49`** (RIGHT)

엔진 PR 본문은 경계값 변화도 TC 에 더했다고 적혀 있는데 여기에는 그 질의가 없습니다. `WIDTH_BUCKET (CAST (1 AS BIGINT), 0, 3, 3000)` 은 merge-base debug 빌드에서 1000, 엔진 PR debug 빌드에서 1001 입니다. Case 3 에 이 질의를 더하는 것은 어떨까요?

```sql
select width_bucket (cast (1 as bigint), 0, 3, 3000) as wb_boundary;
```

## 3. CUBRID/cubrid-testcases-private-ex#4828

리뷰 없음 (변경 파일 없음).
