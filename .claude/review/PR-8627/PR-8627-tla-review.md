# CUBRID #8627 TLA+ 모델 리뷰

**판정은 부분 검증이다.** 세 모델은 표시한 행을 합쳤을 때의 중복과 누락, 보관한 행의 재생 순서, 마지막 묶음을 비웠을 때의 결과를 구별한다. 현재 HEAD의 워커 간 목록 소유권, 행 사이의 페이지 재획득, 실제 drain 호출 사슬, 캐시 적중 전 재생까지 검증했다는 결론은 이 모델에서 나오지 않는다.

엔진은 `def6e7048ebbb74a8db8b6f1003e1dfcadf4c1a0`를 읽었다. 모델은 tooling worktree의 실제 파일을 읽었다. SHA-256 앞 12자리는 BitmapHash `9dd91e88398f`, BatchJoin `f2cbc80d9324`, BatchChain `e6b7c866dbf4`, MAP.md `5ba24d94068d`이다. 아래 엔진 파일명은 해당 HEAD 기준이다.

## Findings

### 1. C4, C6, C7 — 넘침 목록의 병합자 선출과 목록 소유권 이전은 다른 사건이다

`MAP.md:89`, `BitmapHash.tla:381-392`. `TakeOver` 한 번에 단독 처리자를 정하고 모든 워커의 집합에서 중복 없는 결과를 만든다. 코드에서 atomic CAS가 보호하는 것은 병합자 선출뿐이다. B가 CAS에 성공해 A의 목록을 기준 목록으로 선택하고 정렬하는 동안 A는 종료하면서 그 목록을 다시 닫을 수 있다. 정렬은 기존 목록 헤더를 초기화한 뒤 결과를 복사하고, close는 같은 헤더의 `last_pgptr`를 읽는다. 인덱스 단계의 barrier는 이 두 힙 단계 동작 사이에 있지 않다. `scan_manager.c:7543,7672,7686,7700,7742`, `px_scan_slot_iterator_index.cpp:70`, `list_file.c:1268,5066`, `query_list.h:569`.

**제안.** 생산자별 목록 상태와 현재 헤더 소유자를 두고 close, CAS, append, sort의 헤더 교체, scan-open, 생산자 finalize를 분리한다. 생산자와 병합자가 다른 witness에서 단독 접근 불변식을 검사한다. 기존 `drop_over`, `over_twice`는 행 수를 구별하지만 헤더에 접근하는 스레드를 관찰하지 않는다.

### 2. C4 — 다음 슬롯이 남은 채 페이지를 놓는 경로가 없다

`MAP.md:90-94`, `BitmapHash.tla:421-436,478-494,540`. `ReleasePage`는 해당 페이지의 모든 work가 0이어야 한다. 코드에서는 복사한 행을 넘길 때 `bitmap_keep_page=false`이면 슬롯이 남아 있어도 페이지를 놓고 `m_bm_unfixed=true`로 둔다. 다음 슬롯에서 다시 fix하고, 사라진 페이지면 S_END, fix 자체가 실패하면 S_ERROR다. `px_scan_slot_iterator_index.cpp:185-219`, `px_scan_index_leaf_slot_walker.hpp:112`, 직렬 대응 경로 `scan_manager.c:8201,8228`. 또한 `Abort`는 한 번에 모든 워커의 보유 상태를 지운다. 실제 interrupt 게시, wait 탈출, 각 워커의 finalize는 별개다. `NoPageHeld` 자체는 개별 `leafOf[w]`도 검사하지 않는다. 정상 모델의 `IdxDone`과 Abort 대입이 이를 보완한다.

**제안.** 같은 페이지에 일반 슬롯 두 개를 두고 keep/copy 두 분기, 행 전달, 재획득 성공/부재/오류를 구분한다. 취소 요청과 모든 워커의 정리 완료도 나눈다. 정리 완료 시 각 워커의 leaf와 heap 보유량을 검사하고, copy 분기에서 unfix 또는 refix를 하나씩 지운 mutant를 둔다.

