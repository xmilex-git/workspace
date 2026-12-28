# PR #9229 Post-Ready Review Comments

- **Target PR**: `CUBRID/cubrid#9229`
- **Commit**: `09b45889b0ec36081465fbb7068b01cd6aa6075b`
- **Event**: `REQUEST_CHANGES`

---

## Top-Level Review Body

PR 본문에 적어 주신 스펙 항목 순서대로 PostgreSQL(소스 기준) 및 상용 엔진의 실제 동작과 나란히 대조해 보았습니다.

| 스펙 항목 | PR 의 선택 | PostgreSQL | 상용 엔진 | 차이와 영향 |
|---|---|---|---|---|
| 1. 가상주소 예약과 OS 백엔드 | 첫 컨텍스트 생성 시 `min(물리 RAM, 루트 cgroup) - data_buffer - log_buffer`(1 GB~1 TB)를 `mmap(PROT_NONE \| MAP_NORESERVE)`로 한 번에 예약하고 4 MiB 단위로 `mprotect(RW)` + `MADV_DODUMP` 커밋(`committed` 단조 증가). | 백엔드별 `malloc`에 OS 매핑을 맡김(`src/backend/utils/mmgr/aset.c`). 단일 대형 VA 예약이 없음. | 기동 시 대형 VA를 선예약하지 않고 세그먼트를 512 KiB -> 1 -> 2 -> 4 -> 8 -> 16 -> 64 -> 256 MiB로 증분 `mmap(..., MAP_NORESERVE)`하며, 실제 쓰는 블록만 `mmap(MAP_FIXED, RW)`로 커밋함. 블록 메타데이터(16 B)는 사용자 블록 밖 별도 2단계 테이블에 둠. | develop(`hl_lea` + glibc `malloc`)의 아레나 잔류를 피하려는 선택이지만, PR은 `committed`가 줄지 않아 `vm.overcommit_memory=2`의 `Committed_AS`와 코어 덤프 대상이 최고점에 고착됨. 블록 헤더를 슬롯 안에 두어 병합 시 stale 포인터 위험도 생김. |
| 2. 블록 크기·증가와 초과 청크 | 모든 컨텍스트 기본 블록을 64 KiB 고정 슬롯으로 잘라 줌. `MEMCTX_GENERAL` 소형은 16 B~8,184 B(`MEMCTX_MAX_SMALL`) 10단계이고, 8,185 B~1 MiB는 64 KiB 배수 전용 블록을 줌. 블록 교체 시 남은 공간은 버림. | `AllocSet`이 `ALLOCSET_SMALL_SIZES`(1 KiB -> 8 KiB), `ALLOCSET_DEFAULT_SIZES`(8 KiB -> 8 MiB), `CreateWorkExprContext`(`maxBlockSize = work_mem / 16`)로 2배씩 키움. 페이로드 기준 8 B~8 KiB 11클래스를 두고, 블록 교체 시 남은 공간을 freelist로 잘라 재사용하며(`aset.c:914-953`), 초과 청크는 정확한 크기로 `malloc`함. | 힙이 커질수록 extent를 ~32 KiB -> 64 -> 128 -> 256 -> 512 KiB -> 1 MiB로 키우되 현재 힙 크기의 2% 이하·기본 1 MiB 상한을 지킴. 각 단계가 `2^k - 64 B`라 헤더를 더해도 페이지 경계에 딱 떨어지고, 인접 자유 청크를 병합함. | develop의 `hl_lea`는 32 KiB 단위로 증가함. PR은 정확히 8 KiB(8,192 B) 요청이 소형 클래스(8,184 B)에서 떨어져 64 KiB(87.5% 낭비), 16 KiB(`IO_PAGESIZE`)가 64 KiB(75% 낭비), 64 KiB가 헤더 80 B 때문에 128 KiB(50% 낭비)를 먹고 블록 끝 최대 8 KiB도 버림. |
| 3. 컨텍스트 종류 (`GENERAL` / `ROW`) | `MEMCTX_GENERAL`(8 B 헤더 + 크기 클래스 freelist, 개별 해제)과 `MEMCTX_ROW`(헤더 0 B, 포인터 범프 전용, 개별 해제 무동작, 리셋으로만 비움) 2종을 둠. 슬롯 종류는 영구 고정이고 `ROW`는 병합하지 않음. | `AllocSet`(범용), `Bump`(헤더 0 B, `pfree`/`repalloc` 금지, `tuplesort`·`nodeAgg` 등 외부에 포인터가 안 나가는 닫힌 튜플 저장소 전용, `bump.c:25-33`), `Generation`(FIFO 세대), `Slab`(고정 크기) 4종을 용도별로 나눔. | 일반 힙·서브힙은 freelist·병합을 쓰는 범용 구조를 유지하고, 짧은 스크래치용 고속 범프는 일반 `free`와 분리된 명시적 LIFO 스택 할당기(32 B 헤더에 매직·직전 프레임 링크·손상 검사, 스택이 비면 128 KiB 초과 세그먼트 즉시 반환)로 따로 둠. | PR이 `MEMCTX_ROW` 포인터를 범용 `db_private_free()` 경로와 섞으면서 주소 마스킹과 영구 슬롯 종류 고정이 필요해졌고, `ROW` run이 한 번 쪼개지면 다시 합치지 못해 장기 가동 시 가상주소 공간이 조각남. |
| 4. 스레드 캐시와 OS 반환 시점 | 스레드당 `cache` 1 MiB와 `pending` 최대 64 MiB를 쥐고 있다가 64 MiB를 넘으면 32 MiB를 내리고, 최외곽 실행·요청 끝(`memctx_thread_trim`)에 `pending` 전체를 `madvise(MADV_DONTNEED)`로 동기 반환함. | 컨텍스트 `reset`/`delete` 시 keeper 1블록만 남기고 즉시 `free()`함. 빈 컨텍스트 구조체만 `context_freelists`에 최대 100개 재사용함(`aset.c:241-260`). | 서브힙 리셋 시 모드에 따라 루트 extent만 남기고 초과 extent를 상위 힙으로 돌려주며, 빈 extent가 모이면 전체가 빈 세그먼트는 `munmap`으로 VA까지 돌려주고 부분 빈 구간은 인접 병합 뒤 `MAP_NORESERVE` 재매핑으로 물리 페이지와 `Committed_AS`를 함께 내림. | PR은 최외곽 요청마다 동기 `MADV_DONTNEED`를 쳐서 다중 스레드 환경에서 `mmap_lock` 경합과 전 코어 TLB shootdown을 부를 수 있음. `pending` 회수도 단일 리스트 끝까지 도는 O(N^2)이고 스레드당 64 MiB가 `S`에서 빠짐. |
| 5. 1 MiB 초과 우회와 폴백 | `memctx_bypass_size`(기본 1 MiB)를 넘으면 기존 private 힙(`hl_lea`)으로 넘기고, 컨텍스트 직접 대용량(`memctx_alloc_large`)은 `malloc` + 48 B 리스트로 뺌. `memctx_enable=no`나 예약 실패 시 기존 경로로 폴백함. | 모든 백엔드 할당이 `MemoryContext` 단일 계층을 타며, `allocChunkLimit` 초과 청크는 전용 `malloc` 블록을 컨텍스트 블록 리스트에 달아 `pfree` 시 즉시 `free()`함. OOM 복구 전용 사전 예약 `ErrorContext`를 둠. | 소형·대형 모두 같은 힙·서브힙 계층 안에서 받고, 큰 요청은 전용 extent로 OS 세그먼트에서 바로 받아 해제 시 즉시 상위·OS로 돌려줌. 별도 레거시 힙과 이중 분기하지 않음. | develop의 `hl_lea`를 걷어내지 못한 채 `memctx` + `hl_lea` + `malloc` 3중 경로가 공존함. 컨텍스트 밖 직접 `malloc`은 그대로라 SQLancer 10시간 뒤 glibc 아레나 1 GB 안팎이 그대로 남았고, `expr_batch.c` 일부는 범위 고갈 시 폴백 없이 즉시 실패함. |
| 6. 컨텍스트 계층 (`request` -> `exec_ctx` -> `scan` -> `scan_row`) | `request`(루트, `ts->base`) 아래 `qexec_execute_query()`가 스택 임베디드 `exec_ctx`(지연 초기화, `ts->query`에만 연결하고 `ts->current`는 유지)를 두고, 그 아래 `scan` -> `scan_row`와 연산자 아레나·캐시 컨텍스트를 닮. | `TopMemoryContext` 아래 `MessageContext`, `TopTransactionContext`, `PortalContext`, `ExecutorState`, 노드별 `ExprContext`(`ecxt_per_query_memory`, `ecxt_per_tuple_memory`)를 단일 트리로 엮음(`src/backend/utils/mmgr/README`). | 프로세스 수명 힙(PGA) - 세션 수명 힙(UGA) - 단일 DB 콜 수명 힙(CGA) 아래에 커서·연산자별 서브힙 트리를 둠. 상위 서브힙 해제·리셋이 하위 서브힙까지 함께 비움. | 수명 트리 방향 자체는 두 엔진과 맞닿아 있음. 다만 PR은 `scan_memctx_start()`가 자체 할당이 0건인 빈 `"scan"` 컨텍스트를 중간에 끼워 넣어 필터 스캔 1개마다 `exec_ctx` + `scan` + `scan_row` 3슬롯(192 KiB)을 잡음. |
| 7. 행 단위 식 평가(`eval_data_filter`)의 `ROW` 적용 | `eval_data_filter()`에 헤더 없는 `MEMCTX_ROW`를 적용함. 행 밖으로 살아남는 값이나 비평면 타입을 막으려고 250줄 AST 화이트리스트(`eval_pred_row_ctx_eligible`)와 `set_tform_disk_set()`·`expr_compile.c`의 수동 `memctx_switch_to_base`를 둠. | `CreateExprContext()`(`src/backend/executor/execUtils.c:263-268`)는 `ecxt_per_tuple_memory`에 `Bump`가 아니라 `AllocSet`을 씀. 식 평가 중 임의의 타입 함수가 `pfree`/`repalloc`을 불러도 안전하고 화이트리스트가 필요 없음. | 식 평가·컬렉션 풀기 같은 일반 경로는 범용 서브힙을 쓰고, 포인터 수명이 함수 내부로 닫힌 스크래치에만 별도 LIFO 스택 할당기를 씀. | develop의 `eval_data_filter()`는 타입 제약 없이 동작함. PR은 `TYPE_FUNC`, `RLIKE`, `SET`/`JSON`/`LOB` 등을 모두 빼고도 새 연산자나 지연 언팩 타입이 추가될 때 한 곳만 놓치면 행 리셋 뒤 Use-After-Free로 이어지는 유지보수 부채를 안음. |
| 8. 행 컨텍스트 내 `realloc`과 1 MiB 초과 이동 | 행 컨텍스트 안 `realloc`은 제자리에서 늘리거나 옛 블록을 놓고, `memctx_bypass_size`(1 MiB)를 넘으면 `db_private_move_from_context()`로 `ts->base` 힙에 복사해 옮김. | `AllocSet` 기반 `repalloc`이 크기 클래스 안에서 제자리 확장하거나 새 청크로 옮긴 뒤 이전 청크를 `pfree`함(`Bump`는 `repalloc` 자체를 금지함). | 일반 힙 재할당은 같은 힙 안에서 청크를 확장·이동하고, 스크래치 스택은 고정 크기 프레임으로 재할당을 섞지 않음. | PR의 `db_private_move_from_context()`가 항상 `rc_track = true`인 `db_private_alloc()`을 불러 `db_private_realloc_external`(`rc_track = false`)이나 `MEMCTX_ROW` 버퍼가 1 MiB를 넘으면 debug 빌드에서 리소스 트래커 누수 assert가 남. |
| 9. 작업 메모리 부여 규칙과 질의 예산 `Q` | 연산자 시작 시 `clamp(min(상한 * f, Q - 이미 준 양), 하한, 상한)`으로 1회 고정 부여함(선착순 FCFS). `memctx_grant_acquire()`는 `S`에 예약하지 않고 실행 중 축소하지 않음. | 질의 단위 합산 예산은 없고 각 연산자가 `work_mem`(해시는 `work_mem * hash_mem_multiplier`, 기본 `4 MB * 2.0 = 8 MB`, `nodeHash.c:3680`)을 독립 상한으로 씀. | 활성 작업 영역 전체의 메모리 프로파일(optimal / 1-pass / multi-pass 요구량)을 모아 반복 해법으로 전역·커서 바운드를 공정하게 계산하고, 큰 소비자부터 선택 축소함. 연산자가 등록한 리사이즈 콜백으로 실행 도중에도 한도를 줄여 중간 스필을 유도함. | develop은 연산자별 파라미터만 따로 봄. PR은 질의 예산을 넣었으나 (1) 동시 진입 시 예약 전 모두 풀 grant를 받아 `L`을 N배 넘기고, (2) 첫 해시 조인이 `Q`를 다 가져간 뒤 `hjoin_build_end`에서 `shrink`하지 않아 뒤 해시 조인이 `floor`(1 MiB)로 굶음. |
| 10. 서버 한도 `L`과 감쇠 곡선 `f` | 자동 `L = MAX((min(phys, 루트 cgroup) - data_buffer - log_buffer) / 2, 1 GB)`. `S <= L/2`이면 `f = 1`, `L`까지 `1/16`로 선형 감쇠, `S >= L`이면 `floor`를 줌. 하드 한도 집행은 없음. | 프로세스-per-커넥션 구조라 전역 서버 작업 메모리 한도나 자동 감쇠가 없음(다중 커넥션 동시 실행 시 OOM 위험이 남음). | PGA 목표치(소프트 타깃)에서 untunable 메모리를 뺀 가용분으로 작업 영역 바운드를 약 3초 주기로 재계산함. 별도 하드 상한을 두고 초과 시 빈 extent를 먼저 회수한 뒤, 그래도 넘으면 untunable 점유가 가장 큰 세션을 중단해 서버 전체 OOM-kill을 막음. | 스레드 서버에 안전망을 두려는 방향 자체는 타당함. 그런데 PR은 하한이 1 GB라 1~2 GiB 컨테이너(`base < 1 GB`)에서 OOM 직전까지 `f = 1`로 방치되고, `/proc/self/cgroup`을 안 따라가 systemd slice에서 호스트 전체 RAM을 읽으며, 하드 한도가 없어 `floor * N`과 untunable 할당이 무제한 통과함. |
| 11. 적용 대상 연산자 | 해시 조인, 해시 GROUP BY, 해시 리스트 스캔, memoize, 서브쿼리 캐시 5곳에 적용함. 외부 정렬(`sort_buffer_size`)은 빠짐. | `tuplesort`(외부 정렬), `nodeHash`, `nodeAgg`, `nodeMemoize`, `nodeMaterial` 등 주요 메모리 집약 연산자가 모두 `work_mem` 체계 아래에서 스필을 결정함. | 해시 조인, 해시 GROUP BY뿐 아니라 외부 정렬, 비트맵 생성·병합 등 모든 벌크 작업 영역을 하나의 자동 작업 영역 관리자가 함께 계산함. | PR에서 해시 GROUP BY가 한도에 걸려 정렬 경로로 전환되면 `src/storage/external_sort.c`가 예산 밖으로 빠져나가 `sort_buffer_size`만큼 제한 없이 쓰는 역설이 생김. |
| 12. 서버 합계 `S` 회계와 병렬 워커 | `S = memctx_Server_in_use + memctx_Server_reserved`(스레드별 1 MiB 배치 반영). 스레드 `cache`(1 MiB)·`pending`(최대 64 MiB)은 `S`에서 빠지고, 병렬 워커는 `ts->account == NULL`이라 질의 예산 `Q`에 참여하지 않음. | `MemoryContextMemAllocated(ctx, recurse)`(`mcxt.c:815`)로 블록 단위 실제 할당량을 계산하고 `nodeAgg.c:1880` 등이 `hash_metacxt + hash_tuplescxt + ecxt_per_tuple_memory` 합계를 직접 봄. | tunable 작업 영역 메모리와 untunable 메모리를 분리해 추적하고, 전역·커서 계산 시 직렬 상한과 병렬 상한을 따로 두며 한도 감시에서 병렬 코디네이터와 워커 합계를 한 단위로 묶어 봄. | PR은 `memoize`·`subquery_cache`가 자기 `MEMCTX`와 `memctx_grant_reserve()`에 이중 집계돼 `S`가 2배 가까이 부풀고, 반대로 스레드당 최대 64 MiB `pending`이 빠져 100스레드 기준 최대 6.4 GiB 실 RSS가 `S = 0`으로 보이며, 병렬 워커가 `Q` 밖에서 따로 grant를 받음. |
| 13. 요청 컨텍스트 범위·해제 시점과 스레드 풀 반환 | `net_server_request()`, 병렬 워커 작업, SA 깊이 카운터에서 요청 컨텍스트를 열고 요청 끝에 `memctx_reset()`(첫 64 KiB keeper 유지, epoch 증가)함. 스레드 풀 반환 시 컨텍스트와 캐시 블록을 놓음. | 프로토콜 메시지 단위의 `MessageContext`를 요청마다 리셋하고, 트랜잭션 단위 상태는 `TopTransactionContext`에 분리함. | 단일 DB 콜 수명(CGA)과 세션 수명(UGA)·프로세스 수명(PGA)을 계층으로 나누고, 콜 종료 시 CGA를 리셋하면서 초과 extent를 돌려주며 유휴 세션·프로세스 반환 시 빈 extent를 OS까지 회수함. | develop의 `hl_clear_lea_heap()`을 요청 컨텍스트 리셋으로 바꿨지만 `memctx_request_begin()`이 백엔드를 지연 초기화하지 않아 첫 `qexec_execute_query()` 전까지 비활성이고, 요청 컨텍스트의 유휴 64 KiB keeper 블록들이 작업 메모리 `S`에 섞임. |
| 14. 교차 스레드·지연 해제 검사와 캐시 수명 | `db_private_free()`가 `memctx_owns_ptr()` 뒤 락 없이 `blk->owner->ts`와 32비트 `epoch`를 읽어 타 스레드·구세대 해제를 무시하고 셈. `memoize`·`subquery_cache`는 개별 `MEMCTX`를 붙여 실행 컨텍스트 밖 수명을 감당함. | 백엔드 프로세스 단일 스레드 모델이라 타 스레드 해제가 없음. 컨텍스트 수명을 넘는 캐시는 상위 컨텍스트(`TopMemoryContext` 등)에 명시적으로 할당함. | 프로세스·세션 전용 힙은 소유자가 분리되고, 공유 영역과 사유 영역을 섞지 않음. 크로스 스레드 포인터를 락 없이 역참조해 무효화하는 계약을 두지 않음. | 방어 코드인 `memctx_free_checked()`/`memctx_ptr_is_live()` 자체가 락 없이 타 스레드의 `MEMCTX *`를 역참조해 스택·해제 블록 UAF(SIGSEGV)를 열고, GENERAL run 병합 뒤 stale free 시 사용자 페이로드를 블록 헤더로 해석하는 구멍이 생김. `sq_cache_initialize()`는 `grant == 0`이어도 테이블과 컨텍스트를 이미 만듦. |
| 15. 파라미터 구성 | `memctx_enable`, `memctx_reserve_size`, `memctx_thread_cache_size`, `memctx_bypass_size`, `memctx_query_work_mem_size`, `memctx_server_work_mem_limit`, `memctx_request_context`, `memctx_request_max_chunk` 숨김 파라미터 8개를 한 번에 추가함. | 메모리 제어는 주로 `work_mem`, `hash_mem_multiplier`, `maintenance_work_mem` 등 소수 파라미터로 노출함. | 자동 작업 영역 관리는 목표치와 하드 상한 2개 중심으로 운영하고, 내부 extent 크기·세그먼트 증분·스택 임계값은 힙 크기 비례 규칙으로 자동 결정함. | PR 본문에도 `memctx_request_max_chunk` 기본값 근거 벤치가 미완료로 남아 있음. 할당기 내부 튜닝 값까지 8개를 한꺼번에 열기보다 예산 파라미터 중심으로 줄이는 편이 운영 부담이 적음. |

