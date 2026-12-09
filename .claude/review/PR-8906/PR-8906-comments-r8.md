# PR #8906 게시용 리뷰 코멘트 (8차, 증분 a2e51a232f..9e3b1cbd82)

---

## Engine PR: `CUBRID/cubrid#8906`

- **Review Event:** `REQUEST_CHANGES` (P41: :5314 항목이 `l_comment`에 남음)
- **Commit ID:** `9e3b1cbd82b01bde1688ba588138b99d0bdb30b2`
- **Inline Comments:** 0 (6차 :5314 스레드에 답글)
- **게시 순서:** 답글 1건(`POST /repos/CUBRID/cubrid/pulls/8906/comments/4844198647/replies`) -> 리뷰(top-level만)

### Reply — 6차 :5314 스레드 (`in_reply_to` 4844198647, 작성자 답글 4855855224 아래)

```text
"트리만 끔" 정정 확인했습니다. 9e3b1cbd82에서 `l_partkey` 병합 단계는 develop보다 줄었고, `l_comment`는 a2e51a232f보다 늘어 아직 develop보다 많습니다. develop(9f39f237da), a2e51a232f, 9e3b1cbd82를 같은 DB에서 3번씩 기록해 행당으로 나눈 값입니다. lineitem 6,001,215행, release SA, `sort_buffer_size=2M`, `perf record -e instructions:u -c 10000000 --call-graph dwarf,32768`이고, 질의는 `select count(*), max(k) from (select k from lineitem where l_orderkey <= 6000000 using index none order by k limit 100000000) t`의 k를 `l_partkey`, `l_comment`로 둔 것입니다.

| 행당 명령어 | 병합 비교 함수 | 트리 걸음 | `sort_listfile` 자체 | 병합 단계 합 | 런 페이지 쓰기·읽기 | 합 |
|---|---|---|---|---|---|---|
| `l_partkey` develop | 424 | - | 511 | 935 | 385 | 1,320 |
| `l_partkey` a2e51a232f | 66 | 623 | 357 | 1,046 | 295 | 1,341 |
| `l_partkey` 9e3b1cbd82 | 38 | 428 | 330 | 796 | 317 | 1,113 |
| `l_comment` develop | 2,091 | - | 551 | 2,642 | 514 | 3,156 |
| `l_comment` a2e51a232f | 1,714 | 759 | 334 | 2,807 | 406 | 3,213 |
| `l_comment` 9e3b1cbd82 | 1,892 | 696 | 310 | 2,898 | 412 | 3,310 |

`l_comment`의 비교 함수 호출(uprobe)이 a2e51a232f 44,330,424번에서 9e3b1cbd82 50,019,475번으로 5,688,051번 늘었습니다. 이 질의는 중복을 버리지 않는 ORDER BY인데, `sort_mt_play ()`의 `i == 0`에서 EQUAL 머리와 unknown 머리가 만나면 `sort_mt_keys ()`로 가서 키를 비교합니다. 그 조건에 `MIN (ra, rb) != SORT_OVC_EQUAL`만 더한 측정용 빌드를 같은 컴파일러로 빌드한 9e3b1cbd82와 비교하면, 호출이 44,341,842번으로 돌아오고 병합 단계 합이 2,967 -> 2,672, 런 페이지까지 3,325 -> 3,038(develop 3,156), 정렬 몫(정렬 질의 - `order by` 없는 질의)이 8,279 -> 8,003입니다. unknown 머리를 키로 확인해 EQUAL로 맞춰야 하는 건 출력 코드로 중복을 버리는 `SORT_ELIM_DUP` 병합뿐이고, 다른 병합에서는 EQUAL 승자에 대한 진 쪽 코드로 unknown도 맞으니(`sort_ovc_rebase ()`의 `kw == SORT_OVC_KIND_EQUAL`), 이 키 비교는 중복을 버리는 병합에서만 하는 건 어떨까요? 그때 debug assert는 EQUAL 대 unknown이 같은 키인 경우를 받아야 합니다.
```

### Top-level Comment Body

```text
9e3b1cbd82를 다시 쟀습니다. `l_partkey` 병합 단계는 develop보다 줄었고, `l_comment`는 :5314 스레드에 답글로 남겼습니다.

a2e51a232f debug 빌드로 `cbrd_27802`, `cbrd_27806`을 `just ctp sql`로 돌리면 CI와 같은 `sort_mt_play_slow ()` assert(`sort_put_worker_runs ()`의 워커 런 병합)로 서버가 내려가고, 9e3b1cbd82 debug 빌드에서는 3개 모두 PASS입니다. debug 빌드 CS 서버에서 6차·7차 프로브와 새 프로브(키 하나가 표 전체에 흩어진 중복, 17,005바이트 레코드, DISTINCT, UNION, GROUP BY, DESC)를 `sort_buffer_size` 2M, 64K, 병렬(`parallel workers: 4`)로 돌린 결과가 develop과 같고, `use_system_malloc=yes`와 `MALLOC_CHECK_=3`에서도 같았습니다.

600만 행 정렬 몫(행당)은 develop -> 9e3b1cbd82로 `l_partkey` 5,281 -> 4,669, `l_extendedprice` 11,193 -> 4,297, `l_comment` 8,483 -> 8,280, 3컬럼 9,198 -> 6,675입니다. PR 본문의 "곧 develop 병합" 표기가 빠진 것도 확인했습니다.
```

---

## TC PRs

- `CUBRID/cubrid-testcases#4667`: 2차 Approve 뒤 변경 없음(`dd3c2d215a`) -> 새 리뷰 없음.
- `CUBRID/cubrid-testcases-private-ex#5379`: 빈 draft -> 리뷰 생략.
