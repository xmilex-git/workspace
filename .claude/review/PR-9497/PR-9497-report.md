# PR #9497 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9497](https://github.com/CUBRID/cubrid/pull/9497)
**제목:** [CBRD-29364] Start the key blocks of a memoize storage with 8 nodes, and do not fill them with zeros
**작성자:** soheejung-cs
**HEAD SHA:** `59c53a8dad` (develop merge-base `0579b11ca2`)
**JIRA:** CBRD-29364 (Sub-task, Open) / 연관: 상위 이슈 CBRD-29298
**TC PR:** CUBRID/cubrid-testcases#5404 (`tc/pr-9497` `8c44fcb9be`) / CUBRID/cubrid-testcases-private-ex#6166 (변경 없음)
**리뷰 일시:** 2026-12-28
**리뷰 결정:** 엔진 PR Approve / TC PR #5404 Approve

> **TL;DR** (Non-blocking): 막을 문제가 없습니다. 바깥이 한 행인 조인의 서버 명령어가 4.2% 줄고, 결과와 적중 수는 develop 과 같습니다. PR 본문의 TC 경로만 옛 위치입니다.

## Summary

- **변경 요약**: memoize 저장소의 키 블록이 256칸 대신 8칸으로 시작하고, 칸을 0으로 채우지 않습니다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)
- PR 본문 Remarks: TC 경로가 `sql/_13_issues/_26_2h/cases/cbrd_29364.sql` 로 적혀 있습니다. TC PR 의 실제 파일은 `sql/_36_guava/cbrd_29364/cases/cbrd_29364.sql` 입니다.

## 문제 판정

**실제 문제.** develop 은 한 칸만 쓰는 조인에도 12KB 블록을 할당해 0으로 채웁니다(`std::make_unique<block<T>>()`). 그 비용이 아래 측정에서 문장 명령어의 4.2% 로 나옵니다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 바깥 1행 조인의 서버 명령어가 줄어든다 | 4,000문장 579.8M -> 555.3M (-4.2%), 대조 문장 -0.03% | 충족 |
| 키가 많은 조인의 결과와 적중 수가 그대로다 | 키 300, 2,500, 6,000개와 병렬 스캔에서 hit, miss, size 가 같음 | 충족 |
| 첫 블록 8칸, 다음 블록은 만든 칸의 수만큼, 0으로 채우지 않음 | `allocator<T, false>::expand ()` 에 구현 | 충족 |
| 이 할당자는 memoize 만 쓴다 | 쓰는 곳은 `memoize.hpp` 의 `fixed_allocator` 하나 | 충족 |

`design.md` 는 없습니다.

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 첫 키 | 256칸 할당, 0으로 채움 | 8칸 할당, 채우지 않음 | 예 |
| 키 257개 이상 | 12KB 블록을 여러 개 할당 | 만든 칸 수만큼 한 덩어리로 할당 | 예. 비용 차이 없음(명령어 -0.02% 이내) |
| 새 칸의 내용 | 0 | 정해지지 않음 | 예. `get_key ()` 가 `placement_new` 로 `key` 를 만든 뒤에만 읽음 |

할당이 실패하면 두 빌드 모두 `std::bad_alloc` 을 던집니다. head 는 `new` 가 성공한 뒤에 `m_node_count` 와 `m_free_head` 를 바꾸므로 할당자 상태가 어긋나지 않습니다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 바깥 1행, 0행 | #5404 Case 1 | 통과 |
| 블록이 늘어나는 경계(8, 16, 256 앞뒤)와 1,000개 | #5404 Case 2 | 통과 |
| 안쪽 여러 행, 없는 키, NULL 키, 긴 문자열 키 | #5404 Case 3, 4 | 통과 |
| 준비문 반복 실행 | #5404 Case 5 | 통과 |
| memoize 를 실제로 탔는가 | #5404 Case 6, 답안의 `MEMOIZE (..., enabled: true)` 와 해시 조인 짝 | 통과 |

- 케이스와 답안이 짝을 이루고, 헤더 주석에 `;` 가 없습니다.
- 지금 찾는 키도 한 칸을 쓰므로 키 8개에서 9번째 칸이 필요합니다. 그래서 키 7, 8, 9 가 첫 경계를 넘깁니다.
- 답안은 hit, miss 를 `?` 로 가립니다. 적중 수는 이 리뷰에서 따로 비교했습니다.
- 성능 개선이라 수정 전 빌드에서도 OK 입니다. TC PR 본문도 그렇게 적었습니다.

## TLA+ Verification

해당 없음. 바뀐 것은 `storage` 안의 할당자뿐입니다. `storage` 는 XASL 노드마다 하나이고, 병렬 워커는 저마다 따로 만듭니다(`new_memoize_storage`, `px_scan_pre_execution_info.cpp`). 스레드가 함께 쓰는 상태가 없습니다.

## Runtime Verification

- **CI** 51554026113 (`b5a228cb20`, head + develop `4dbae440b4`): build, sql, medium, sql_by_cci 통과. debug 의 sql 에서 `cbrd_29364.sql` OK(382ms). shell 실패 1건은 이미 알려진 `_06_partition_extend`(CBRD-26787)입니다.
- **비교한 빌드**: CI 산출물 develop `4dbae440b4` 와 head `b5a228cb20`, optdebug 와 release.
- **TC SQL 을 csql 로 실행**: 출력 397줄에서 다른 줄 0 (optdebug, release).
- **적중 수**: 206줄에서 병렬 스캔의 heap time 한 줄만 다릅니다. `parallel workers: 4` 조인도 hit 396,991, miss 3,009 로 같습니다.
- **메모리 검사**: optdebug 를 `use_system_malloc=yes MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 로 돌렸습니다. 새 칸이 0이 아닌 값으로 차 있어도 결과가 같고 assert, core 가 없습니다.
- **명령어 수**: release, 접속 1개, 번갈아 3회의 중앙값, 서버 `instructions:u` (bench-env 4코어).

| 문장 | develop | head | 변화 |
|---|---|---|---|
| 기본 키 조회 4,000번 (대조) | 295.9M | 295.8M | -0.03% |
| 바깥 1행, 안쪽 2개 기본 키 조인 4,000번 | 579.8M | 555.3M | -4.2% |
| 바깥 40,000행, 키 300개 20번 | 4,006.8M | 4,006.7M | 0.00% |
| 키 2,500개 / 6,000개 / 10,000개 20번 | 4,196.4M / 5,298.3M / 7,847.7M | 4,195.8M / 5,297.1M / 7,846.3M | 각각 -0.02% |

키 10,000개는 저장소 한도(`memoize_memory_limit`, 기본 2MB)를 넘어 두 빌드 모두 trace 에 MEMOIZE 줄이 없습니다. CPU 시간(task-clock)은 회차마다 흔들려 판정에 쓰지 않았습니다.