---

수명 단위 메모리 해제와 작업 메모리 예산이라는 방향 자체는 타당합니다. 그런데 PR 본문의 측정에서도 확인되듯, 당초 동기인 서버 RSS 폭증(CBRD-28844)은 컨텍스트 밖 직접 `malloc`이 주원인이라 SQLancer 10시간 뒤 glibc 아레나 1.0~1.15 GB가 그대로 남았고, OLTP TPS도 +1.05%(할당기 비중 자체가 0.5% 안팎)로 측정 한계 안입니다. 반면 37개 파일 +5,434줄과 `memctx` + `hl_lea` + `malloc` 3중 할당기 공존이 들어오면서, 인라인으로 짚은 크로스 스레드 UAF, GENERAL 병합 stale free 오해석, 비원자 전역 발행, release `MEMCTX_ROW` 정수 오버플로, 이중 집계, 소형 컨테이너 `L` 오산, 동시 진입 grant 폭주, `rc_track` 누락이 함께 열려 있어 현 상태로는 진행하기 어렵습니다.

아래 두 축으로 나누어 재설계하는 방향을 권고합니다.

1. **할당기 본체(`memory_context.c` 및 요청 컨텍스트)**:
   - glibc 아레나 RSS 문제는 CBRD-28844(`malloc_trim`·아레나 제한 또는 검증된 범용 멀티스레드 할당기 검토)로 분리해 푸는 편이 맞습니다.
   - 실행기 내부 컨텍스트는 기존 `db_ostk_alloc`을 대체하는 작고 닫힌 범프 아레나(`hash_list_scan`, `gby_arena`, `expr_batch_arena` — PostgreSQL `Bump`의 용도와 같음)와 필요 시 점진적 블록 크기(4~8 KiB -> 1 MiB) + 잔여분 freelist 회수를 갖춘 일반 컨텍스트로 한정하고, `db_private_alloc()` 전면 교체와 `eval_data_filter()` 250줄 화이트리스트는 분리해 실측 이득을 다시 따져 보는 것은 어떨까요?
