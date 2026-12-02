# PR 8614 정적 코드 리뷰

> **TL;DR** (Non-blocking) MVCC 통계를 켜면 동일한 배치 스캔의 가시성 판정 집계가 빌드에 따라 달라진다.

## Summary

검토 커밋은 aab8ac8607a681e09be9c5925d80ee5f1295e631이다. 엔진 코드만 읽었으며 빌드와 테스트는 실행하지 않았다.

## Findings

- [P2] src/storage/heap_file.c:8652. 페이지 기준을 통과하고 INSID가 남은 커밋 행은 release에서 mvcc_satisfies_snapshot을 건너뛴다. 이 함수가 기록하던 Num_mvcc_snapshot_ext의 visible 집계가 누락된다. DELID로 건너뛴 행의 invisible 집계도 마찬가지다. optdebug는 heap_page_check_word_decision에서 기존 함수를 호출하므로 같은 행을 집계한다. MVCC 스냅샷 통계 수집 중에는 페이지 단축 판정을 끄면 기존 집계를 유지할 수 있다.
- src/storage/heap_file.c:8610. heap_page_is_bestspace가 이미 같은 래치 아래에서 슬롯 0을 PEEK한다. 같은 청크에서 HEAP_CHAIN을 다시 가져오는 호출은 첫 조회 결과를 재사용해 줄일 수 있다. 성능 영향은 측정하지 않았다.
