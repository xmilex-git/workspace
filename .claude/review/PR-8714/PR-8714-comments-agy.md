# PR #8714 GitHub 리뷰 코멘트 (게시 준비본)

## 1. CUBRID/cubrid#8714

- **Repository:** `CUBRID/cubrid`
- **PR:** `#8714`
- **event:** `APPROVE`
- **commit_id:** `f1aa70002148460bfcf3a5d2880a4db6b50e9290`

### Top-level Review Body

`btree_ovf_dir_find_oid ()`가 이미 fix한 첫 페이지 끝에서만 `leaf swap` 잔여 객체를 찾고, `btree_ovf_dir_grow_chain ()`이 `keep_last` 조건에서 마지막 슬롯을 첫 페이지에 남기며, `btree_ovf_compact_chain ()`이 잔여 객체가 걸린 쌍을 건너뛰는 흐름을 확인했습니다.

`optdebug` 빌드에서 `cbrd_28214`를 돌리면 merge-base(`8e052e99c`)에서는 `[2]` 롤백 DELETE가 `Num_bt_fix_ovf_oids` 883,373, `[3]` 롤백 UPDATE가 871,407(커밋 대조군 7,548)으로 실패하던 것이 이 PR(`f1aa700021`)에서는 4건 모두 통과하고, `cbrd_27401`(19/19)과 `cbrd_27973`(10/10)도 통과합니다. `leaf swap` 1단계 `sysop` 커밋 직후 서버를 죽이고 `REUSE_OID` 700행 삽입으로 `keep_last` 분할을 2번 일으킨 뒤 `vacuumdb -S`를 돌리면, vacuum이 첫 페이지 끝에서 잔여 객체를 찾아 지우고 `checkdb -S -C --check-btree-entries`가 오류 없이 끝납니다.

### Inline Comment 1

- **path:** `src/storage/btree.c`
- **line:** `14112`
- **side:** `RIGHT`

이 `switch`는 `leaf swap` 1단계 `sysop`(`btree.c:11765`) 커밋 뒤 2단계 전에 서버가 죽어 첫 페이지 끝에 남은 OID를 제거 목적 4개 경로에서 다시 찾습니다. 그런데 `BTREE_OP_DELETE_OBJECT_PHYSICAL`(`SA_MODE` `DELETE` 등)이 미커밋 트랜잭션 안에서 그 시점에 죽으면, 롤백으로 살아 남은 행의 OID가 첫 페이지 끝에 순서 밖으로 남고, 이후 `BTREE_OP_CHECK_KEY_OID`와 `BTREE_OP_INSERT_MVCC_DELID`는 이 `switch`를 건너뛰어 그 OID를 놓칩니다. 그 결과 `checkdb`가 `ERROR -544`로 실패하고(계측 `optdebug` `SA_MODE` 빌드에서 확인), `CS_MODE` `DELETE`/`UPDATE`는 `btree.c:35389-35391`에서 debug 빌드: `assert (false)`, release 빌드: `ER_BTREE_UNKNOWN_KEY`로 끝납니다. merge-base(`8e052e99c`)에서도 같은 4개 `purpose`만 보던 develop 기존 동작이라 이번 PR을 막지는 않지만, 이 PR이 `btree.c:14064`에서 이미 `first_ovf_page`를 fix해 두고 있으니 별도 후속 이슈에서 `BTREE_OP_CHECK_KEY_OID`와 `BTREE_OP_INSERT_MVCC_DELID`까지(`deleted_mvcc_info` 전달 포함) 넓혀 보는 것은 어떨까요?

---

## 2. CUBRID/cubrid-testcases-private-ex#5118

- **Repository:** `CUBRID/cubrid-testcases-private-ex`
- **PR:** `#5118`
- **event:** 보류 (현재 게시 안 함)
- **commit_id:** `2cfcc502f06d355a9f422f2f1c7c3d3472c9209c`
- **메모:** `xmilex-git`의 기존 `CHANGES_REQUESTED` 코멘트 2건(`cbrd_28214.sh:17` 폐기된 v1 `Fix.` 주석, `cbrd_28214.sh:87` `vacuum_cost ()`의 `statdump` 전 백그라운드 vacuum 레이스)과 중복 코멘트를 남기지 않고, 수정 커밋 반영 후 재실행 및 재검토를 거쳐 `Approve` 예정.

---

## 3. CUBRID/cubrid-testcases#4421

- **Repository:** `CUBRID/cubrid-testcases`
- **PR:** `#4421`
- **event:** 생략 (현재 게시 안 함)
- **commit_id:** `628eec95967368719af1e2f513f77975422a60ce`
- **메모:** 빈 draft PR. 엔진 머지 시 함께 close 처리.