2. **작업 메모리 예산·서버 안전망(`MEMCTX_BUDGET` / `MEMCTX_GRANT`)**:
   - 해시 조인과 해시 GROUP BY가 이미 `memctx` 블록이 아니라 기존 `malloc` 위에서 `MEMCTX_GRANT`를 쓰고 있듯, 작업 메모리 예산은 자체 가상주소 할당기 없이 독립적으로 가져갈 수 있습니다.
   - 실전에서 동작하려면 외부 정렬(`src/storage/external_sort.c`) 편입, `memoize`·`subquery_cache` 이중 집계 제거 및 `grant == 0` 조기 차단, 소형 컨테이너 `L` 하한과 `/proc/self/cgroup` 경로 파싱 수정, 동시 진입 시 사전 예약(또는 실행 중 축소)과 질의 내 공정 분배를 함께 넣어야 하는 것으로 보입니다.

---

## Inline Comments

### 1. `src/base/memory_context.h:517`
`memctx_free_checked()`와 `memctx_ptr_is_live()`(`src/base/memory_context.c:1773`, `1808`)가 `memctx_owns_ptr(ptr)`를 통과한 뒤 락이나 보호 없이 `ctx = blk->owner`를 꺼내 `ctx->ts`와 `ctx->epoch`를 읽습니다. 스레드 A가 스택 임베디드 `exec_ctx`(`qexec_execute_query()`)나 `ts->request` 블록을 정리하고 스택 프레임을 반환하거나 블록을 재할당하는 사이에 스레드 B가 `ctx->ts`를 역참조하면, release 빌드에서 해제된 메모리를 읽어 SIGSEGV가 납니다. `MEMCTX *` 포인터를 역참조하는 대신 블록 메타데이터에 값 기반 소유자 정보(고정 스레드 슬롯 인덱스 + 세대)를 원자적으로 두어 포인터 역참조 자체를 없애야 하는 것으로 보입니다.

