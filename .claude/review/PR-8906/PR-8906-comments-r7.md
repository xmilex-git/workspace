# PR #8906 게시용 리뷰 코멘트 (7차, 증분 0cc66236aa..a2e51a232f)

---

## Engine PR: `CUBRID/cubrid#8906`

- **Review Event:** `REQUEST_CHANGES` (P41: :5314 항목이 남음)
- **Commit ID:** `a2e51a232f651b573bcabeee3633a6ce28775c9b`
- **Inline Comments:** 0 (두 항목은 6차 스레드에 답글로 단다)
- **게시 순서:** 답글 2건(`POST /repos/CUBRID/cubrid/pulls/8906/comments/<id>/replies`) -> 리뷰(top-level만)

### Reply 1 — 6차 :5314 스레드 (`in_reply_to` 4844198647, 작성자 답글 4851949394 아래)

```text
순위 경로로 INT의 트리 걸음은 줄었습니다. 다만 표의 "트리만 끔"은 이 PR의 `use_tree = false` 선형 병합이라 develop 병합이 아닙니다. `SORT_MAX_HALF_FILES`가 8이고, 3차 :76에서 이 병합의 비교 함수 호출이 develop보다 20~27% 많았습니다. develop 빌드(9f39f237da)와 a2e51a232f를 같은 DB에서 3번씩 기록해 행당으로 나눈 값입니다. lineitem 6,001,215행, release SA, `sort_buffer_size=2M`, 질의는 6차 top-level과 같고, `perf record -e instructions:u -c 10000000 --call-graph dwarf,32768`입니다. 이 설정에서는 표본이 버려지지 않았습니다(INT 한 번 3,156 표본 x 10M = 31.6G, `perf stat` 31.61G).

| 행당 명령어 | 병합 비교 함수 | 트리 걸음(`sort_mt_next` + `sort_ovc_rebase`) | `sort_listfile` 자체 | 병합 단계 합 | 런 페이지 쓰기·읽기 |
|---|---|---|---|---|---|
| `order by l_partkey` develop | 401 | - | 508 | 909 | 414 |
| `order by l_partkey` a2e51a232f | 71 | 639 | 372 | 1,082 | 269 |
| `order by l_comment` develop | 2,158 | - | 497 | 2,655 | 488 |
| `order by l_comment` a2e51a232f | 1,741 | 728 | 352 | 2,821 | 381 |

`l_partkey`는 uprobe로 센 경기 7.64번 중 88.4%를 순위가 가르는데도, 경기당 걸음이 98에서 84 명령어로 줄어 develop INT 비교 한 번(62)보다 큽니다. `l_comment`는 순위가 처음 4096경기의 2.8%만 갈라 꺼지고, 나머지 47,769,501경기는 `sort_mt_play_slow ()`로 가서 비교 함수 위에 경기당 91 명령어가 얹힙니다. 런 페이지 쓰기·읽기까지 더하면 INT 1,323 -> 1,351, VARCHAR 3,143 -> 3,202여서, fan-in 8이 줄인 페이지 일을 트리 걸음이 거의 다 씁니다. NUMERIC(3,178 -> 1,192)과 3컬럼(1,451 -> 825)은 줄었습니다. INT와 `l_comment`에서도 병합 단계가 develop보다 줄게 해 주세요.
```

### Reply 2 — 6차 :2784 스레드 (`in_reply_to` 4844198661, 작성자 답글 4851949556 아래)

```text
a2e51a232f에서 이어 인코딩을 확인했습니다. `order by l_comment`(600만 행, release SA, 2M)에서 버퍼 안 정렬의 키 만들기가 행당 1,301 -> 1,274, 버퍼 안 정렬 전체가 2,059 -> 2,012(develop 2,418)이고, `sort_nk_wide ()`의 영역 이어 쓰기는 3,125,182번 돌았습니다. debug 빌드에서 이 경로(2M에서 243,101번)를 지난 질의도 develop과 결과가 같았습니다. 남은 영역 빌드 비용은 말씀하신 측정(영역을 끄면 +0.13G)대로 두는 것에 동의합니다. 100,000행 그룹 꼴은 0cc66236aa보다 1.4% 안팎 늘었지만 develop 대비로는 300종 꼴만 12,973 -> 13,019(+0.4%)라 따로 요청하지 않겠습니다.
```

### Top-level Comment Body

```text
a2e51a232f를 다시 쟀습니다. :2784는 이어 인코딩으로 풀렸고, :5314는 스레드에 답글로 남겼습니다.

debug 빌드 CS 서버에서 6차 프로브 33개와 새 프로브 37개(utf8_ko_cs, utf8_tr_cs, utf8_bin, utf8_en_ci 문자열, 공백이 든 CHAR, LZ4로 압축된 1KB 한글, DESC, 문자열 두 개 키, BIGINT, DOUBLE, NUMERIC, DATETIME, 병합 도중 순위가 꺼지는 모양)를 `sort_buffer_size` 2M, 64K, 병렬(`parallel workers: 4`)로 돌린 결과가 develop과 같고, `use_system_malloc=yes`와 `MALLOC_CHECK_=3`에서도 같았습니다. 64K에서 순위로 가른 경기 8,237,014번은 모두 debug assert가 비교 함수로 다시 확인했습니다. `cbrd_28360`도 PASS입니다.

600만 행 정렬 몫(6차와 같은 질의, 행당)은 develop -> a2e51a232f로 `l_partkey` 5,281 -> 4,889, `l_extendedprice` 11,193 -> 4,550, `l_comment` 8,483 -> 8,166, 3컬럼 9,197 -> 6,785입니다.

PR 본문 a2e51a232f 표의 "(괄호는 같은 빌드에서 트리만 끈 값, 곧 develop 병합)"은 fan-in 8 선형 병합이라 "develop 병합"을 빼 주시고, 6차에 말씀드린 "단계별 비용"의 `sort_listfile` 아래 명령어(INT 675 -> 542 등)도 dwarf 콜그래프로 다시 재서 적어 주시는 건 어떨까요? 같은 방법으로 잰 a2e51a232f의 `sort_listfile` 안 몫은 INT 3,674 -> 3,288, VARCHAR 6,834 -> 6,477입니다.
```

---

## TC PRs

- `CUBRID/cubrid-testcases#4667`: 2차 Approve 뒤 변경 없음(`dd3c2d215a`), a2e51a232f optdebug에서 `cbrd_28360` PASS -> 새 리뷰 없음.
- `CUBRID/cubrid-testcases-private-ex#5379`: 빈 draft -> 리뷰 생략.
