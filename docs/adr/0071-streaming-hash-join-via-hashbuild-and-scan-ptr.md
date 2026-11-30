---
status: accepted
date: 2026-11-30
issue: CBRD-28345 (`docs/tla/CBRD-28345/HashJoinPipeline.tla`, claims C1–C7, `RESULT: OK` run `.git_ignored_dir/scratch/tla/CBRD-28345-20261130-143842-1781445`)
---

# 스트리밍 해시 조인은 HASHBUILD_PROC과 scan_ptr 해시 프로브 단계로 단일화하고 구 HASHJOIN_PROC을 폐기한다

CUBRID의 기존 `HASHJOIN_PROC`은 빌드 입력, 프로브 입력, 조인 결과를 모두 임시 리스트 파일(`QFILE_LIST_ID`)에 물질화해 다단 해시 조인에서 명령어 수의 3분의 1 이상을 리스트 파일 쓰기·읽기에 소비한다(TPC-H SF1 Q9 5단 강제 8.35G → 16.31G, SF10 Q21 warm 0.72초 → 8.77초). 이를 해소하기 위해 해시 조인을 **`HASHBUILD_PROC`(`aptr`) + 구동 스캔의 `scan_ptr` 해시 프로브 단계(`func_vector[level] = qexec_execute_hash_probe`)** 단일 구조로 교체하고, 구 `HASHJOIN_PROC` 경로는 폐기한다.

빌드 입력은 리스트 파일 없이 `HASHBUILD_PROC`으로 직접 스트리밍하며(정렬·머지·파생 `UNION`/`GROUP BY`/`CTE`처럼 본래 리스트를 만드는 하위 노드만 `TARGET_LIST`로 읽음), 조인 방향은 계획 시점 `qo_hjoin_cost`가 결정한다(`INNER`는 작은 쪽, `LEFT`/`SEMI`/`ANTI`는 안쪽, `RIGHT`는 `JOIN_LEFT`로 스왑). 해시 테이블 페이로드는 ADR 0016(`qfile_tuple_layout.h`) MinimalTuple 포맷을 `MHT_HLS_TABLE` 계열 obstack(bump-arena)에 그대로 패킹한다. 실제 상주 바이트(버킷·엔트리·패킹된 튜플 본문·스필 I/O 버퍼)가 노드당 독립 예산 `max_hash_list_scan_size`(기본 8 MB, 다단 조인은 단계당 독립 적용)를 넘으면 하이브리드 해시 스필로 전환해 파티션 0만 메모리에 남기고 파티션 `1..P-1`은 이미 패킹된 튜플 바이트를 재직렬화 없이 `QFILE_LIST_ID`로 순차 복사한다(파티션 0 자체가 예산을 넘기는 극단 스큐에서는 파티션 0도 축출). NULL 프로브 키는 스필하지 않고 Phase 1에서 즉시 버리거나(`INNER`/`SEMI`) 방출한다(`LEFT`/`ANTI`). Phase 2는 정방향으로 스필 파티션을 하나씩 비우며, 단일 빌드 파티션이 예산을 넘는 극단 스큐에서는 빌드 청크별 다중 패스와 프로브 행당 1비트 매치 비트맵(`p2Matched`)으로 `LEFT`/`SEMI`/`ANTI` 정합성을 유지한다. `scan_manager.c`의 `HASH_LIST_SCAN`용 `HASH_METH_HYBRID`는 이미 물질화된 파생 테이블 스캔이므로 그대로 유지한다.

## Considered Options

- **`HASHJOIN_PROC` 내부만 스트리밍으로 개조 + 비적격 자식 폴백 유지**: 다단 해시 조인 체인·`px_scan` 병렬 프로브·`expr_batch` 힙 페이지 필터와 맞물리지 못하고, 구/신 이중 실행 경로와 테스트 매트릭스를 영구히 떠안는다. 폐기했다.
- **파이프라인 합산 메모리 상한(`BudgetPolicy = "pipeline_cap"`)**: 다단 해시 조인에서 앞 단계 파티션 0까지 연쇄 축출해야 하고 기존 `HASH_LIST_SCAN` 및 PostgreSQL `work_mem`의 노드당 예산 모델과 어긋난다. 노드당 독립 예산(`per_node`)을 채택했다.
- **해시 조인 내 `HASH_METH_HYBRID` 유지**: 기존 `query_hash_join.c`의 `HASH_METH_HYBRID`는 이미 디스크에 물질화된 빌드 리스트로 매 프로브마다 랜덤 점프(`QFILE_TUPLE_SIMPLE_POS`)하는 모드다. 빌드 리스트를 만들지 않는 스트리밍 빌드에서는 전제가 성립하지 않으며 순차 파티션 스필이 이를 엄격히 지배한다.
- **Phase 2 파티션별 Role Reversal 및 `small LEFT JOIN big` outer-build**: `scan_ptr`의 `val_list` 복원 방향이 뒤집히고 `LEFT`/`SEMI`/`ANTI`에 빌드 측 `matched` 비트 추적과 종료 후 미매치 스캔이 더해져 본 티켓 복잡도가 배로 커진다. 후속 티켓으로 분리한다.

## Consequences

- `qexec_execute_mainblock_internal`이 구동 스캔을 열기 전에 `scan_ptr` 체인 전체의 `HASHBUILD_PROC` `aptr`을 끝내므로, 모든 단의 해시 테이블과 런타임 필터가 구동 스캔 첫 행 전에 준비되고 빈 빌드 조기 종료도 그대로 동작한다.
- ADR 0069(C4)에 따라 `dptr` 상관 부질의·저장 함수 SQL이 붙은 `scan_ptr` 체인에서는 구동 스캔의 영구 페이지 래치(`fixed_scan`, `covered_visit`, `page_batch`)를 잡지 않는다.
- `LIMIT K` 조기 종료·오류·사용자 취소 시 Phase 2 드레인을 즉시 차단하고 모든 해시 테이블·스필 파일·`probeState`·`rtf` 포인터를 해제해 `xcache` 클론 재실행 오염(C5)을 막는다.
- `qo_hjoin_cost`는 스트리밍 비용·실제 튜플 바이트 기반 스필 비용·병렬 비용을 반영하도록 갱신하고, `SET TRACE`는 `HASH BUILD`/`HASH PROBE`/스필/RTF/병렬 스레드 정보를 출력하되 `qo_plan_fprint`의 `h-join` 표기는 유지한다.
- 검증: `docs/tla/CBRD-28345/HashJoinPipeline.tla` (TLC 20/20 PASS + Apalache `IndInv` PASS + 11 mutant kill + 5 witness; 특히 `mutant-multipass-left-early-null`이 `p2Matched` 비트맵 필요성을, `mutant-no-disarm-xcache`가 클론 재초기화 필요성을 입증).
