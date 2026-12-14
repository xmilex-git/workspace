# PR-9180 post-ready comments

## CUBRID/cubrid#9180 (engine)

event: REQUEST_CHANGES
commit_id: 5a88ebf4590b83e7cbd83c8fd6e4d392aa7c30db
inline: 없음 (인덱스 조회 경로는 shparkcubrid 님 인라인 4910578790 과 같은 내용이라 다시 달지 않음)

### top-level body

merge-base(6ec6ac955c) 와 이 PR 의 CI debug 빌드로 shell TC 를 돌려 보니 develop 은 NOK 1/4, 이 PR 은 OK 4/4 였습니다. 선택 목록이 `substr`, `nvl`, `case`, `coalesce`, `if`, `trim` 으로 `c0` 를 쓰는 경우도 develop 에서는 기다린 행이 `A40000EB8298EB8BA4` 로 나오고 이 PR 에서는 모두 맞게 나왔습니다.

인덱스 조회 경로는 shparkcubrid 님이 인라인에 적은 것과 같은 결과를 따로 확인했습니다. `t0 (c0 varchar(10), k int)` 에 `k` 인덱스, `t0 (c0 varchar(10), c1 varchar(10))` 에 `c1` 인덱스를 두고 `c0` 술어를 데이터 필터로 남기면 이 PR 에서도 기다린 행이 깨진 바이트로 나오고, `scan_next_index_lookup_heap ()` 에 같은 helper 호출을 넣은 debug 빌드에서는 두 경우와 REPEATABLE READ UPDATE 모두 맞는 값이 나왔습니다.

본문 Remarks 의 "INT 열을 더하면 develop 도 맞는 값" 은 merge-base debug 빌드에서 달랐습니다. `t0 (c0 varchar(10), k int)` 를 힙 스캔으로 읽어도 기다린 행이 `A40000EB8298EB8BA4` 로 나왔습니다. 인덱스 경로를 고치면서 본문과 TC 헤더의 이 문장도 함께 맞추면 좋겠습니다.

## CUBRID/cubrid-testcases-private-ex#5751 (shell TC)

event: COMMENT
commit_id: 3c98abb623d5a41fb800669ba85da2f3b3242e59

### top-level body

merge-base(6ec6ac955c) debug 빌드에서 NOK 1/4(케이스 2), 엔진 PR 빌드에서 OK 4/4 로 본문 판정과 같게 나왔습니다. 엔진 PR 에 남긴 인덱스 조회 경로가 고쳐지면, `t0 (c0 varchar(10), k int)` 에 `k` 인덱스를 두고 `where k > 0 and substr (c0, 1, 6) = c0 using index i_k for update` 로 기다린 행의 hex 를 보는 케이스를 함께 더하는 것은 어떨까요? DESCRIPTION 의 "The table has c0 alone, as the broken bytes show with that record layout" 는 INT 열을 더한 표도 develop 에서 깨져 맞지 않고, 그 아래 한 줄은 줄바꿈이 섞여 길게 이어져 있습니다.

## CUBRID/cubrid-testcases#5004

변경 없는 draft. 리뷰 없음.

---

# r2 (2026-12-14)

## CUBRID/cubrid#9180 (engine) r2

event: APPROVE
commit_id: 84fb94f0897fa99170d47e227241c54a78c87db4

### top-level body

be2713efa 를 보았습니다. 인덱스 조회 경로에 r1 에서 확인한 것과 같은 호출이 들어갔고, `scan_next_index_scan ()` 과 `scan_next_index_bitmap ()` 둘 다 이 함수를 지나므로 비트맵 힙 스캔의 힙 단계도 함께 다시 읽습니다. 이 PR 의 debug 빌드(84fb94f089)에서 r1 에 적은 `k` 인덱스, `c1` 인덱스 두 꼴과 REPEATABLE READ UPDATE 를 다시 돌려 기다린 행이 모두 `EAB080EB8298EB8BA4` 로 나왔습니다. shell TC 는 develop(7f707af0ce) debug NOK 3/13, 인덱스 경로를 고치기 전 PR debug NOK 2/13, 이 PR debug·release OK 13/13 으로 본문과 같았습니다.

## CUBRID/cubrid-testcases-private-ex#5751 r2

event: APPROVE
commit_id: 34efb7d4c0a2112aaf30c28b4930f996c85b77da

### top-level body

인덱스 조회와 REPEATABLE READ UPDATE 시나리오가 들어간 것을 보았습니다. develop(7f707af0ce) debug 에서 NOK 3/13(판정 2, 7, 11), 인덱스 경로를 고치기 전 엔진 PR debug 에서 NOK 2/13(판정 7, 11), 엔진 PR 84fb94f089 debug·release 에서 OK 13/13 으로 본문 판정과 같게 나왔습니다.
