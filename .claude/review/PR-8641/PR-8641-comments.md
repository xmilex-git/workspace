# PR #8641 게시용 리뷰 코멘트

## 1. CUBRID/cubrid#8641 (엔진)

- 이벤트: COMMENT
- commit_id: `792ba31e246f1086b51f712d80790978bd0d9887`
- 문제 자리(`scan_next_index_scan ()` 의 `S_GO_BACKWARD` 분기)는 diff 밖이라 top-level 로 둔다.

### Top-level

이슈 재현과 semi, anti, HASH 파티션 inner, NL + LIMIT, `limit 1` 상관 부질의는 PR debug 빌드(CS)에서 누수 없이 돌고, merge-base `3f11aeb26` 에서는 TC 가 `amount = 5244` 로 멈추는 것을 확인했습니다.

그런데 본문 표의 MIN/MAX 는 인덱스가 covering 이 아니면 같은 원인으로 아직 샙니다. covering 스캔은 `key_limit_upper = 1` 로 첫 키에서 키를 정리하고 끝나지만, covering 이 아닌 MIN/MAX 전용 스캔은 키 범위 중간에서 `S_GO_BACKWARD` 로 넘어가고, `scan_next_index_scan ()` 이 키를 정리하지 않은 채 `curr_keyno = -1` 로 되돌려 다음 열기가 `db_make_null` 로 덮습니다.

```sql
-- TC 의 k14y (b, a) 인덱스
select min(y.b), max(y.b) from k14y y where y.b in (1, 2, 3) and y.d >= 0;
```

PR debug 빌드와 merge-base debug 빌드 모두 이 요청 끝에서 resource tracker abort 가 납니다(`object_primitive.c:9798` midxkey 버퍼 12건). develop 에도 있는 동작이라 이 PR 이 만든 것은 아닙니다. `scan_get_index_oidset ()` 의 `curr_keyno == -1` 분기에서 덮기 전에 정리하면 두 경로가 함께 막힐 것으로 보이는데, 이 PR 에서 같이 고칠지, 본문의 MIN/MAX 행을 covering 꼴로 좁히고 별도 이슈로 둘지 의견 부탁드립니다.

### Inline

없음

## 2. CUBRID/cubrid-testcases#4339

- 이벤트: APPROVE
- commit_id: `3d2e6f06315e0cabc37828142acd78581c977e96`

### Top-level

(본문 없음)
