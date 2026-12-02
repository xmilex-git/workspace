# PR #8587 게시용 리뷰 코멘트

## 1. CUBRID/cubrid#8587 (엔진)

- 이벤트: APPROVE
- commit_id: `76a68499eb118d516476124d981518b4934d2ae7`

### Top-level

`page_latch_timeout_in_msecs=5000`, 40행 한 페이지 표에서 A 가 `sleep (1)` 로 페이지를 쥐고 B 의 UPDATE 가 latch timeout 으로 빠진 뒤, develop(`cf9ef2888`) debug 빌드는 C 의 `select sum (v)` 와 `where id = 21` 이 7.3초 뒤 `timed out waiting on READ` 로 실패하고, 이 PR 의 debug 빌드는 둘 다 0.05초에 결과를 돌려줍니다. 타임아웃 갈래가 엔트리 락을 다시 잡는 것도 확인했고, develop debug 빌드에서 TC 종료 때 나던 core 가 이 PR 에서는 나지 않습니다.

### Inline

없음

## 2. CUBRID/cubrid-testcases-private-ex#4966 (TC)

- 이벤트: REQUEST_CHANGES
- commit_id: `9aa3eede247d6f4d51183fe509dc548fceee842e`

### Top-level

세션 C 의 질의가 지금 develop 에서는 결함을 가려내지 못합니다. 인라인에 적었습니다.

### Inline

- `shell/_06_issues/_26_2h/cbrd_28163/cases/cbrd_28163.sh` start_line 59, line 61

지금 develop(`cf9ef2888`) release 빌드에서 이 TC 를 돌리면 OK 입니다. B 가 timeout 으로 빠진 뒤에도 `select count (*)` 는 0.07초에 40 을 돌려주고, 같은 자리에서 힙 페이지의 값을 읽는 `select sum (v)` 는 7.3초 뒤 `timed out waiting on READ` 로 실패합니다(이 PR 빌드는 0.05초에 820). C 를 `sum (v)` 로 바꾸면 develop NOK, 이 PR OK 로 갈리는데 어떨까요? 맨 위 주석의 "counts the rows", "returns 40" 도 함께 바꿔야 합니다.

````
```suggestion
select sum (v) from t28163;
EOF
if grep -qE "^[[:space:]]*820[[:space:]]*$" c.log && ! grep -q "ERROR" c.log; then
```
````
