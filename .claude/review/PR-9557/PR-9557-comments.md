# PR-9557 comments

## CUBRID/cubrid#9557 (event: APPROVE)

### Top-level

두 이슈의 재현을 debug 빌드에서 develop 과 나란히 돌렸습니다. DROP 이 롤백된 테이블의 통계는 develop 에서 1, 이 PR 에서 501 입니다. 파티션 테이블도 같습니다. `WITH NO HISTOGRAM` 의 lock timeout 은 이제 요약 없이 오류만 나옵니다.

오늘 develop(418ad73eb6, #9490 포함)과 합친 빌드에서도 결과가 같습니다. range, hash, list 파티션 테이블에서 `ON ALL CLASSES` 와 `ON <테이블>` 의 통계가 일치합니다.

### src/communication/network_interface_cl.c:6494

전에는 다른 세션이 커밋하지 않은 CREATE 의 테이블도 목록에 있어서, 커밋을 기다렸다가 통계를 만들었습니다. 이제는 스냅숏에 없어서 빠집니다. 다른 세션이 `DROP TABLE ta; CREATE TABLE ta (a INT);` 와 700행 INSERT 를 하고, 이 문장이 도는 중에 커밋하는 경우입니다.

문장은 ta 를 기다린 뒤 지워진 테이블로 보고 건너뛰는데, 새 ta 는 목록에 없습니다. debug 빌드에서 새 ta 의 `#objects` 가 develop 은 700, 이 PR 은 0 입니다(기본, `WITH FULLSCAN`). 의도하신 변화라면 스펙 변화에 한 줄 적어 두는 것은 어떨까요?

## CUBRID/cubrid-testcases-private-ex#6237 (event: APPROVE)

### Top-level

debug 빌드에서 돌렸습니다. develop(4dbae440b4)은 1a, 1b, 1c, 3b 가 NOK 이고, 엔진 PR 은 7건 모두 OK 입니다.

### shell/_06_issues/_26_2h/cbrd_29345/cases/cbrd_29345.sh:153

`WITH NO HISTOGRAM` 에서 DROP 이 커밋되는 경우도 넣는 것은 어떨까요? 엔진 PR 이 `stats_update_all_statistics ()` 에 지워진 테이블만 건너뛰는 분기를 새로 넣었는데, 2번은 기본 옵션만 봅니다. 같은 상황을 따로 돌려 보니 엔진 PR 의 debug 빌드에서는 그 테이블 없이 성공합니다.

```sh
check_open_drop 2b commit "with no histogram"
```

## CUBRID/cubrid#9557, 2dbcbcab45 (event: APPROVE, 6528184458)

### Top-level

새 커밋(2dbcbcab45)은 `is_top_level_class ()` 의 선언 한 줄만 지웁니다. 이 이름을 쓰는 곳은 소스에 남아 있지 않습니다.

본문의 스펙 변화에 적어 주신 두 경우(커밋하지 않은 CREATE, `repeatable read`)도 앞서 debug 빌드에서 본 동작과 같습니다.
