# PR #9465 게시용 코멘트 (게시함: review 6492719553, 2026-12-24)

## CUBRID/cubrid#9465
리뷰 이벤트(메타데이터): COMMENT, commit `f7b77e3e0c`

### 본문

develop `6249fbd` 와 이 PR 의 CI 빌드로 비교했습니다. 형식, 콜레이션, 빈 문자열, NULL, 시간대를 섞은 SQL 의 출력 38,471줄이 debug 빌드에서 모두 같았습니다. 데이터 버퍼 16M 인 유휴 서버는 release 빌드에서 187MB 가 102MB 로 줄었습니다.

#9330 은 `lea_heap.c` 와 `customheaps.h` 를 지우고, 스레드 항목의 힙도 처음 할당할 때 메모리를 잡습니다. 그래서 #9330 이 먼저 머지되면 이 PR 의 사설 힙 부분은 빼면 될 것 같습니다. 이때 `thread_manager.cpp` 는 충돌 표시 없이 합쳐지지만 `LEA_HEAP_BASE_SIZE` 가 없어 빌드가 되지 않습니다.

### src/query/string_opfunc.c:12403

`DATETIME` 과 `TIMESTAMP` 는 형식에 `%TZ` 가 없으면 세션 시간대를 계산하지 않는데, `get_date_time_info ()` 의 `DB_TYPE_TIME` 과 문자열 분기는 `with_tz` 를 보지 않고 `tz_create_session_tzid_for_time ()` 을 부릅니다.
50만 행(release)에서 `time_format (cast (dt as time), '%H:%i:%s')` 는 develop 897ms, 이 PR 985ms 입니다. `time_format (dt, '%H:%i:%s')` 는 647ms 에서 430ms 로 줄었습니다.
두 분기에도 같은 조건을 거는 것은 어떨까요?

---

# 두 번째 리뷰 (게시함: review 6494223183, 2026-12-24)

## CUBRID/cubrid#9465
리뷰 이벤트(메타데이터): APPROVE, commit `de6cfe8a0b`

### 본문

`TIME` 과 문자열 분기가 형식에 `%TZ` 가 있을 때만 세션 시간대를 계산하는 것을 확인했습니다. develop `4dbae44` 와 이 PR `de6cfe8` 의 CI 빌드로 비교했습니다.

- debug 빌드: 앞에서 쓴 SQL 의 출력 38,471줄, `TIME` 과 문자열 값에 형식 24가지를 준 SQL 의 출력 23,386줄이 오류까지 모두 같습니다.
- release 빌드: 50만 행을 7번씩 번갈아 잰 중앙값입니다. 장비에 다른 부하가 많아 비율로 보시면 됩니다.

| 질의 | develop | 이 PR | 시간 | 명령어 수 |
|---|---|---|---|---|
| `time_format (cast (dt as time), '%H:%i:%s')` | 2,003ms | 932ms | -53% | -45% |
| `time_format (s, '%H:%i:%s')`, `s` 는 `varchar` | 2,002ms | 1,111ms | -45% | -41% |
| `time_format (dt, '%H:%i:%s')` | 1,316ms | 815ms | -38% | -32% |
| `time_format (cast (dt as time), '%H:%i:%s %TZR')` | 2,323ms | 2,270ms | -2% | 0% |

`access_spec.hpp` 의 충돌도 두 쪽 필드가 모두 남아 있습니다.
