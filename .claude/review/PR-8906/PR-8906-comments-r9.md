# PR #8906 게시용 리뷰 코멘트 (9차, 증분 9e3b1cbd82..ebf58b8f0a)

---

## Engine PR: `CUBRID/cubrid#8906`

- **Review Event:** `APPROVE`
- **Commit ID:** `ebf58b8f0af26fe29c9dbe84827afb12aaf0a2d9`
- **Inline Comments:** 0 (6차 :5314 스레드에 답글)
- **게시 순서:** 답글 1건(`POST /repos/CUBRID/cubrid/pulls/8906/comments/4844198647/replies`) -> 리뷰(top-level만)

### Reply — 6차 :5314 스레드 (`in_reply_to` 4844198647, 작성자 답글 4867711738 아래)

```text
ebf58b8f0a 확인했습니다. 8차와 같은 질의(lineitem 6,001,215행, release SA, `sort_buffer_size=2M`, `perf record -e instructions:u -c 10000000 --call-graph dwarf,32768` 3번, `select count(*), max(k) from (select k from lineitem where l_orderkey <= 6000000 using index none order by k limit 100000000) t`의 k를 `l_partkey`, `l_comment`로 둔 것)로 쟀습니다. develop과 9e3b1cbd82는 8차 값입니다.

| 행당 명령어 | 병합 비교 함수 | 트리 걸음 | `sort_listfile` 자체 | 병합 단계 합 | 런 페이지 쓰기·읽기 | 합 |
|---|---|---|---|---|---|---|
| `l_partkey` develop | 424 | - | 511 | 935 | 385 | 1,320 |
| `l_partkey` ebf58b8f0a | 45 | 421 | 347 | 813 | 317 | 1,130 |
| `l_comment` develop | 2,091 | - | 551 | 2,642 | 514 | 3,156 |
| `l_comment` 9e3b1cbd82 | 1,892 | 696 | 310 | 2,898 | 412 | 3,310 |
| `l_comment` ebf58b8f0a | 1,674 | 676 | 323 | 2,673 | 372 | 3,045 |

`l_comment`의 비교 함수 호출(uprobe)은 50,019,475번에서 44,341,842번으로 줄었고, 코드가 가른 경기는 2,639,719번에서 6,031,978번으로 늘었습니다. 병합 단계 합은 3번 각각 develop 2,625~2,656, ebf58b8f0a 2,646~2,696이라 develop과 같은 수준이고, 런 페이지까지는 develop 3,142~3,172, ebf58b8f0a 3,026~3,066으로 줄었습니다. 정렬 몫(정렬 질의 - `order by` 없는 질의)은 `l_comment` 8,280 -> 8,004(develop 8,483)입니다.
```

### Top-level Comment Body

```text
ebf58b8f0a 확인했습니다. 병합 단계는 :5314 스레드에 답글로 남겼고, 남은 항목이 없어 승인합니다.

`dedup`은 `sort_exphase_merge_elim_dup ()`에서만 켜지고, 직렬, 워커 런 병합, 병렬 병합 모두 `SORT_ELIM_DUP` 여부로 둘 중 하나를 고르므로 중복을 버리는 정렬은 계속 키 비교를 합니다. 다른 병합에서 EQUAL 승자 뒤 진 쪽 unknown 코드가 중간 런에 그대로 쓰여도 다음 병합에서 맞는 것도 확인했습니다.

debug 빌드로 `cbrd_27802`, `cbrd_27806`, `cbrd_28360`을 `just ctp sql`로 돌려 4개 모두 PASS였습니다. debug 빌드 CS 서버에서 이전 프로브와 새 프로브를 `sort_buffer_size` 2M, 64K, 병렬로 돌린 결과가 develop과 같았고, `use_system_malloc=yes`와 `MALLOC_CHECK_=3`에서도 같았습니다. 새 프로브는 중복을 남기는 ORDER BY와 GROUP BY에 250바이트 공통 접두, 17,005바이트 레코드, 표 전체에 흩어진 중복을 넣은 것입니다.

600만 행 정렬 몫(행당)은 develop -> ebf58b8f0a로 `l_partkey` 5,281 -> 4,671, `l_extendedprice` 11,193 -> 4,301, `l_comment` 8,483 -> 8,004, 3컬럼 9,198 -> 6,676입니다.
```

---

## TC PRs

- `CUBRID/cubrid-testcases#4667`: 2차 Approve 뒤 변경 없음(`dd3c2d215a`) -> 새 리뷰 없음.
- `CUBRID/cubrid-testcases-private-ex#5379`: bot 초기화 커밋뿐인 draft -> 리뷰 생략.