### 2. `src/base/memory_context.c:588`
`MEMCTX_ROW`는 병합을 막아 stale free 오해석을 피했는데, `MEMCTX_GENERAL`은 여기서 인접 자유 슬롯 `[S]`와 `[S+1]`을 합쳐 다중 슬롯 대용량 청크로 재사용합니다. 그 결과 슬롯 `S+1` 시작 주소에 사용자 문자열·바이너리 페이로드가 쓰인 뒤 과거 슬롯 `S+1`의 stale 포인터가 `db_private_free()`로 들어오면, `memctx_block_of(ptr)`가 사용자 페이로드를 `MEMCTX_BLOCK`으로 해석합니다. 오프셋 +28이 우연히 `1`(`MEMCTX_GENERAL`)이면 오프셋 0의 사용자 8바이트를 `MEMCTX *`로 역참조해 크래시나 메모리 오염이 납니다. 병합을 유지하려면 슬롯 소유 메타데이터를 사용자 블록 밖 사이드 테이블에 두거나, 다중 슬롯 대용량 청크를 전용 영역·표준 할당기로 분리해야 하는 것으로 보입니다.

### 3. `src/base/memory_context.c:408`
`memctx_Range_start`/`memctx_Range_end`는 일반 전역 포인터이고 `memctx_Backend.state`(420·434줄)와 `memctx_Server_limit_auto`(2762줄)는 `volatile`만 붙어 있으며, `memctx_mmon_bypass_stat()`/`memctx_mmon_cache_stat()`(285·302줄)의 `static int stat`은 동기화 없이 읽고 씁니다. 첫 `qexec_execute_query()`가 `memctx_initialize_backend()`에서 설정값과 `Range_start/end`, `state = 1`을 쓰는 동시에 다른 워커가 `memctx_owns_ptr()`(`memory_context.h:381`)와 `memctx_ensure_backend()`를 호출하면 release/acquire 순서가 없어 데이터 레이스(C/C++ UB)가 되고, ARM64 같은 약한 메모리 모델에서는 `state == 1`을 보고도 초기화 전 `cache_cap`이나 주소 범위를 읽을 수 있습니다. 백엔드 초기화를 서버 기동 단일 스레드 구간으로 옮기거나 위 변수들과 `static int stat`을 atomic release/acquire로 바꿔야 하는 것으로 보입니다.

