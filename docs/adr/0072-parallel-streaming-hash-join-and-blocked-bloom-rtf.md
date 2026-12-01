---
status: accepted
date: 2026-11-30
issue: CBRD-28345 (`docs/tla/CBRD-28345/ParallelHashBuild.tla` + `ParallelHashProbe.tla`, claims C1, C3, C5, C6, C7, `RESULT: OK` run `.git_ignored_dir/scratch/tla/CBRD-28345-20261130-143842-1781445`)
---

# 스트리밍 해시 조인의 병렬 실행은 2-웨이브 라딕스 공유 빌드와 공유 읽기전용 px_scan 프로브로, 런타임 필터는 공통 도메인 정규화 블록 블룸으로 통일한다

스트리밍 해시 조인에서 `parallel_query_execute::execute_job_internal()`은 `aptr` 작업 완료 직후 `xasl->list_id`만 보존하고 `qexec_clear_xasl_for_parallel_aptr()`로 나머지 노드 상태를 해제하므로 `build_state`를 보관하는 `HASHBUILD_PROC` 자체는 `px_query_executor` 작업에서 제외(메인 스레드에서 2-웨이브 `px_scan` 병렬 빌드로 실행)한다. 프로브 블록의 다른 비상관 `aptr` 서브쿼리와 문장 내 다른 서브쿼리는 기존 `px_query_executor` 병렬성을 유지한다. 해시 조인 자체의 병렬화는 **2-웨이브 라딕스 병렬 빌드(`ParallelHashBuild`) + 공유 읽기전용 `px_scan` 병렬 프로브 및 파티션별 공유 읽기전용 HT 병렬 Phase 2(`ParallelHashProbe`)**로 수행한다.

병렬 스캔 적격 `HASHBUILD_PROC`은 Wave B1에서 `px_scan` 워커들이 각자 전용 라딕스 버퍼와 입력 크기 추정치 기반으로 사이징된 로컬 블록 블룸 RTF에 락·원자연산 없이 적재하고(파티션별 누적 바이트가 `max_hash_list_scan_size`에 도달하면 상주 파티션 수를 절반씩 축소하며 스필, 파티션 0이 단독으로 예산을 넘으면 파티션 0 축출), 리더 배리어에서 로컬 RTF를 비트 OR 병합·스필 리스트를 $O(W)$ 링크·공유 `HT[0]` 버킷 배열을 1회 정확 크기로 할당한 뒤, Wave B2에서 워커별 서로소 라딕스 슬라이스만 공유 `HT[0]`에 lock-free로 삽입해 불변으로 공개한다(워커 버퍼는 리더/전역 allocator가 소유해 cross-thread `db_private_free`를 차단). 프로브 단계에서는 `px_scan` 워커들이 단 1개의 공유 읽기전용 `HT_k[0]`을 복사 없이 읽으며 스필 행만 워커별 `wSpill_k[w]`에 기록하고(상위 `val_list` 포함), 워커는 자기 Phase 1 EOF에서 공유 HT를 해제하지 않는다. 리더가 웨이브 종료 후 `wSpill_k[*]`를 합치고 이전 단계 `HT_k[0]`을 해제한 뒤, 스필된 프로브 총 페이지 수로 `compute_parallel_degree(HASH_JOIN, total_p2_probe_pages, hint)`를 산출해 워커를 1회 예약하고, 파티션별로 공유 읽기전용 `HT_p` 1개만 올려(극단 스큐 시 예산 청크 다중 패스) `qfile_open_list_sector_scan` 기반 페이지 단위 병렬 프로브를 단계별로 진행한다. 구현 뒤 실측에서 2-웨이브 빌드의 병목(메모리 대역폭, 소규모 빌드 오버헤드, 슬라이스 편중)이 드러나면 1-Wave CAS 공유 삽입, 직렬/병렬 전환 문턱 조정, Wave B2 동적 라딕스 work-stealing 등 후보 구조를 검토한다.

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

## 구현 뒤 확정된 사실 (2026-12-01, 엔진 커밋 `dcecfd40e1`)

