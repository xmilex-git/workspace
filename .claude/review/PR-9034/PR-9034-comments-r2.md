# PR #9034 post-ready comments (r2)

## CUBRID/cubrid#9034 (engine)

- review event: 없음 (r1 APPROVE 6277760614 유지). 두 스레드에 답글만 단다.
- head: a5e319a904a8a35a9909e74a08ed69f2b7c88b4c

### reply on 4870659935 (src/optimizer/histogram/histogram_cl.cpp)

확인했습니다. a5e319a904 의 optdebug 와 release 빌드(CS)에서 위 순서를 다시 돌리면, 세션 B 의 `update statistics on t with drop histogram` 뒤 세션 A 의 `k = 1` 이 `sel 0.990099 -> 0.001` 로 바뀝니다. B 가 `update statistics on t` 인 경우도 같습니다.
통계 없는 1,000열 표의 `select /*+ recompile */ count(1) from w` 는 release 에서 첫 실행 7.4~7.7 ms, 그 뒤 0.55~1.0 ms 였습니다(6회씩 2번, 호스트 1분 부하 96).

### reply on 4870659950 (src/object/object_accessor.c)

확인했습니다.

## CUBRID/cubrid-testcases#4834, CUBRID/cubrid-testcases-private-ex#5564

빈 draft 라 리뷰를 올리지 않습니다.
