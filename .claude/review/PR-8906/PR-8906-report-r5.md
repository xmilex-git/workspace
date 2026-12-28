# PR #8906 코드 리뷰 보고서 (5차, 4차 '어디까지 줄일지'에 대한 기준)

**PR:** [CUBRID/cubrid#8906](https://github.com/CUBRID/cubrid/pull/8906)
**HEAD SHA:** `b63d1de85538710a5d1b8ac5cbd530a29c3248be` (4차와 같음, 4차 뒤 새 커밋·코멘트 없음)
**JIRA:** CBRD-28360 / 새 이슈 CBRD-28697 (정렬 입력·출력 리스트 파일, assignee cubrid-dev4)
**리뷰 일시:** 2026-12-07
**리뷰 범위:** 코드 변경 없음. 4차 본문이 작성자에게 물은 '어디까지 줄일지'에 이 PR의 기준(정렬 모듈 몫)을 답하고, 4차 단계 분해와 시뮬레이션으로 고친 뒤 몫을 추정한다.
**리뷰 결정:** COMMENT (P41: 새 Blocking 없음, 3차·4차 Blocking 유지). 사용자 결정 2026-12-07 (b): 이 PR 기준은 정렬 모듈 몫, 정렬 결과를 리스트 파일 없이 부모로 넘기는 일은 별도 이슈(cubrid-dev4). 새 이슈 범위 (a) 입력·출력 양쪽(오케스트레이터 답 2026-12-07). 게시는 이슈 키가 생긴 뒤.

## 새 실측 (develop 9f39f237da release, libcubrid `94833578b5507d4e`, SA, lineitem 6,001,215행, `sort_buffer_size=2M`, instructions:u 2회 중 최소)

| 정렬 키 | 합친 질의 | `/*+ NO_MERGE */` 파생 테이블 | ORDER BY 질의 | NO_MERGE - 합친 | 부질의 리스트 쓰기 (프로파일) | 출력 튜플 (4차 develop 프로파일) |
|---|---|---|---|---|---|---|
| INT | 377 | 1,961 | 5,658 | 1,584 | 560 | 856 |
| NUMERIC | 2,179 | 2,770 | 13,372 | 591 | 685 | 858 |
| VARCHAR | 2,587 | 3,694 | 11,070 | 1,107 | 677 | 848 |
| 3컬럼 | 4,257 | 6,569 | 13,456 | 2,311 | 1,280 | 1,065 |

- 4차의 '정렬 모듈 밖 1,611'은 정렬 결과 쓰기가 아니라 파생 테이블을 리스트 파일로 남기는 비용이다(4차 develop 값 INT 1,608, 3컬럼 2,360과 NO_MERGE - 합친 값이 맞음). VARCHAR는 4차 1,624가 1,107보다 517 크다. 잘린 스택(54 샘플)으로는 설명되지 않고 원인은 확인하지 않았다(정렬 모듈 밖이라 이 PR 기준에 들지 않음).
- 처음 쓴 'LIMIT만 둔' 질의는 파생 테이블이 합쳐지고 LIMIT이 `inst_num()` 조건이 되어(plan: `sscan class: t`, term[1] instnum) 쓸 수 없었다. NO_MERGE는 plan에서 부질의 sscan + 바깥 `t` 스캔으로 확인.

## 추정 (PR 코멘트 표와 같음)

| | INT | NUMERIC | VARCHAR | 3컬럼 |
|---|---|---|---|---|
| 이 PR 기준 몫 (정렬 몫 - 정렬 모듈 밖 - 출력 튜플) | 2,817 | 3,666 | 5,627 | 3,914 |
| 고친 뒤 (추정) | 2,519 이하 | 2,549 이하 | 3,136~3,869 | 3,226 |

근거: loser tree 비교 행당 log2(런 수), VARCHAR 시뮬 8.00번(코드 68.9%), 비교 한 번 68(INT 병합 비교)~254(VARCHAR 병합 비교), VARCHAR 다시 만드는 창 3,504,022번 x 463 또는 0, NUMERIC 창 미측정(567 이하), 3컬럼 창 1번 x 426, INT 버퍼 안 868(`order by l_partkey, l_comment`).

## Runtime Verification

- 스크립트·출력: `.git_ignored_dir/scratch/pr8906/r5/` (setup_dev.sh, run_m.sh, run_nm.sh, outside.py, trunc.py, anchor.py, `*.nm.sql`). perf `.data`는 읽은 뒤 지운다.
