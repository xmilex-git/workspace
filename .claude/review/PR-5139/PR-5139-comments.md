# PR #5139 리뷰 코멘트 초안

- **PR:** [CUBRID/cubrid-testcases-private-ex#5139](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5139)
- **Event:** APPROVE
- **Commit:** `afbb85f3605bba0a7dc6db090d9a7f9f22bee40c`

---

## Top-level Review Body

`shell/_40_guava/cbrd_27071`의 4개 케이스(`cbrd_27071_build`·`cbrd_27071_crash`·`cbrd_27071_restore`·`cbrd_27071_shapes`)를 `develop`(`11.5.0.3091-f582823`) `optdebug`·`release` 컨테이너 CTP 환경에서 실행해 모두 통과(`optdebug` 4/4·66케이스 OK, `release` 4/4·64케이스 OK, 코어 0개)했고, `unloaddb` 인덱스 분할, `relocated` 레코드, `RVBT_MVCC_NOTIFY_VACUUM` 30000건 및 `vacuumdb` 전후 distinct key 감소(30000→27000) 검증까지 의도대로 동작함을 확인했습니다.

`cbrd_27071_shapes.sh`의 `start_holder` 대기 조건에 `cubrid tranlist -f`를 추가하는 사소한 제안 한 건만 인라인으로 남겼으며, 그 외에는 머지를 막을 만한 부분이 없습니다.

---

## Inline Comment 1

- **Path:** `shell/_40_guava/cbrd_27071/cbrd_27071_shapes/cases/cbrd_27071_shapes.sh`
- **Line:** `222` (`RIGHT`)

`-f` 옵션이 없으면 `cubrid tranlist`가 질의 문자열을 31바이트에서 자르므로 현재 `"select sleep(600) from db_root"`(30바이트)는 여유가 1바이트뿐입니다. 질의 문자열이 조금만 늘어도 폴링이 타임아웃될 수 있어 `-f`를 붙여 두는 편이 안전하겠습니다.
```suggestion
    wait_until 60 eval 'cubrid tranlist -f ${dbname} 2>&1 | grep -q "select sleep(600) from db_root"'
```
