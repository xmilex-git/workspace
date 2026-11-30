---
status: accepted
date: 2026-11-30
issue: CBRD-28345 (`docs/tla/CBRD-28345/ProbeExchangeQueue.tla`, claims C1, C5, C6, C7)
---

# 직렬 구간 뒤 해시 프로브는 실제 누적 바이트 문턱에서 공유 유계 MPMC 버퍼 풀 큐로 병렬 승격한다

`A nl B nl C hj D hj E`처럼 구동 스캔 `A`가 `parallel_scan_page_threshold` 미만(예: 1페이지 이하 소규모 테이블·인덱스 스캔)이지만 직렬 NL 확장 `A ⋈ B ⋈ C`가 대량의 행을 생산하는 질의에서는 구동 스캔이 직렬로 실행되어 후속 해시 프로브(`D`, `E`)까지 단일 스레드에 묶인다. 기존 물질화 해시 조인은 `A ⋈ B ⋈ C`를 임시 리스트에 전부 기록한 뒤 리스트 페이지 수로 병렬도를 결정했으나, 스트리밍 해시 조인에서는 임시 리스트 없이 직렬 구간과 병렬 프로브를 연결하는 **적응적 직렬→병렬 프로브 교환 큐**(Graefe, *Encapsulation of Parallelism in the Volcano Query Processing System*, Proc. ACM SIGMOD 1990, pp. 102–111)를 도입한다.

## 결정

1. **분배 지점**: 체인의 단계 번호(`dist_stage_idx`, `1..depth-1`)로 일반화해 구조체에 보관하고, 이번 구현에서는 **첫 `TARGET_HASH_PROBE` 단계 직전**으로 고정한다. 구동 스캔이 이미 `px_scan` 병렬 스캔으로 실행 중이면 이 큐를 사용하지 않는다.
2. **실제 바이트 기반 동적 승격 및 워커 수 산정**: 옵티마이저 추정치가 아니라 분배 지점을 실제로 통과한 행의 패킹 바이트(`serial_bytes`)를 누적한다. `parallel_hash_join_page_threshold` 페이지 미만인 동안은 리더가 직렬로 처리해 소규모 질의의 오버헤드를 0으로 유지한다. 실제 누적 바이트가 문턱을 처음 넘으면 **1회만** 승격을 시도한다(실행 중 큐 적재량에 따른 추가 증설 없음):
   - 먼저 `base_deg = compute_parallel_degree(parallel_type::HASH_JOIN, actual_pages, hint_deg)`로 기본 병렬도와 CUBRID 병렬 정책(`PARALLEL(N)` 힌트, `NO_PARALLEL_HASH_JOIN`, `system_operation`, 코어 수)을 검증한다(`base_deg < 2`면 직렬 유지).
   - 자동 모드(`hint_deg < 0`)에서는 체인 내 모든 해시 조인 단계(`dist_stage_idx .. depth-1`)의 `HASHBUILD_PROC`이 사용한 빌드 워커 수의 최댓값(`max_build_deg = max(bs->px_num_threads)`)을 조회해 `deg = max(base_deg, min(max_build_deg, parallelism, cores))`로 목표 워커 수를 정한다. 즉 체인의 가장 큰 병렬 해시 빌드와 동일한 병렬도를 그대로 승계하며, 모든 빌드가 소규모(직렬)인 경우에는 `base_deg`를 하한으로 사용한다.
   - `worker_manager::try_reserve_workers(deg)`로 풀 여유에 따라 1회 예약(다운그레이드 허용, 2 미만이면 직렬 유지)한다.
3. **공유 유계 MPMC 큐(`parallel_query::thread_safe_queue`) 고도화 및 2-큐 버퍼 풀**:
   - 공유 읽기전용 해시 테이블(`HT_k[0]`)이므로 키 해시 분배나 워커별 전용 채널 대신 단일 공유 `work_q`에서 워커들이 버퍼 단위로 꺼내 처리하고, 빈 버퍼를 `free_q`로 돌려보낸다. 고정 개수 `NB`개의 풀 버퍼(예: `4 × W`, 버퍼당 32 KiB)로 메모리 상한과 역압(backpressure)을 강제한다.
   - 기존 `px_thread_safe_queue`의 구조적 결함(락 없는 `notify_one`으로 인한 lost wakeup, 랩어라운드 시 `m_enqueue_pos`/`m_dequeue_pos` 점프로 인한 `size()`·시퀀스 오염, `m_mutex` 보유 중 1ms 스핀 대기 및 `m_push_completed` 시 잔여 항목 유실, 큐가 찬 상태의 중단에서 생산자를 깨우지 못하는 문제, 캐시 라인 false sharing 및 `% capacity` 나눗셈)을 제거한다. 2의 거듭제곱 크기 시퀀스 번호 기반 유계 MPMC 링 버퍼(`& mask` 인덱싱, 슬롯·인덱스·대기자 카운터 `alignas(64)` 격리, Dekker `seq_cst` 대기자 프로토콜과 순수 통지 대기 `wait()`로 1ms 폴링 제거·무경합 고속 경로 락·시스템콜 0회, `push_last()` 시 잔여 항목 완전 드레인, `abort()` 시 `m_not_empty`·`m_not_full` 양쪽 `notify_all()`)로 재설계한다.
