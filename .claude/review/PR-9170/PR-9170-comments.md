# PR #9170 리뷰 코멘트 초안

> 아래 메타데이터(Review Event)는 GitHub API 파라미터용이며 코멘트 본문에 넣지 않는다.

---

## 1. Engine PR: `CUBRID/cubrid#9170` (`db8898dff68fd1600232ae58b4a3bd3ff83d5ccc`)

- **Review Event:** `APPROVE`

### Top-level comment

D-1, D-2, D-4, D-6, D-17 수정은 모두 코드와 실행 결과 모두 확인했습니다. D-7 힙 섹터 정렬과 D-6 파티션 쪽 초기화에 대해 참고 의견 두 건을 인라인으로 남깁니다.

### Inline comment 1 -- `src/query/scan_manager.c:6054` (RIGHT)

`scan_heap_scan_page_list ()`가 모은 `partsect_ftab`은 직렬(`scan_heap_next_listed_page ()`)과 병렬(`ftab_set::split ()`, `m_granules`) 모두 0번부터 선형 순회만 하고, `heap_page_list_fix_next ()`도 이전 페이지를 먼저 놓은 뒤 섹터 안 64페이지(1 MB)를 오름차순으로 읽습니다. `file_manager.c`가 `PART_FTAB`과 `FULL_FTAB`의 페이지 단위(1,000~2,040섹터)로 이미 VSID 오름차순을 유지하므로 정렬을 빼도 16 KB 무작위 I/O로 돌아가지 않고 `optdebug` `medium` 975건도 모두 통과합니다.
그런데 지금 `scan_heap_scan_sort_sectors ()`는 다른 테이블을 `DROP`해 앞쪽 섹터를 재사용한 1,687섹터 힙에서 `FULL_FTAB` 두 페이지가 겹치자 `qsort`로 폴백해 `LIMIT 1` 1,000회 기준 develop(`2.348G` insns)보다 문장당 약 +15K insns(`2.363G`, release `csql -S`) 더 들었습니다.
`file_collect_data_sectors ()`에서 `FULL_FTAB`을 `PART_FTAB`보다 먼저 모으고 여기 정렬 호출을 빼서 재 보니 단조 적재 `t_small`(11섹터)·`t_big`(1,667섹터) 모두 `LIMIT 1` 첫 행이 `1`로 유지되고, 1,000회 `LIMIT 1`이 단조 `1.824G`(PR `1.877G`), 재사용 `1.829G`(PR `2.363G`)로 줄었습니다. 정렬 자체를 없애는 방향도 검토해 보시면 어떨까요?

### Inline comment 2 -- `src/query/stream_to_xasl.c:6255` (RIGHT)

`pruningset_to_spec_list ()` (`src/query/partition.c`)에서도 `PARTITION_SPEC_TYPE`을 `malloc`으로 할당한 뒤 `page_list_keep`만 초기화하고 `page_list_keep_snapshot`, `page_list_keep_npages`는 비워 두고 있습니다. 빈 파티션(`HFID_IS_NULL`)처럼 `page_list == NULL`인 경로에서 `scan_heap_scan_set_page_list ()`가 `spec->curent->page_list_keep_snapshot`을 `hsidp->page_list_build`로 복사하므로(`sector_order == false`라 분기는 안 타지만) 같은 자리도 함께 초기화해 두는 것은 어떨까요?

---

## 2. Public TC PR: `CUBRID/cubrid-testcases#4993` (`9127dc7c36f5fdcbf0ddccf142ff1a409cbc3305`)

- **Review Event:** `APPROVE`

### Top-level comment

develop merge-base(`6ec6ac955c`) `optdebug`에서 NOK, PR 빌드 CI(`sql` optdebug, `sql_by_cci` release)에서 OK 확인했습니다.

---

## 3. Private TC PR: `CUBRID/cubrid-testcases-private-ex#5740` (`f09fbedd4934f30d8be9493b4c48030cbcf92a41`)

- **Review Event:** `APPROVE`

### Top-level comment

develop merge-base(`6ec6ac955c`) `optdebug`에서 Case 1·2 OK / Case 3 NOK, PR 빌드 CI(`shell` shard 18 optdebug)에서 OK 확인했습니다.
