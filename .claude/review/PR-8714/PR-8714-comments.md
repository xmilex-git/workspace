# PR #8714 리뷰 코멘트 (게시 준비본)

- 엔진 PR `CUBRID/cubrid#8714` (HEAD `f1aa700021`) 및 `CUBRID/cubrid-testcases#4421` (빈 draft): 그릴 결과에 따라 GitHub 리뷰를 게시하지 않습니다 (`Q3`/`Q4` 생략).

---

## CUBRID/cubrid-testcases-private-ex#5118

- `commit_id`: `2cfcc502f06d355a9f422f2f1c7c3d3472c9209c`
- `event`: `REQUEST_CHANGES`

### Top-level body

롤백 DELETE/UPDATE의 vacuum `Num_bt_fix_ovf_oids` 증가분을 대조군과 비교하는 구성 확인했습니다. 아래 2건 확인 부탁드립니다.

### Inline comment 1

- `path`: `shell/_40_guava/cbrd_28214/cases/cbrd_28214.sh`
- `line`: `87`
- `side`: `RIGHT`

```markdown
`vacuum_cost ()` 는 `csql` 에서 DML 과 `COMMIT`/`ROLLBACK` 트랜잭션을 끝낸 뒤 `ovf_fixes` 로 기준값 `a` 를 읽고 `settle` 뒤 `b` 와의 차이를 구합니다. 그런데 `csql` 프로세스가 끝나고 `cubrid statdump` 가 붙기 전에 백그라운드 vacuum 워커가 이미 커밋/롤백 로그 블록을 비우기 시작해 기준값 `a` 에 앞선 vacuum 작업량이 섞여 들어갑니다. 실제로 merge-base(`8e052e99c5`) optdebug 실행에서 `rb_upd` 직후 `1838211` 이던 카운터가 `cm_del` 의 `a` 채취 순간에는 이미 `1850891`(+12,680) 까지 올라 `cm_del` 이 `1320` 으로 줄었습니다. `a` 를 읽기 전에 vacuum 이 한 바퀴 끝까지 돌면 `cm_del` 이 `0` 이 되어 `if [ "$cm_del" -gt 0 ]`(126, 133행) 가 수정 빌드에서도 거짓 `NOK` 를 낼 수 있습니다. `csql` 실행 직전부터 `a` 채취 직후까지 별도 읽기 전용 `csql` 세션이 스냅샷을 쥐어 vacuum 을 잠시 세운 뒤 `settle` 직전에 놓아주는 방식은 어떨까요?
```

### Inline comment 2

- `path`: `shell/_40_guava/cbrd_28214/cases/cbrd_28214.sh`
- `line`: `17`
- `side`: `RIGHT`

```markdown
파일 상단 `Fix.` 주석이 `59b5ba78c3` 에서 폐기된 이전 구현("re-runs an interrupted log block")을 그대로 설명하고 있습니다. 현재 HEAD (`f1aa700021`) 의 첫 overflow 페이지 끝 잔여 객체 확인과 분할 시 `keep_last` 유지에 맞춰 주석을 고치는 것은 어떨까요?
```