### 4. `src/base/memory_context.h:438`
slow path인 `memctx_row_alloc()`(`src/base/memory_context.c:1507`)에는 `if (need < size) return NULL;` 검사가 있는데, `#if defined (NDEBUG)` 인라인 빠른 경로에는 빠져 있습니다. 음수 길이 버그 등으로 `size >= SIZE_MAX - 14`가 들어오면 `need`가 0으로 랩어라운드되어 조건을 통과하고, 유효 포인터를 돌려준 채 `bump_ptr`이 0만큼 전진해 release 빌드에서 바로 버퍼 오버런으로 이어집니다. `if (likely (need >= size && need <= (size_t) (ctx->bump_end - ctx->bump_ptr)))`로 오버플로 검사를 넣어야 하는 것으로 보입니다.

### 5. `src/query/memoize.cpp:1284`
바로 위 1279줄에서 `attach_context()`로 `memoize` 전용 `MEMCTX`를 붙여 키·값 복사본이 이미 `memctx_Server_in_use`에 잡히는데, 여기(그리고 1397줄)에서 전체 크기 `get_current_size()`를 `memctx_grant_reserve()`로 `memctx_Server_reserved`에도 더합니다. `S = memctx_Server_in_use + memctx_Server_reserved`이므로 `memoize` 메모리가 약 2배로 이중 집계됩니다(`src/query/scan_manager.c:4103`은 `if (ht->memctx == NULL)`로 이중 집계를 막고 있습니다). `MEMCTX`가 붙어 있을 때는 컨텍스트 밖 구조체(`std::unordered_map` 버킷 등)만 reserve하거나 이중 예약을 빼야 하는 것으로 보입니다.

