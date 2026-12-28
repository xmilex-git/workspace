# PR #9170 코드 리뷰 보고서 (r2, 증분)

**PR:** [CUBRID/cubrid#9170](https://github.com/CUBRID/cubrid/pull/9170)
**제목:** [CBRD-28748] (r1 보고서와 같음)
**작성자:** soheejung-cs
**HEAD SHA:** `70775a2a6f` (r1 `db8898dff6` 이후: `96a1d305e6` + develop `e0cedd8243` 병합, `--cc` 충돌 hunk 0)
**JIRA:** CBRD-28748 / 연관: CBRD-28753 (성능 항목 하위 작업)
**TC PR:** CUBRID/cubrid-testcases#4993 (`4f23fc47fb`, develop 병합만) / CUBRID/cubrid-testcases-private-ex#5740 (`20b6a9f314`, develop 병합만)
**리뷰 일시:** 2026-12-14
**리뷰 결정:** 엔진 PR 새 리뷰 없음(r1 APPROVE 6323480675 유지), 두 스레드에 답글 4908718765 / 4908718893 게시(사용자 결정 '아니다 CBRD-28753 에서 한다니까 넘기자'; 그 앞의 REQUEST_CHANGES 지시는 게시 전 취소) / TC PR 두 건 새 리뷰 없음(r1 APPROVE 유지) -- review session judgment (P41)

> **TL;DR** (Non-blocking): `96a1d305e6` 이 r1 인라인 2(`pruningset_to_spec_list ()` 미초기화)를 고쳤다. 정렬 제거(인라인 1)를 CBRD-28753 로 넘기는 작성자 반박은 근거가 맞아 받아들인다.

## Summary

- **변경 요약**: `src/query/partition.c` 에서 `malloc` 한 `PARTITION_SPEC_TYPE` 의 `page_list_keep_snapshot`, `page_list_keep_npages` 를 0 으로 초기화(3줄).
- **주요 이슈**: 없음
- **확인 필요 사항**: CBRD-28753 본문 표에 FULL -> PART 수집 + 정렬 제거 항목이 아직 없음(답글로 기록 요청).

---

## Findings

없음

- 인라인 2 수정: `PARTITION_SPEC_TYPE` 할당 지점은 `partition.c:975` 한 곳뿐이고, `stream_to_xasl.c:6238-6239` 의 비분할 spec 초기화와 짝이 맞다.
- 인라인 1 반박: 재사용 힙은 `FULL_FTAB` 두 페이지의 VSID 구간이 겹쳐 수집 순서가 VSID 순서와 다르다. 정렬을 빼면 그 힙에서 `ORDER BY` 없는 질의의 읽는 순서가 develop 과 달라진다. r1 측정은 `LIMIT 1` 첫 행과 집계만 맞췄으므로 반박이 짚은 범위(sql·shell 답안 전체, `file_manager` 수집 순서)는 r1 이 확인하지 않은 부분이다. 결과를 바꾸지 않는 성능 제안이므로 이 PR 의 차단 사유가 아니다(P11, P41).

## JIRA -> Engine PR

r1 표 그대로(D-1, D-2, D-4, D-6, D-17 충족). D-6 의 남은 자리(`partition.c`)가 `96a1d305e6` 에서 채워졌다. 판정: 충족.

## TC PRs

두 TC PR 의 `cbrd_28748.sql` / `.answer` / `cbrd_28748.sh` blob 이 r1 헤드와 같다(`449d231e40`, `deb28c817e`, `258ad92788`). 판정: r1 APPROVE 유지.

## TLA+ Verification

해당 없음: `96a1d305e6` 은 `malloc` 직후 한 스레드가 채우는 구조체 필드 두 개의 초기화이며 공유 상태나 스레드 순서를 바꾸지 않는다.

## Runtime Verification

- 빌드: `70775a2a6f` optdebug `~/optdebug/CUBRID-pr9170-r2` (`libcubrid.so.11.5` `b8ea81e4316a...`), release `~/release/CUBRID-pr9170-r2` (`8f59ee249417...`), 둘 다 green.
- 빈 파티션 스모크(SA optdebug, `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`, `.git_ignored_dir/scratch/pr9170/smoke/ep.sql`): 3-파티션 `t_ep`(p2 빈 파티션) 50행, `count(*)`/`sum(b)` 50/1275 네 질의 모두 일치, 크래시 0.
- gdb(`query_executor.c:17116`, 17회): 빈 파티션 p2 도 HFID 를 가져 모든 파티션 open 이 자기 page list 를 받았다(`snap` 3~6). 수정이 막는 `page_list == NULL` + `curent != NULL` 경로는 이 스모크에서 닿지 않았다 -> 수정 효과는 정적 확인(할당 지점 1곳), 답글도 결과 일치만 적음.
- CI `/run all`(작성자, 70775a2a6f)은 기다리지 않음(P40).