### 3. C9 — Pass1은 마지막 묶음의 필요성을 보이지만 ended와 drain은 검사하지 않는다

`BatchChain.tla:89-105,123-140,196-204,234`, `MAP.md:56,119-125,221`. `Pass1=TRUE, Cap1=1`에서도 ReadRoot가 b1에 행을 넣고 Close1/Open1이 그 행을 재생한다. Pass1은 상위 묶음 끝에서 하위를 닫는 조건 두 곳만 끈다. 코드의 passing 분기는 행을 보관하지 않고 반환한다. 자기 묶음의 마지막 행을 재생한 경로만 `ended=true`를 설정하고, 호출자가 S_END에서 이를 한 번 소비한다. `qexec_nl_batch_drain_below`는 연속한 span 단계만 내려가 처음으로 행이 남은 단계에 flush를, 중간 단계들에 drain을 설정한다. 루트와 PX 워커의 입력 종료도 진입점이 다르다. `query_executor.c:12625-12638,12652,13603-13638,13674-13696,13738-13740,14270`.

직접 돌린 witness의 상태 11은 `g2r=<<1,2,0>>, n2=2, n1=1`이다. 하위가 서로 다른 두 루트의 행을 보관한 사실은 확인되지만, 상위가 아무것도 보관하지 않은 pass 호출은 나타나지 않는다. `pass_no_end`는 최종 Close2뿐 아니라 Done의 정의까지 바꾼다. 상태 17에서 `n1=0, n2=1, emitted={}`를 정상 종료로 분류해 AllReturned가 깨졌다. 이 반례는 마지막 행 누락을 검출한다. 어느 호출자가 drain을 잃었는지는 구별하지 못한다.

**제안.** 실제 pass 동작과 buffered replay를 한 실행 안에서 번갈아 선택하게 하고, S_END의 원인, 소비 전 ended, 단계별 span/drain/flush와 EOF 관찰을 둔다. 정상 종료 관찰식은 모든 variant에서 같게 유지한다. 빈 중간 단계 아래에만 행이 남은 witness, 비-span 경계에서 멈추는 witness, 루트와 워커별 최종 drain 누락 mutant를 둔다. E43의 조기 flush 회귀는 최종 결과가 같을 수 있으므로 이전 pass 행의 끝에서 하위 묶음이 닫혔는지도 검사한다.

### 4. C9 — has_key 적중 행이 앞선 보류 행을 추월하는 상황을 만들 수 없다

`BatchJoin.tla:187-208,224-232`, `BatchChain.tla:107-116,156-165`, `MAP.md:129`. PassRow는 빈 묶음에서만 가능하고 OpenRow는 이미 정한 순서대로 캐시를 본다. BatchChain에는 cache-hit 출력이 별도로 없다. 엔진은 보류 중인 상관 부질의 행이 있고 새 바깥 키가 memoize에 이미 있으면 `early`를 세워 그 키 조회를 미룬다. 앞선 행들을 출력하고 값을 복원한 뒤 현재 키로 돌아간다. 이 `has_key()` 분기를 삭제해도 모델과 기존 순서 mutant는 그대로다. `query_executor.c:13035-13051,13116-13136`.

**제안.** 현재 키가 이미 저장됐지만 이번 묶음의 seen 집합에는 없는 경우를 넣는다. 앞선 키의 보류 행, 뒤 키의 적중, 앞 행 출력, 뒤 행 출력 순서를 witness로 잡고 has_key 항만 제거한 mutant에서 순서가 깨지는지 확인한다. `key_first/key_last/no_put`로 부분 키 저장을 막는 경로도 별개다(`query_executor.c:13157,14074,14119`).

### 5. C11 — 부분 인덱스 탐색도 실제 읽기 한 번으로 세어야 한다