- **Wave B2의 슬라이스 소유**: 64개 라딕스 슬라이스(`HJOIN_RADIX_SLICES`)는 워커에 미리 나눠 주지 않는다. 원자 카운터 하나(`next_slice.fetch_add`)가 슬라이스를 한 번씩만 내주고, 워커와 리더가 함께 가져간다. 상주 행이 4 096개(`HJOIN_PX_WAVE_B2_THRESHOLD`) 미만인 빌드는 리더 혼자 64개를 모두 삽입한다. 한 슬라이스를 두 스레드가 쓰지 않는다는 성질은 그대로이고, 모델(`ParallelHashBuild.tla`)도 이 형태로 고쳤다. 기록된 실행에서 20 000행 빌드는 워커 45개·리더 19개, 2 000행 빌드는 리더 64개였다.
- **파티션 수**: 기본 파티션 수로 시작하고, 메모리 한도가 16MB 이하이면서 입력이 16 384페이지 이상일 때만 최대 파티션 수를 쓴다(`HJOIN_NUM_PARTS_FOR`). 예산을 넘으면 상주 파티션 수를 절반씩 줄인다.
- **빈 빌드의 단락**: 빌드는 전부 실행한 뒤에 단락 여부를 정한다. INNER/SEMI 1단 빌드가 비었어도 2단 빌드는 실행되고, 구동 스캔은 열리자마자 끝난다(`HashJoinPipeline.tla`를 이 순서로 고쳤다).
- **병렬 스캔에서 행 수 한도**: 한도는 정원을 넘는 첫 행이 올린다(정원을 채운 행이 아니다). Phase 1에서 한도가 찬 사실은 구동 스캔의 인터럽트에만 남고 리더는 읽지 않는다. 그래서 스필된 단계가 있으면 그 단계의 Phase 2가 정원이 이미 소진된 상태로 시작하고, 첫 행에서 다시 한도가 올라와 멈춘다. 결과 행 수는 맞고, 스필 파티션 하나를 올리고 워커를 띄우는 비용이 남는다. 리더가 Phase 1의 한도를 읽고 Phase 2를 건너뛰게 하는 것은 후속 개선 후보다.
- **환경 변수 게이트 없음(예외 기록)**: 새 엔진 경로는 환경 변수로 기본 OFF에 두는 것이 원칙이지만, 이 변경은 기존 물질화 해시 조인 실행기와 병렬 해시 조인 소스(`px_hash_join*` 6개 파일)를 삭제하고 그 자리를 대신하므로 OFF로 되돌아갈 경로가 없다. 그래서 게이트를 두지 않는다. 병렬 실행만 끄는 수단은 기존 힌트와 파라미터(`NO_PARALLEL_HASH_JOIN`, `parallelism`)다.
- **배치 조인과 프로브 단계(엔진 커밋 `b043765de7`)**: 해시 프로브 단계는 배치 조인에서 바깥 행을 잡지 않는 통과 단계다. 뒤따르는 인덱스 스캔의 배치가 프로브 단계의 행을 건너 열려 있고, 프로브 단계는 그 스캔의 바깥 스캔으로서 잡힌 행을 넘기고 자기 행이 끝나면 남은 행을 조인한다. 프로브 단계 때문에만 "바깥 행마다 구동"으로 표시된 단계는 스펙이 하나이고 파티션이 없으면 다른 inner처럼 배치한다. 잡힌 행을 조인하면 앞 스캔들의 값 목록이 다시 써지므로, 버킷을 이어서 돌 때 프로브 키를 다시 읽는다. 앞 스캔의 행이 교환 큐로 넘어갈 수 있는 단계와 Phase 2에서는 프로브 단계를 건너 잡지 않는다(프로브 행 단위 배치). 프로브 단계 아래에서는 상관 서브쿼리용 행을 잡지 않는다. 직렬에서 첫 스캔에 런타임 필터가 있으면 기존 규칙대로 그 스캔의 행은 건너 잡지 않는다. 이 커밋 전에는 TPC-H Q10(SF1, 직렬, 콜드)의 `lineitem` `readahead`가 43 349(기준 빌드)에서 3 326으로 줄었고, 뒤에는 43 345다. 대가로 버퍼가 찬 상태의 직렬 Q9 명령어 수가 9.47G에서 12.28G(기준 빌드 10.37G)로 늘었다.
- **Phase 2의 배치 조인과 비용 식(PR CUBRID/cubrid#8863, 리베이스 뒤 커밋 `01695db611`)**: TPC-H SF10 Q5(콜드, 성능 서버)가 기준 빌드 25.6초에서 62.7초로 늘었다. 두 가지가 겹쳤다. (1) 해시 조인 비용 식에서 빌드 입력 I/O 항을 0으로 하고 스필 비용을 상주 파티션을 뺀 비율로 줄여 둔 탓에 플래너가 customer 빌드·orders 프로브의 해시 조인을 골랐다. (2) 그 빌드가 기본 한도(8MB)를 넘어 스필했고, Phase 2에서 뒤 스캔이 스필 행마다 따로 인덱스를 읽었다. 결정: **실행 계획은 이 작업으로 바뀌지 않는다.** 비용 식은 기준 빌드와 같게 되돌렸고, 어느 입력을 build로 쓸지만 계획 생성 때 정한다. 스필은 언제든 일어날 수 있다고 보고 Phase 2 구동부(직렬·워커)가 뒤 스캔의 바깥 스캔이 되어 배치를 스필 행 너머로 유지한다(직렬은 단계 끝, 워커는 웨이브 끝에 남은 행을 조인). 뒤 측정: SF10 22개 계획이 기준 빌드와 같고, Q5 콜드 19.55초 → 15.34초, 22개 합계 콜드 242.89초 → 217.98초, 웜 97.57초 → 81.22초.
- **trace 검증의 범위**: 아래 trace는 `dcecfd40e1`의 계측 빌드에서 기록했다. `b043765de7`은 그 뒤 커밋이고 trace를 다시 기록하지 않았다. 네 모델은 배치 조인을 모델링하지 않는다.
- **trace 검증**: 계측 빌드가 기록한 실행 가운데 빌드 5건, 프로브 7건, 직렬 파이프라인 11건(합계 23건)을 모델이 수락했고 위·변조 실행 6건을 거부했다. 표는 `docs/tla/CBRD-28345/MAP.md`의 `## Trace validation`에 있다.