### 6. `src/query/subquery_cache.c:389`
`sq_cache_initialize()`가 `memctx_grant_acquire()` 전에 이미 `mht_create()`(기본 ~100 KiB 이상 `malloc`)와 `memctx_create("sq_cache")`를 만들고 `SQ_CACHE_ENABLED = true`로 켭니다. 그래서 `grant == 0`을 받아도 해시 테이블과 컨텍스트를 놓지 않고 400줄에서 `memctx_grant_reserve()`까지 걸어 버립니다. 또 `sq_cache`도 자기 `MEMCTX`를 붙인 채 `SQ_CACHE_SIZE` 전체를 reserve해 `S`에 이중 집계되고, `sq_make_key()`(76줄)는 `sq_get()`보다 먼저 불려 첫 키만 `sq_cache`가 아닌 `request` 컨텍스트에 할당됩니다. `memoize.cpp:1259`처럼 `memctx_grant_acquire()`를 `mht_create()` 앞으로 옮겨 `grant == 0`이면 바로 반환하고, 이중 집계와 첫 키 할당 시점도 정리해야 하는 것으로 보입니다.

### 7. `src/base/memory_context.c:2669`
`MAX (base / 2, MEMCTX_GB)` 하한 때문에 1~2 GiB 메모리 제한 컨테이너에서 `data_buffer_size = 512M`, `log_buffer_size = 128M`이면 가용 잔여 RAM `base`가 384 MiB인데도 `L = 1 GiB`, 감쇠 시작점 `L/2 = 512 MiB`가 되어 OOM-kill이 날 때까지 안전망이 한 번도 동작하지 않습니다. 2718줄의 `memctx_memory_base_now()`도 `/sys/fs/cgroup/memory.max` 같은 루트 파일만 열어, systemd slice나 cgroup namespace 밖 환경에서는 `/proc/self/cgroup` 경로를 따라가지 못해 호스트 전체 RAM을 한도로 읽습니다. `L`의 하한을 `base` 이하로 제한하고, `/proc/self/cgroup`에서 현재 프로세스의 실제 cgroup 경로 계층을 따라가 최솟값을 읽어야 하는 것으로 보입니다.