`MAP.md:72,103-104,163`, `BatchJoin.tla:169-182,191-199,313`. 코드에서 inner/left 키가 OID 버퍼 하나에 끝나지 않으면 collect가 첫 버퍼를 이미 읽은 뒤 `complete=false`로 반환한다. 호출자는 묶음을 닫고 `oid_cnt=-1`인 그 행을 재생하므로 일반 스캔이 다시 인덱스를 읽는다. `scan_manager.c:6678-6721`, `query_executor.c:12887-12929,12963`. C11에 적힌 재탐색 예외는 semi/anti와 키 기억 실패뿐이다. 모델은 이런 행을 처음부터 defer로 둘 수 있어 첫 읽기가 기록되지 않는다. NoWastedRead가 보는 것은 memo 적중 시 미소비 slice의 유무다.

**제안.** C11을 완결된 탐색의 재사용과 부분 탐색의 재시도로 나눈다. collect/read, 불완전 반환, replay/read를 행별 카운터로 센다. 완결된 키의 불필요한 재탐색, memo 적중 전에 버려진 탐색, 결과 캐시 적중을 각각 구별한다. 기존 reread mutant는 같은 묶음의 중복 키에 대한 좁은 성질에는 적합하다.

### 6. C8 — 새 섹터의 행을 반환하는 witness가 HEAD의 경로와 다르다

`BitmapHash.tla:96-98,111-117,304-318,421-428`, `MAP.md:38,144,218`. 모델은 새 섹터의 r5를 q4에 표시할 수 있고 snapshot을 다시 만들면 보이는 행으로 바꾼다. HEAD는 목록 밖 섹터와 할당 마스크가 0인 페이지를 모두 mark 단계에서 버린다(`scan_manager.c:7433-7448`). 따라서 이 r5가 heap lookup을 거쳐 반환되는 witness는 현재 코드의 snapshot 재구축 사례로 쓸 수 없다. 원래 snapshot에서 늦게 삽입된 행을 배제하는 성질은 별도로 의미가 있다.

**제안.** 목록 안의 할당 페이지에 늦게 들어온 행과 목록 밖 페이지의 행을 나눈다. 후자는 snapshot이 바뀌어도 표시되지 않음을, 전자는 실제 visibility 검사에 도달함을 확인한다.

### 7. C6, C7 — 재분할 소유자와 자료 접근 단위를 바로잡아야 한다

`MAP.md:80-88,139`, `BitmapHash.tla:229-265,288-299,340-377`. leaf handoff는 dispatcher mutex와 frontier leaf latch를 전제로 한 추상화이고 MergeLR은 인접한 오른쪽 leaf의 왼쪽 병합만 표현한다(`px_scan_index_leaf_page_dispatcher.cpp:227-281,374`, `btree.c:36846`). Mark/Switch/Flush는 barrier 전 워커 단독 쓰기이므로 **성공한 연산의 행 집합**을 비교할 때 묶을 수 있다. 하지만 switch는 모델에서 빈 테이블에서도 가능하고 실제로는 `tbl.get` 실패 후 일어난다. TakeUnit은 atomic 번호 획득과 여러 temp page 읽기를 합친다. TakeRedo는 전역 runits에서 아무 워커나 꺼내지만 코드는 파티션을 받은 워커가 자신의 sub 파일로 모든 sub를 순회한다. `scan_manager.h:1056`, `scan_manager.c:7476-7511,7602-7648`, `px_scan_task.cpp:1478-1485`.

**제안.** MAP의 82-89행을 현재 `scan_bitmap_marks::{mark,write,end_marks,load,take_over}` 및 `take_partition`으로 갱신한다. 재분할에 owner를 남기고 claim과 load를 분리한다. barrier는 mutex로 보호하는 pending 감소, cv 대기/재검사, 별도 interrupt 확인으로 표시한다(`px_scan_input_handler_index.cpp:81-101`). handed-on witness는 현재 전역 큐에 항목이 생기는 것만 확인한다. 표가 정말 가득 찼는지, 다른 워커가 실제 파일을 인수하는지의 증거로 쓰면 안 된다.

