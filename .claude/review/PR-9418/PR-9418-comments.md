# PR 9418 리뷰 코멘트

## CUBRID/cubrid#9418 — event: APPROVE

### top-level

T1 이 시간 초과로 깨어난 뒤 목록에서 정리되기 전에 6초 붙잡아 두고 T3 을 롤백했습니다(debug 빌드).
develop e38b91f48 에서는 T1 이 IS 를 쥔 채인데 T2 의 `TRUNCATE` 가 바로 승인됩니다. 이 PR 에서는 T2 가 T1 의 커밋까지 기다리고 T1 의 다음 조회도 정상입니다.

본문에 맞춰 보지 않았다고 적으신 모델과 실행 기록도 맞춰 봤습니다. 따로 만든 TLA+ 모델에 두 빌드의 잠금 기록을 넣었더니, 이 PR 의 기록은 끝까지 맞고 develop 의 기록은 T3 의 롤백에서 어긋납니다.

### src/transaction/lock_manager.c:5582

여기서 `left_mode` 를 `NA_LOCK` 으로 바꾸지 않아도 결과가 같습니다. 위에서 `blocked_mode` 를 지우기 전에 구한 값이 이 항목이 전체 모드에 보탠 몫이라서, 전체 모드와 같으면 아래에서 어차피 다시 훑고 더 약하면 전체 모드를 만든 다른 보유자가 목록에 남아 있습니다.
이 줄과 아래 조건의 `left_mode == NA_LOCK ||` 를 함께 빼는 것은 어떨까요?

## CUBRID/cubrid-testcases-private-ex#6070 — event: APPROVE

### top-level

바뀐 여덟 줄은 모두 할당 크기이고, 보유자·대기자·잠금 모드 줄은 그대로입니다. `LK_ENTRY` 가 136바이트에서 144바이트가 되고 `lockdb` 는 여기에 `LK_RES` 120바이트를 더해 세므로, 1,000개면 257K 가 맞습니다.
답안을 고치기 전 실행(CUBRID/cubrid 의 run 51056307874)에서 실패하던 두 케이스가, 고친 답안으로 돈 run 51269080404 에서는 통과했습니다.
