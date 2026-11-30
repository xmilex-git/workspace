---
status: accepted
date: 2026-11-30
issue: CBRD-28345 (`docs/tla/CBRD-28345/ParallelHashBuild.tla` + `ParallelHashProbe.tla`, claims C1, C3, C5, C6, C7, `RESULT: OK` run `.git_ignored_dir/scratch/tla/CBRD-28345-20261130-143842-1781445`)
---

# 스트리밍 해시 조인의 병렬 실행은 2-웨이브 라딕스 공유 빌드와 공유 읽기전용 px_scan 프로브로, 런타임 필터는 공통 도메인 정규화 블록 블룸으로 통일한다

스트리밍 해시 조인에서 `px_query_task.cpp:158-229`는 `aptr` 작업 완료 직후 `xasl->list_id`만 보존하고 `qexec_clear_xasl_for_parallel_aptr()`로 나머지 노드 상태를 해제하므로 `build_state`를 보관하는 `HASHBUILD_PROC` 자체는 `px_query_executor` 작업에서 제외(메인 스레드에서 2-웨이브 `px_scan` 병렬 빌드로 실행)한다. 프로브 블록의 다른 비상관 `aptr` 서브쿼리와 문장 내 다른 서브쿼리는 기존 `px_query_executor` 병렬성을 유지한다. 해시 조인 자체의 병렬화는 **2-웨이브 라딕스 병렬 빌드(`ParallelHashBuild`) + 공유 읽기전용 `px_scan` 병렬 프로브 및 단계별 동기화 Phase 2(`ParallelHashProbe`)**로 수행한다.

병렬 스캔 적격 `HASHBUILD_PROC`은 Wave B1에서 `px_scan` 워커들이 각자 전용 라딕스 버퍼와 로컬 블록 블룸 RTF에 락·원자연산 없이 적재하고(예산 초과 시 워커별 순차 스필, 극단 스큐 시 파티션 0 축출), 리더 배리어에서 로컬 RTF를 비트 OR 병합·스필 리스트를 $O(W)$ 링크·공유 `HT[0]` 버킷 배열을 1회 정확 크기로 할당한 뒤, Wave B2에서 워커별 서로소 라딕스 슬라이스만 공유 `HT[0]`에 lock-free로 삽입해 불변으로 공개한다(워커 버퍼는 리더/전역 allocator가 소유해 cross-thread `db_private_free`를 차단). 프로브 단계에서는 `px_scan` 워커들이 단 1개의 공유 읽기전용 `HT_k[0]`을 복사 없이 읽으며 스필 행만 워커별 `wSpill_k[w]`에 기록하고(상위 `val_list` 포함), 워커는 자기 Phase 1 EOF에서 공유 HT를 해제하지 않는다. 리더가 웨이브 종료 후 `wSpill_k[*]`를 합치고 이전 단계 HT를 해제한 뒤 다음 파티션의 공유 HT 1개만 올려 `SCAN_TYPE::LIST` 병렬 프로브를 단계별로 진행한다. 구현 뒤 실측에서 2-웨이브 빌드의 병목(메모리 대역폭, 소규모 빌드 오버헤드, 슬라이스 편중)이 드러나면 1-Wave CAS 공유 삽입, 직렬/병렬 전환 문턱 조정, Wave B2 동적 라딕스 work-stealing 등 후보 구조를 검토한다.