### 8. C9와 E44/E45 — 실행 자격을 결정하는 세 분기가 모델 입력에 없다

`MAP.md:15,56-58,113`, `BatchJoin.tla:82-90,146-158`. 모델의 키와 통과 행은 초기 상태에서 고정된다. volatile 식의 평가 시점이 바뀌거나 동일한 scan을 부모 행마다 재실행하는 경우를 구별할 수 없다. HEAD는 `pt_is_result_reuse_safe`가 거짓이면 scan_ptr 사슬에 `XASL_NO_ROW_BATCH`를 설정하고 일반 join과 상관 부질의 양쪽에서 거부한다(`xasl_generation.c:18941-18946`, `query_executor.c:12550,13796`). correlated block은 플래너가 반환하고, CONNECT BY는 부모마다 실행되는 iteration spec에서 bitmap 비트를 지운다(`query_planner.c:3934,3945`, `plan_generation.c:4585-4590`). 또한 MAP의 “partitioned inner” 일괄 제외 설명과 달리 일반 join arm의 해당 검사는 semi/anti에 한정되며 subquery arm은 별도 pruning 검사를 한다(`query_executor.c:12551,13807`).

**제안.** E44는 SQL 식 상태를 바꾸는 앞 행과 그 값을 키로 쓰는 뒤 행을 두고, 두 arm 중 하나만 guard를 잃는 mutant를 구별한다. E45는 일반/상관 블록과 START WITH/iteration을 나눈 작은 결정표에서 실제로 설정되는 플래그와 반복당 bitmap 생성 횟수를 관찰한다. 실행 자격이 모델 밖이면 MAP에서 해당 요구를 코드 검토 또는 실행 증거로만 표시한다.

### 9. C10 — 창의 단위가 행과 OID로 다르다

`BatchChain.tla:139-142,152,224`, `MAP.md:71,125,168`. 모델은 바깥 행 하나를 한 칸으로 세고 고정 Win만큼 전진한다. 코드는 각 행의 `oid_start`에서 반 창 조건을 검사하고 거리 상한까지 창을 두 배씩 키운 뒤 OID 구간을 알린다(`query_executor.c:13742,14221-14232`). 여러 OID가 한 바깥 행이나 같은 힙 페이지에 속할 수 있다. name_all mutant는 행 단위로 한꺼번에 알리는 오류를 잡지만, 한 행이 여러 페이지를 차지하는 경우의 C10은 검사하지 않는다.

**제안.** 행마다 길이가 다른 OID 구간과 페이지 대응을 두고, 아직 소비하지 않은 힌트 구간을 코드와 같은 단위로 검사한다. 첫 창, 반 창 경계, 거리 상한, 끝의 짧은 창에 witness를 둔다.

### 10. Fault table과 검증 기록 — 일괄 Abort는 실패 중간 상태를 건너뛴다

`MAP.md:7,76,96,131-148,287-295`. 실패 가능한 구간은 spill의 새 페이지 획득과 체인 연결(`scan_manager.c:7317-7358`), 병합의 append/sort/open 중간 실패(7689-7709행), batch의 rows 재할당 후 vals 재할당 또는 값 복사 실패(`query_executor.c:12854-12890`), 워커가 pending을 내리기 전 interrupt 및 대기자의 재검사다. 이들은 C4 소유권, 부분 목록 폐기, 다음 실행의 초기 상태에 서로 다른 영향을 준다. BatchJoin.Stop은 held 상태를 남기고 Restart에서 초기화한다. BatchChain.Abort는 즉시 비우고 Restart가 없다. 어느 모델도 이 할당 지점 사이의 정리를 검사하지 않는다.

