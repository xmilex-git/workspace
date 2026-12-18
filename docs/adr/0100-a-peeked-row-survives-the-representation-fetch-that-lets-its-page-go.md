---
status: accepted
date: 2026-12-18
---

# PEEK 레코드는 representation을 가져오며 놓일 수 있는 페이지를 넘어 살아야 한다: 읽는 함수가 복사하고, 스캔은 페이지의 자리와 LSA로 다시 읽고, 배치는 배운 representation을 실행이 끝날 때까지 붙잡는다

`heap_attrinfo_read_dbvalues ()`는 레코드의 representation ID를 읽고, attribute cache가 그 representation도 마지막 representation도 쥐고 있지 않으면 `heap_attrinfo_recache ()` → `heap_classrepr_get ()`으로 가져온 뒤 값을 읽는다. representation이 클래스 representation 캐시에 없으면 클래스 레코드를 읽고(`heap_classrepr_get_from_record ()` → `heap_get_class_record ()`), 그 페이지의 `pgbuf_ordered_fix ()`가 조건부 래치에 실패하면 이 스레드가 쥔 힙 페이지를 놓았다가 다시 잡는다(`page_was_unfixed`). 래치 유지 스캔(병렬 순차 스캔 포함), 페이지 배치, 통계 스캔은 그 힙 페이지 안을 직접 가리킨 레코드(PEEK)를 넘기므로, 그 사이 다른 세션이 페이지를 바꾸거나 버퍼가 페이지를 다른 프레임에 다시 올리면 옮겨진 바이트를 representation ID나 값으로 읽는다(CBRD-29127, CBRD-29097). develop `260f0ef2c6`의 행 단위 경로와 병렬 순차 스캔은 읽은 뒤에 LSA만 비교하고, 배치의 투영 단계는 비교하지 않는다. 인덱스 스캔의 힙 단계는 행을 COPY로 읽으므로 해당하지 않는다(인덱스 spec은 래치 유지 스캔이 아니다: `qexec_execute_mainblock_internal ()`의 `specp->fixed_scan`).

## 결정