4. **행 포맷 및 버퍼 초과(oversize) 행**:
   - 패킹 포맷은 스필 프로브 행(상위 `val_list` 값 포함 ADR 0016 MinimalTuple, `qfile_tuple_layout.h`)과 동일하게 쓰고, 워커 복원은 Phase 2 스필 복원 함수(`hjoin_restore_upstream_tuple`)를 공유한다.
   - 단일 행이 기본 버퍼 크기를 넘으면 공유 MPMC 큐에서 여러 워커가 조각을 갈라 갖는 분할 손상을 막기 위해 현재 부분 버퍼를 먼저 내보낸 뒤, 풀 버퍼 크레딧 토큰 1개에 단일 행 전용 `oversize_data`(`malloc`)를 부착해 원자적으로 1개 버퍼로 전송한다. 워커가 소비 직후(또는 중단 시 리더가 워커 조인 뒤) `free()`로 회수한다.
5. **종료·오류·중단·제외·스필 규칙**:
   - 정상 EOF는 잔여 부분 버퍼 플러시 후 `work_q.push_last()`로 알리고, `LIMIT` 도달·워커 오류·리더 오류/취소 시 공유 `interrupt` 설정과 함께 `work_q.abort()` 및 `free_q.abort()`를 호출해 큐가 완전히 찬 상태에서도 리더와 모든 워커를 즉시 깨운다. 모든 워커 조인(`wait_workers`) 뒤 리더가 풀 버퍼 전체와 미소비 `oversize_data`를 일괄 해제해 누수를 0으로 보장한다.
   - 순서 의존 블록(`XASL_SKIP_ORDERBY_LIST` 비병렬, `is_scan_order_result`, `CONNECT BY`, `ORDERBY_NUM`/비원자적 `LIMIT`), 행마다 값이 바뀌는 비결정적·세션 상태 식, `dptr` 상관 부질의, 비병렬 SP/메서드, `NO_PARALLEL_HASH_JOIN`은 `px_scan_checker`와 동일한 규칙으로 직렬을 유지한다.
   - 스필된 파티션의 행은 워커별 `w_probe_spill[p]`에 기록한 뒤 워커 조인 후 리더가 직렬 승격 전 스필과 합쳐 Phase 2에서 드레인한다.

## Considered Options

- **소비자별 전용 큐 + 라운드로빈 N행 배치 분배 + 버퍼 분할 전송**: 프로세스 간 셔플 엔진에 적합하나, 공유 메모리 스레드 엔진에서 해시 테이블이 읽기전용 공유이므로 키별·워커별 채널을 유지할 이유가 없다. 단일 공유 MPMC 큐가 워커 간 부하 균형(work-stealing)이 더 좋고 버퍼 수도 적다.
- **버퍼를 넘는 행을 여러 고정 버퍼에 분할 전송**: 공유 MPMC 큐에서 서로 다른 워커가 연속 버퍼를 나누어 꺼내면 행이 찢어진다. 풀 토큰 1개에 자기 완결형 `oversize_data`를 붙여 전송하면 분할 조립 비용과 교차 워커 손상을 모두 없앤다.
- **옵티마이저 추정 행 수로 시작 전 전환 결정**: NL 조인 추정 오차로 소량 질의가 불필요하게 스레드를 띄우거나 대량 질의가 직렬에 갇힐 수 있다. 실제 누적 바이트 문턱으로 전환한다.

## Consequences

- `ProbeExchangeQueue.tla`(TLC main/scale-1/liveness, Apalache `ExchangeIndInv`, 6개 mutant kill: 끝 신호 유실·버퍼 중복 소비·큐가 찬 상태 중단 깨우기 누락·버퍼 경계/초과 행 유실·워커 오류 묵살·중단 시 자원 누수, 5개 witness)로 안전성·활성·귀납성을 검증한다.
- 기존 `px_query_executor`도 고도화된 `px_thread_safe_queue`를 그대로 사용하므로 기존 lost-wakeup·wraparound 결함이 함께 해소된다.

## 구현 뒤 확정된 사실 (2026-12-01, 엔진 커밋 `dcecfd40e1`)

- **버퍼 전송 시점**: 리더는 행이 버퍼를 정확히 채웠다고 바로 보내지 않는다. 다음 행이 들어가지 않을 때 현재 버퍼를 보내고 그 행을 다음 버퍼로 넘긴다. 버퍼보다 큰 행만 즉시 보낸다.
- **빈 버퍼 선택**: 리더는 `free_q`에서 나오는 아무 버퍼나 받는다(번호가 가장 작은 버퍼가 아니다).
- **승격 시점의 행**: 문턱을 넘긴 그 행부터 큐로 들어간다. 풀 크기는 `min(4 × W, 64)`개, 버퍼는 32KiB다.
- **행 수 한도**: 워커가 정원을 넘는 첫 행을 만났을 때 한도를 올린다. 정원을 채운 행이 마지막 행이면 인터럽트 없이 정상 종료한다.
- **`px_query_executor`의 큐 사용**: 작업 하나가 오류로 끝나도 큐를 중단시키지 않고, 작업 추가는 큐가 찼을 때 기다리지 않는다. 대기 중인 작업이 있는 상태에서 작업 오류가 나도 멈추지 않는 것을 실행으로 확인했다.
- **trace 검증**: 기록된 실행 6건(직렬 유지, 승격 후 혼합 크기 12행, 워커 오류, 리더 오류, 승격 전·후 `LIMIT 1`)을 모델이 수락했고 위·변조 실행 2건을 거부했다. 위 세 가지(전송 시점, 버퍼 선택, 한도)는 이 과정에서 모델이 코드와 달랐던 부분이다. 승격 실패(`LeaderPromoteFail`)와 사용자 취소는 기록하지 못했다. 자세한 표는 `docs/tla/CBRD-28345/MAP.md`의 `## Trace validation`.