**제안.** fault 표에 각 실패 직전 획득한 자원, 정리 담당 스레드, 다음 허용 전이를 쓴다. temp file의 query ID와 조기 종료 후 해제, 정상/오염 trace를 분리한다. MAP의 84 cfg 실행 당시 BatchChain 해시는 `a65af2d438eb`였고 현재는 `e6b7c866dbf4`이며 cfg가 87개다. 기존에 기록한 결과는 그 스냅샷에 귀속된다. 전체 cfg가 통과해도 `trace-exempt`로 생략한 HEAD 실행과의 대응은 별도 증거가 필요하다.

## Other refinement rows and coverage

- MAP 102-112행의 값 복사, slice 인계, 순차 출력, 묶음 폐기는 단일 실행 스레드의 결과 추상화로 읽을 수 있다(`query_executor.c:12674,12820,12944`, `scan_manager.c:6605`). 실제 OpenRow와 모델 RunRow는 일대일 호출이 아니다. 모델은 `RunRow` 한 번에 완성된 결과 집합을 캐시에 넣을 수 있고 실제 엔진은 키별 삽입 중단, 부분 그룹, 재생 후 등록을 구별한다. MemoDrop은 저장소 폐기를 허용하지만 `can_insert`의 예산/적중률 판정 시점을 검증하지 않는다.
- MAP 119-128행의 Prefix와 Restore는 상위 값 복사·복원에 대응한다(`query_executor.c:12571,13732,13822,14139,14164`). Emit2의 semi/anti는 반환 규칙을 검사한다. 부질의 slice의 생애, 캐시 등록, 조기 재생은 Finding 4의 범위다. `BatchChain.mutant-late-close.cfg:3`은 기본 cfg와 BatchEnd 및 Restore도 다르다. option 구성에서 얻은 반례로 표시하고 현재 HEAD 규칙에서 한 조건만 바꾼 mutant를 별도로 유지할 필요가 있다.
- BitmapHash의 release-frontier, no-or, no-flush와 BatchJoin의 stale-slice, replay-any-order는 각 모델에 실제로 존재하는 누락·중복·순서 차이를 관찰한다. 반면 `BitmapHash.tla:665`의 freed-page witness는 완료와 free만 검사해 그 페이지를 표시했다가 skip했는지 구별하지 않는다. `BatchChain.tla:237`의 NotStoppedHeld도 종료 전에 출력한 행만 보고 종료 직전 보관 행의 유무는 보지 않는다. 각 경로의 사건 발생을 상태에 기록한 뒤 witness가 검사해야 한다.
- 완료된 TLC pass 로그 18개에서 마지막 coverage 블록의 모듈별 0회 평가 줄을 MAP 229-237행과 대조했다. MAP에 없는 줄 번호는 발견하지 못했다. 이번 pass-through 실행의 0회 줄은 190행으로 keep_on_error 전용이다. 별개로 `BatchChain.tla:228`의 Terminates와 `BitmapHash.tla:669`의 NotStagedAtBarrier는 제공 cfg에서 참조되지 않는다. 미참조 연산자는 coverage의 0회 줄 검사로 잡히지 않는다. 특히 pass-through cfg는 정상 종료까지 진행한다는 temporal property를 요청하지 않는다.

## Focused TLC results

`tools/tla/tla-check --only 'BatchChain.*pass*' --workers 1 --heap 1g docs/tla/CBRD-28032`를 별도 실행 디렉터리에서 돌렸다.

| cfg | 직접 확인한 결과 | distinct states | depth |
|---|---|---:|---:|
| pass-through | pass | 128,049 | 50 |
| witness-pass-span | NotSpan 위반 | 22,179 | 11 |
| mutant-pass-no-end | AllReturned 위반 | 35,154 | 17 |

`RESULT: PARTIAL (--only BatchChain.*pass*; 0 failed)`. 실행 로그와 소스 해시는 [실행 디렉터리](/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/CBRD-28032-20261120-181012-4057493)에 있다. 엔진과 모델 파일은 읽기만 했다.