런타임 필터는 기존 정수·DATE 전용 exact-set(CBRD-27361)을 폐지하고 **단일 통합 64비트 워드 2비트 블록 블룸 런타임 필터**(단일 64비트 워드 내 2비트 검사, 다중 컬럼·전 타입, 다단 푸시다운, 4096행마다 통과율 검사 후 적응적 비활성화)로 통일한다. CUBRID는 `NUMERIC`의 메모리(17B 부호-크기 빅엔디안)와 디스크(3B 헤더 + 1/5/9/13/17B 가변, 부동 `NUMERIC` 정규화 필요) 포맷이 다르고, `CHAR`/`VARCHAR`가 255B 이상 LZ4 압축·`CHAR(N)` 공백 패딩·빈 문자열 NULL 모드·비바이너리/한국어 collation weight(`MHT2STR_COLL`)를 가지므로 원시 힙 바이트 직접 해싱은 오탐(false negative, C3 위반)을 낸다. 따라서 **빌드·프로브·RTF 3곳 모두 컴파일 시점 `domain_decide_hash_join_key()`(CBRD-27583)가 확정한 공통 도메인 키에 `qdata_hash_scan_key(..., UINT_MAX)` + 64비트 finalizer를 동일하게 적용**한다. `expr_batch` 힙 페이지 고속 RTF 경로는 `DOMAIN_HASH_KEY_AS_IS`뿐 아니라 **CBRD-27583으로 컴파일 시점 변환이 고정된 `DOMAIN_HASH_KEY_CONVERTED`까지** 지원한다(`SHORT`/`INT`→`BIGINT`, `INT`/`FLOAT`→`DOUBLE`, `INT`/고정 `NUMERIC`→고정 `NUMERIC` 스케일 상승, `CHAR`↔`VARCHAR` 및 동일 codeset 교차 collation의 `common_collation_id` 적용 — LZ4 해제·공백 제거 포함). 문자셋 변환, 문자열↔숫자/날짜 변환, 부동 `NUMERIC`, `JSON`, 스크래치 한도 초과 압축 문자열만 행 경로(`DB_VALUE` 변환 후 `qdata_hash_scan_key`)로 폴백한다.

## Considered Options

- **프로세스 간 Exchange/Table Queue 셔플 병렬 해시 조인**: CUBRID는 단일 프로세스 공유 메모리 스레드 엔진(`cubthread`)이며 구동 스캔 자체가 병렬(`px_scan`)인 주 경로에서는 프로브 전체 행을 셔플할 필요 없이 공유 읽기전용 HT를 직접 읽는 쪽이 유리하다. 단, `A nl B nl C hj D hj E`처럼 구동 스캔이 `parallel_scan_page_threshold` 미만으로 직렬 실행되면서 NL 확장 결과가 대량인 경우는 ADR 0073의 적응적 직렬→병렬 프로브 교환 큐(공유 유계 MPMC 버퍼 풀)로 보완한다.
- **워커마다 해시 테이블 사본 보유**: 메모리 사용량이 워커 수 $W$배로 뛰어 C7을 깨뜨린다(`ParallelHashProbe.mutant-per-worker-ht-copy`로 기각).
- **기존 INT64 exact-set RTF와 블록 블룸 RTF 병존**: 코드·트레이스·`expr_batch`·테스트 경로가 두 배가 된다. 단일 64비트 워드 2비트 블록 블룸 하나로 통일한다.
- **`expr_batch` 고속 RTF를 `DOMAIN_HASH_KEY_AS_IS`만으로 제한**: `INT = BIGINT`, `CHAR = VARCHAR`, 고정 `NUMERIC` 간 조인처럼 CBRD-27583으로 변환이 컴파일 시점에 확정된 흔한 질의까지 모두 행 경로로 떨어뜨린다. 고정 변환까지 `expr_batch`에서 직접 처리한다.

## Consequences

- `ParallelHashBuild.tla` (10/10 PASS, Apalache `BuildIndInv` PASS, 5 mutant kill, 1 witness)와 `ParallelHashProbe.tla` (10/10 PASS, Apalache `ParallelIndInv` PASS, 5 mutant kill, 1 witness)가 워커 간 버킷 쓰기 경합 0, 조기 공개 0, 로컬 RTF 누락 0, 공유 HT UAF 0, 2단 스필 상위 `val_list` 손실 0, 워커 오류 묵살 0을 검증했다.
- `expr_batch` 고속 RTF 경로와 행 경로는 동일 키에 대해 비트 단위로 같은 해시를 산출해야 하며, 보존 측(`LEFT`, `RIGHT`, `ANTI`)에는 런타임 필터를 절대 부착하지 않는다(C3).
- ADR 0016의 `VAR/DIRECT` 문자열은 NUL로 끝나지 않으므로, 인라인 HT·프로브·RTF 어디에서도 `strlen()` 대신 `db_get_string_size()` 길이를 사용한다.