### 8. `src/base/memory_context.c:2458`
`memctx_grant_acquire()`는 `S`에 아무것도 예약하지 않고, Hash GROUP BY·Memoize·Subquery Cache도 초기 사용량 ~0 B만 잡습니다. 그래서 `S < L/2`인 순간에 여러 세션이 동시에 진입하면 모두 `ceiling`을 고정 grant로 받고 실행 중 축소도 없어 합계가 `L`을 여러 배 넘깁니다. 또 질의 예산 `Q`를 선착순(FCFS)으로 `Q - query_granted`만큼 넘겨주어 앞 연산자가 `Q`를 독식하면 뒤 연산자가 `floor`로 굶고, 외부 정렬(`src/storage/external_sort.c`)은 예산 체계에서 빠져 있어 Hash GROUP BY가 정렬로 넘어가면 오히려 한도 밖으로 빠져나갑니다. `external_sort.c`를 예산 대상에 넣고, `S`에 `active_granted` 또는 초기 추정치를 반영하며, `Q`도 연산자 수를 감안한 공정 분할로 보완해야 하는 것으로 보입니다.

### 9. `src/query/query_hash_join.c:4405`
해시 리스트 스캔(`src/query/scan_manager.c`)은 테이블 크기가 확정되면 `memctx_grant_shrink()`로 남는 grant를 질의 예산 `Q`에 돌려주는데, 여기서는 `memctx_grant_reserve()`만 갱신하고 `grant->bytes`를 줄이지 않습니다. 빌드 결과가 100 KiB에 불과해도 첫 해시 조인이 `Q`에서 `bs->mem_limit` 전액을 끝까지 쥐고 있어 같은 질의의 뒤 해시 조인이 불필요하게 `floor`(1 MiB)로 스필됩니다. `!bs->spilled`일 때 실제 `resident_bytes`에 맞춰 `memctx_grant_shrink()`를 호출하는 것이 좋겠습니다.

### 10. `src/base/memory_alloc.c:624`
`db_private_realloc_release()`가 컨텍스트 포인터를 `memctx_bypass_size`(1 MiB) 이상으로 늘릴 때 이 함수를 타는데, 내부에서 항상 `rc_track = true`인 `db_private_alloc()`을 부릅니다. `db_private_realloc_external`(`rc_track = false`)이나 `MEMCTX_ROW`(`tracked == false`) 버퍼가 1 MiB를 넘으면 723줄의 `if (tracked)`를 타지 않아 기존 포인터는 `decrement`되지 않은 채 새 포인터만 `alloc_tracker`에 등록되고, 요청 끝 `pop_resource_tracks()`에서 debug 빌드 누수 assert가 납니다. `db_private_move_from_context()`에 `rc_track`을 인자로 전달해 `db_private_alloc_release(..., rc_track)`으로 맞춰야 하는 것으로 보입니다.