1. **읽는 함수가 지킨다.** `heap_attrinfo_read_dbvalues ()`는 레코드가 PEEK(`area_size < 0`)이고 이번 읽기가 representation을 가져올 때만, 가져오기 전에 레코드를 attribute cache가 가진 버퍼에 복사하고 그 사본에서 값을 읽는다. 호출 66곳의 읽기 자체가 한 번에 안전해지고 COPY 호출자는 그대로다. 복사는 representation이 바뀔 때만 한다(행마다가 아님, ALLOC-01). 버퍼는 커질 때만 늘리고 `heap_attrinfo_end ()`에서 놓으며, attribute cache를 읽는 스레드와 끝내는 스레드가 다를 수 있으므로 전역 힙에 둔다(ALLOC-08).
2. **순차 스캔은 페이지의 프레임 또는 LSA가 바뀌었을 때 행을 COPY로 다시 읽는다.** `scan_next_heap_scan_rows ()`와 `px_scan_slot_iterator.cpp`는 PEEK할 때의 watcher 프레임 포인터를 LSA와 함께 기억하고, 기존 재시작 검사에서 둘 중 하나라도 바뀌면 다시 읽는다. LSA만 보면 바뀌지 않은 채 다른 프레임에 다시 올라온 페이지를 놓친다. `page_was_unfixed`를 보면 아무것도 바뀌지 않았을 때도 필터를 다시 평가한다.
3. ~~인덱스 스캔의 힙 단계는 행을 COPY로 다시 가져온다~~ (2026-12-18 철회). 1·2라운드는 `scan_next_index_lookup_heap ()`과 병렬 `finish_heap_row ()`가 행을 PEEK한다고 읽고 이 결정을 내렸다. 두 함수는 `scan_id->fixed`(인덱스 spec은 늘 false)를 넘겨 COPY로 읽고, 비트맵 힙 단계는 페이지 사본에서 읽는다. develop + 900002에서 직렬 인덱스 스캔은 클래스 레코드를 읽을 때 힙 페이지를 쥐지 않았고, 병렬 key-order walker는 쥐었지만 복사한 행을 바르게 읽었다. 인덱스 경로는 바꾸지 않는다.
4. **페이지 배치는 페이지를 놓지 않는다.** 배치는 이미 representation을 행을 모으기 전에 배운다(`scan_batch_collect_chunk ()`). plan은 배운 representation의 캐시 참조를 `expr_batch_plan_free ()`까지 쥐고, 캐시가 붙잡지 못하는 representation(`idx_incache < 0`)은 배우지 않아 그 행을 행 단위 경로로 넘기며, 컬럼을 디코딩하지 않는 plan(`repid_set` 없음)도 attribute cache의 마지막 representation으로 걸러 모은다. 그래서 투영과 필터의 fetch는 늘 캐시 hit이다. 청크를 넘기는 계약("a FALLBACK from any node leaves nothing of the chunk anywhere", `expr_batch.h`)과 CBRD-27361 모델의 가정("blocking node 아래에서 ordered fix가 페이지를 놓지 않는다")을 그대로 지킨다. plan은 실행 하나를 넘어 살지 않으므로(`scan_batch_keep_free ()`, `qexec_clear_access_spec_list ()`) 참조는 정상 종료·오류·인터럽트·세션 강제 종료 모두에서 그 자리에서 놓인다.
5. **환경 가정: 스캔이 클래스 락을 쥔 동안 그 클래스의 representation 캐시 항목은 decache되지 않는다.** `heap_classrepr_decache ()`의 호출자는 `tx_transient_class_registry::decache_heap_repr ()` 하나이고, 클래스 레코드를 바꾼 트랜잭션(`log_cleanup_modified_class_list ()`)이나 시스템 연산(`log_sysop_abort ()`)이 끝날 때만 부른다. 클래스 레코드를 바꾸는 변경은 SCH_M을 잡으므로 스캔의 IS/S 클래스 락과 겹치지 않는다. 스펙의 `ASSUME EnvNoDecacheUnderClassLock`이고, 가정을 빼면 결정 4가 깨진다(`mutant-decache`).
6. **재현용 fault injection은 실제로 페이지를 놓을 수 있는 자리에서, 실제와 같은 방식으로 놓는다.** 900002는 `heap_classrepr_get_from_cache ()`의 두 miss 분기 중 클래스 페이지를 쥐지 않고 클래스 레코드를 읽는 자리에서 이 스레드의 다음 `pgbuf_ordered_fix ()`를 무장한다(`pgbuf_fi_ordered_letgo ()`, debug 전용). 클래스 레코드의 fix는 조건부 래치가 실패한 경로를 타서 순서상 뒤의 ordered 페이지만 놓고, 다시 잡기 전에 5초 기다린다. `pgbuf_ordered_callback ()`으로 놓으면 쥔 영구 페이지가 남을 때 assert한다(병렬 key-order walker가 쥔 B-tree 리프). PR 9307의 900001은 `heap_attrinfo_recache ()`에서 캐시 hit에도 페이지를 놓게 해, 코드가 할 수 없는 상황을 만든다(`mutant-opt-hit-fi-recache`). 9307이 먼저 머지되면 900001을 이 자리로 합친다.

검증: `docs/tla/CBRD-29127/` (PeekReprFetch), claim C1~C6. 결과는 MAP.md `## Result`의 `tools/tla/tla-check --final` run.

## Considered Options

- **호출자가 복사(PR 9307의 `read_peeked_row ()` 모양)**: 기각. 넣은 자리만 보호되고, 생산자 복사와 같은 검사가 각 경로에 따로 생긴다. 9307이 먼저 머지되면 그 두 호출은 직접 호출로 되돌린다.
- **배치: 읽을 때마다 `page_was_unfixed`를 보고 남은 행을 행 단위 경로로(resume)**: 기각. 이미 내보낸 행이 있는 청크를 넘기게 되어 FALLBACK 계약이 깨지고(`mutant-opt-resume-fi-recache`), 체인 소비자 3곳(qexec 체인, 병렬 drain, 해시 조인 build)이 넘길 자리를 따로 받아야 한다. 청크 처음부터 넘기면 행이 두 번 나간다(`mutant-opt-whole`).
- **representation 가져오기가 페이지를 놓지 않게(순서 없는 대기)**: 기각. 클래스 레코드 페이지를 쥔 쓰기 스레드와 힙 페이지를 쥔 스캔이 서로 기다리면 래치 deadlock은 감지되지 않는다. ordered fix가 있는 이유다.