### 11. `src/base/memory_context.h:116`
`MEMCTX_MAX_SMALL`이 8,184 B라 DB에서 흔한 8 KiB(8,192 B) 요청이 소형 클래스에서 탈락해 64 KiB 슬롯(87.5% 낭비)을 차지하고, 64 KiB 요청은 헤더 80 B 때문에 2슬롯(128 KiB, 50% 낭비)을 먹습니다. `memctx_general_alloc()`(`memory_context.c:1627`)도 블록 교체 시 남은 최대 8 KiB를 freelist로 회수하지 않고 버립니다. PostgreSQL `AllocSet`처럼 페이로드 기준 8 KiB를 소형 클래스에 넣고 블록 잔여분을 freelist로 분할 회수하며, 초기 블록을 4~8 KiB에서 점진적으로 키우는 방향은 어떨까요?

### 12. `src/query/scan_manager.c:749`
`"scan"` 컨텍스트는 자체 할당 없이 `"scan_row"`의 `MEMCTX` 구조체(224 B)만 담고 64 KiB 슬롯 하나를 잡아, 필터 스캔 1개마다 `exec_ctx` + `scan` + `scan_row` 3슬롯(192 KiB)을 씁니다. 빈 `"scan"` 래퍼를 없애고 `"scan_row"`를 `ts->query` 직속이나 `SCAN_ID` 임베디드(`memctx_init()`)로 두는 것은 어떨까요?

### 13. `src/base/memory_context.c:809`
`ts->pending`이 스레드당 최대 64 MiB(`MEMCTX_PENDING_FLUSH_BYTES`)까지 쌓이는 동안 `memctx_Server_in_use`에서 빠져 `S`에 안 잡히므로(100스레드 기준 최대 6.4 GiB 실 RSS 누락), `pending` 상한을 줄이거나 `S`에 반영하는 것이 좋겠습니다. 또 이 루프가 매 블록마다 단일 리스트 끝까지 순회해 O(N^2) 비용이 나는데(`MEMCTX_BLOCK`에 `prev`가 이미 있음) 이중 리스트 tail pop으로 O(1)화할 수 있고, 최외곽 요청 끝 동기 `MADV_DONTNEED`는 다중 코어에서 `mmap_lock`·TLB shootdown 경합 여부를 고동시성 환경에서 확인해 보는 것이 좋겠습니다.

### 14. `src/query/expr_batch.c:976`
`size > memctx_bypass_size`일 때는 아래 obstack(`plan->arena`)으로 폴백하는데, `memctx_alloc()`이 주소 범위 고갈로 `NULL`을 돌려줄 때는 폴백하지 않고 바로 `ER_OUT_OF_VIRTUAL_MEMORY`로 실패합니다(`expr_batch_plan_build()` 4278줄도 같습니다). `memctx_alloc()` 실패 시에도 기존 obstack·private heap으로 폴백하도록 맞추는 것은 어떨까요?

### 15. `src/query/memoize.cpp:1311`
`release_context()`가 `false`를 반환하면 소멸자와 `free(xasl->memoize_storage)`를 건너뛴 채 1316줄에서 `xasl->memoize_storage = nullptr`로 덮어써 `storage` 본체와 `std::unordered_map` 버킷이 누수됩니다. 소유 스레드가 정리할 경로가 따로 없다면 해제 책임이 끊기지 않는지 확인이 필요합니다.

### 16. `src/base/memory_context.c:490`
`memctx_Backend.committed`가 4 MiB 단위로 올라가기만 하고 줄지 않아, 일시적 스파이크 뒤 `vm.overcommit_memory=2`의 `Committed_AS`와 `MADV_DODUMP` 코어 덤프 대상이 최고점에 남습니다. `MADV_DONTNEED` 반환 시 `MADV_DONTDUMP`를 함께 걸거나 유휴 상위 구간을 `PROT_NONE`으로 되돌리는 방안을 고려해 보는 것은 어떨까요?

### 17. `src/query/query_evaluator.c:3527`
`eval_data_filter()`에 헤더 없는 `MEMCTX_ROW`를 쓰느라 250줄 화이트리스트와 `expr_compile.c`·`set_object.c`의 수동 `memctx_switch_to_base`가 들어갔고, 새 연산자나 비평면 타입이 추가될 때 한 곳만 빠져도 행 리셋 뒤 Use-After-Free가 됩니다. PostgreSQL(`src/backend/executor/execUtils.c:263-268`)처럼 행 단위 식 평가 컨텍스트는 `MEMCTX_GENERAL`을 쓰고, `MEMCTX_ROW`는 `hash_list_scan`·`gby_arena`·`expr_batch_arena`처럼 포인터가 외부로 나가지 않는 닫힌 아레나에만 한정하는 것은 어떨까요?
