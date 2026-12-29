# CUBRID Tooling

CUBRID 개발 작업에 사용하는 독립형 도구와 agent skill의 공통 언어를 정의한다.

## Language

**JIRA 이슈 본문**:
QA, 의사결정자, 개발자가 이슈의 배경, 변경 범위, 완료 조건을 판단할 수 있도록 JIRA wiki markup으로 작성하는 간결한 본문이다. 작업 성격에 맞는 공식 템플릿을 따르며 상세 구현 및 내부 검증 절차는 포함하지 않는다.
_Avoid_: 분석 보고서, 구현 명세서

**상세 분석 자료**:
호출 경로, 근본 원인, 코드 수준 구현 검토, 세부 검증 기록처럼 담당 개발자에게 필요한 기술 자료다. JIRA 이슈 본문과 구분하며 필요한 경우에만 첨부한다.
_Avoid_: JIRA 이슈 본문

**PR 동기화 (sync)**:
CUBRID 엔진 PR 브랜치를 develop 기준으로 최신화하고, 그 PR의 TC 브랜치는 TC develop과 충돌하거나 새 TC가 필요할 때만 함께 최신화하는 작업이다.
_Avoid_: TC 최신화, PR rebase

**TC PR**:
엔진 PR N마다 봇이 두 TC 저장소(cubrid-testcases, cubrid-testcases-private-ex)에 하나씩 여는 `tc/pr-N` 브랜치의 PR로, 그 엔진 PR의 TC 변경이 담기는 유일한 자리다. 봇이 처음부터 ready로 열고, 엔진 PR이 머지되면 봇(TC Pin)이 변경 있는 쪽을 squash 머지하고 빈 쪽은 닫는다. 사람은 머지하거나 닫지 않는다(ADR 0093). 봇이 PR을 만들지 못하면 브랜치만 있다.
_Avoid_: TC 브랜치(fork 브랜치와 혼동), 테스트 PR

**후속 TC PR**:
엔진 PR이 이미 develop에 머지되어 봇의 `tc/pr-N`이 없는 이슈에 TC를 더하려고, 개인 fork의 `cbrd_<N>` 브랜치에서 upstream TC 저장소 develop으로 이슈당 하나씩 직접 여는 PR이다.
_Avoid_: TC PR(봇이 연 `tc/pr-N`과 혼동), 추가 TC PR

**TC 수정 PR**:
엔진 변경 없이, 이미 develop에 있는 케이스나 정답의 결함(정리 누락, 비결정성, 엔진 변경을 따라가지 못한 정답)을 고치려고 개인 fork 브랜치에서 upstream TC 저장소 develop으로 직접 여는 PR이다.
_Avoid_: 후속 TC PR(TC 추가용), TC PR(봇의 `tc/pr-N`)

**TC 판별 (sql / shell / 둘 다 / 범위 밖)**:
엔진 변경 diff를 함수 단위로 읽어, 사용자가 보는 값·에러·실행 계획·trace 토큰이 달라지는지로 TC의 종류를 정하는 판단이다. 결과가 달라지고 세션 안에서 관측되면 sql, 서버 재시작·동시 세션·유틸리티·숫자 단정(워커 수 등)이 필요하면 shell, 시간·I/O·메모리·로깅만 바뀌면 범위 밖(성능 전용)이다. 이슈 유형이 아니라 코드가 정한다.
_Avoid_: 이슈 유형으로 성능 여부 결정, "개선이니 TC 없음"

**정합성 TC**:
값을 만드는 경로가 바뀌었지만 옛 경로를 켜는 스위치가 없어 직전 빌드에서도 통과하는 TC다. 수정 전후 결과가 같음을 고정하는 것이 목적이며, PR 본문에 "직전 빌드도 통과"를 명시한다.
_Avoid_: 회귀 TC(직전 NOK가 필수인 것과 혼동)

**참조 쌍둥이 (reference twin)**:
sql TC에서 검사 질의 바로 뒤에 두는, 옛 경로를 강제한 같은 질의(`NO_UNNEST`, `parallel(0)`, `no_parallel_scan`, 파라미터 off)다. 두 결과 블록이 같아야 하며, trace 토큰이 잡지 못하는 값 오류를 잡는 유일한 장치다.
_Avoid_: 직렬 버전, 대조 질의

**세 지점 (직전 / 직후 / 최신)**:
TC를 증명하는 세 optdebug 빌드 — 수정 커밋의 부모, 수정 커밋, 실행 시점의 origin/develop. 회귀 TC는 NOK/OK/OK, 정합성 TC는 OK/OK/OK가 기대값이고, 최신에서만 다르면 develop 회귀로 JIRA에 보고하고 PR을 보류한다.
_Avoid_: before/after 두 지점만 비교

**양성 대조 (positive control)**:
검사하려는 경로가 실제로 실행됐음을 증명하는 검사다. shell TC에서는 첫 판정(`parallel workers: N` ≥ 2 등)이며, 실패하면 나머지 검사가 공허하게 통과하므로 즉시 NOK로 종료한다. sql TC에서는 케이스가 주장하는 모양(직렬 유지, 인덱스 스캔, 겹친 범위, 흩어진 키)을 서버가 실제로 돌았음을 보여 주는 answer의 plan·trace 줄(`key range`의 범위 수, `INDEX SCAN` 대 `agl:`, `min_max_only`, `skip order by`)이거나, 그런 줄이 없을 때 같은 데이터·반대 설정에서 결과가 달라짐을 보이는 대조 탐침이다. 양성 대조가 없는 주장은 세 지점이 모두 OK여도 공허하다.
_Avoid_: 사전 조건 체크(실패해도 계속 가는 것), 쓴 SQL이 곧 서버가 돈 모양이라는 가정

**해시 포기 (hash abandonment, HS_REJECT_ALL)**:
그룹바이 해시 집계 도중 선택도 휴리스틱(표본 튜플 대비 그룹 비율 초과)이 발동해 그 해시 컨텍스트의 해시 전략을 영구히 버리고 정렬 폴백으로 전환하는 런타임 결정이다. 직렬 스캔에서는 리더가, 병렬 스캔에서는 워커가 각자 정한다. 그때까지 누적한 그룹은 버리지 않고 테이블 전체를 partial list로 보존한 뒤 전환한다. GROUP BY 하나로 보면 행을 받은 해시 컨텍스트 중 하나라도 포기했으면 트레이스가 `hash: partial`이고, 모두 끝까지 유지했을 때만 `hash: true`다(CBRD-27727).
_Avoid_: 해시테이블 꽉 참, 메모리 초과, spill

**해시 축출 (hash eviction)**:
해시 메모리 예산을 초과했을 때 엔트리를 partial list로 덜어내고 해시 집계는 계속하는 동작이다. 해시 상태를 바꾸지 않으며 해시 포기와 무관하다.
_Avoid_: 해시 포기, HS_REJECT_ALL

**첫 행 사본 (first tuple)**:
해시 GROUP BY가 그룹마다 따로 보관하는 그 그룹 첫 행의 복사본이다. 그룹 키가 아닌 열을 출력할 때 그 값을 이 행에서 가져온다. 사본이 있는 그룹은 축출될 때 사본과 나머지 행의 부분 집계가 따로 나가고, 나중에 키로 다시 짝지어야 한다.
_Avoid_: 대표 행, 첫 튜플 출력(그룹 결과 행과 혼동)

**첫 행 사본 유지 (first-tuple retention)**:
해시 GROUP BY가 첫 행 사본을 만드는 예외 경우다. 기본은 사본 없이 첫 행부터 누산기에 넣어 축출된 그룹이 부분 집계 하나로만 나가며, 그룹 키가 아닌 값을 행에서 읽어야 하는 GROUP BY만 사본을 유지한다. 해당 여부는 계획 시점에 정해진다. 사본이 없는 그룹은 행이 들어온 순서대로 누산되고, 사본을 유지하는 그룹은 첫 행을 마지막에 누산한다(ADR 0034).
_Avoid_: 첫 행 사본 생략(생략이 예외인 것처럼 읽힘), HAVING 조기 적용(별개의 기각된 안)

**누산기 평탄화 (accumulator flattening)**:
해시 축출 또는 해시 포기로 그룹이 partial list로 나갈 때, 워드 누산기를 `DB_VALUE`로 눕혀 스필 포맷에 합류시키는 동작이다. 이 지점에서 반올림이 1회 발생하며, 재로드 시 seed 경로로 재시딩된다.
_Avoid_: 스필(축출·포기와 혼동), finalize(그룹 종료와 혼동)

**잔여분 해시 병합 (leftover hash merge)**:
해시 GROUP BY가 넘친 뒤 partial list에 남은 행과 부분 집계를 정렬 대신 키 해시 칸별 해시 표로 다시 접는 단계다. trace에는 `hash merge partitions`로 표시된다.
_Avoid_: 해시 포기(전략을 버리는 결정과 혼동), 병렬 GROUP BY 정렬(정렬로 합치는 기존 경로와 혼동)

**페이지 배치 (page batch)**:
힙 스캔의 행을 한 페이지씩 청크로 모아 필터와 집계 피연산자를 배열 위에서 한 번에 계산하는 실행 방식이다. 계산하지 못하는 청크와 그 페이지의 나머지는 행 경로가 처리한다.
_Avoid_: 벡터 실행(열 저장 엔진의 벡터화와 혼동), 배치 스캔(일괄 I/O와 혼동)

**런타임 필터 (runtime filter)**:
해시 조인에서 먼저 실행한 빌드 입력의 키로 프로브 쪽 가장 바깥 스캔 행을 조인 전에 미리 버리는 거름망이다. CBRD-27361에서는 단일 정수·DATE exact-set이었고, CBRD-28345에서 다중 컬럼·전 타입 블록 블룸 런타임 필터로 일반화한다. 버려지는 행은 짝이 없는 행뿐이라 조인 결과는 같다.
_Avoid_: 조인 술어 푸시다운(옵티마이저 재작성과 혼동)

**리더 잔여 직렬 (leader-serial residue)**:
병렬 폴백 정렬에서 워커 정렬이 끝난 뒤 리더 단독으로 남는 두 국면 — ② fan-in 병합(`sort_merge_worker_runs_to_one`)과 ③ 튜플당 put_fn drain(`sort_run_final_single`) — 의 시간 몫이다. IMP-032(구 IC-5)의 공략 대상.
_Avoid_: 직렬 꼬리(serial tail — 텔레메트리 지표와 혼동 금지), GROUP BY 전체 시간

**그룹 경계 정렬 분할 (group-boundary-aligned split)**:
consolidated run을 페이지 단위로 나눈 뒤(`sort_split_last_run` 그대로), 각 워커가 drain 시점에 선두의 이전 구간 연속 그룹을 건너뛰고 말미의 미완 그룹을 닫힐 때까지 초과 읽기하여, 모든 그룹이 정확히 한 워커에 통째로 귀속되게 하는 분할 규약이다. 이 규약 하에서 워커는 직렬과 동일한 순서로 동일한 튜플을 보므로 order-sensitive aggregate까지 의미가 보존된다.
_Avoid_: range partition(물리 재분배로 오해), 튜플 재분배

**귀속 프로브 (attribution probe)**:
A/B 증거가 아닌 귀속 증거를 얻기 위한 경량 측정 — 워밍업 1회 + 트레이스 1회 + perf 샘플, §6-c 블록 규율·quiet-gate 차단 미적용(bgload 기록만). 기대효과 산정과 스코프 분해 판단에만 쓰고 accept/reject 판정에는 쓰지 않는다.
_Avoid_: 텔레메트리 패스, A/B 블록

**계획시점 해시 적격 (plan-time hash-eligible)**:
XASL 생성 시 select 리스트와 HAVING절의 형태만으로 결정되는 정적 플래그로, 런타임에 해시가 실제로 유지됐는지와는 별개다. 런타임 해시 상태와 혼용하지 않는다.
_Avoid_: 런타임 해시 상태, hash: true/partial

**파티션 패스 간 리스트 인계 (cross-pass list handover)**:
파티션 스캔은 파티션마다 별도 병렬 패스를 돌고, 병렬 패스가 끝날 때 워커 리스트를 메인 리스트에 병합한다. 메인 리스트가 비어 있으면 페이지를 복사하지 않고 워커 리스트 객체를 그대로 인계받으므로, 인계받은 리스트는 닫혀 있고 튜플 디스크립터가 없다. 다음 패스가 직렬이면 메인이 그 리스트에 다시 쓰므로, 직렬 폴백 진입 지점에서 재오픈과 디스크립터 복구를 해야 한다. 대상은 결과 리스트와 집계 partial list 둘 다이며, 스캔 방식(순차·인덱스)과 무관하게 같은 규약이 적용된다.
_Avoid_: 리스트 병합(복사 경로와 이어붙이기 경로를 뭉뚱그림), swap

**TPC-H SF10 측정 자산**:
이 호스트의 TPC-H SF10 측정 자산 — `~/databases/tpch/`의 DB `tpch_sf10`(`CUBRID_DATABASES=~/databases/tpch`, 자체 `databases.txt`), 측정 conf `conf/tpch.conf`, 러너 `run_tpch.sh`, 질의 `tpch-sspq/queries/`. 적재 빌드·출처는 그 디렉터리의 `README.md`에 있고, 온디스크 포맷이 바뀐 빌드로 재는 측정에는 재적재가 선행돼야 한다 — 새 코드는 레거시 체인을 손상으로 취급하고, release는 assert 없이 오독하거나(CBRD-24094 2026-08-27, CBRD-26459 2026-09-22 뒤의 옛 `tpch_sf10`은 -1381로 부팅 거부) 아예 부팅을 거부한다. 재적재는 CS 모드 빠른 경로(`loaddb_worker_count=32`, PK·FK를 `-i` 단계로 옮김)로 하며, 적재용 `conf/load.conf`·측정용 `conf/tpch.conf`(data_buffer 16G)는 `CUBRID_CONF_FILE=`로 지정해 install의 conf를 건드리지 않는다. 포트 등록은 `1706 tpch_shared`.
_Avoid_: `~/databases/pr7866`(2026-10-11 삭제)·`.git_ignored_dir/conf/pr7866.conf`(옛 측정 conf)·`tpch-sspq/harness/`(옛 하네스), DB `tpch_sf10_q1`, `.vscode/TPC-H`

**신선한 체크포인트 (fresh checkpoint)**:
온라인 FULL 백업 진입 시점에 capture한 append LSA(T) 이후에 완료되어 redo LSA(R) ≥ T를 만족하는 checkpoint다. 백업 진입 전부터 진행 중이던 checkpoint는 R이 T보다 앞설 수 있으므로 아무리 기다려도 fresh로 인정하지 않는다.
_Avoid_: "진행 중 checkpoint 대기 완료"를 fresh로 간주, 최신 checkpoint

### 언네스트된 SEMI/ANTI JOIN의 조기정지와 메모이즈 (CBRD-27465, CBRD-27493)

**EXISTS 키 한도 주입 (EXISTS limit injection)**:
언네스트되지 않은 EXISTS 부질의에 재작성 단계가 LIMIT 1을 심어, 인덱스 스캔이 키 하나에서 멈추게 하는 장치다. 언네스트된 부질의는 이 단계를 거치지 않으므로 효과를 잃는다.
_Avoid_: 단건 정지(층위 불명), XASL_NEED_SINGLE_TUPLE_SCAN(도달하지 않는 별개 플래그)

**인덱스 키 한도 (index key limit)**:
인덱스 범위 스캔이 정해진 개수의 키를 읽고 스캔 자체를 끝내는 저장 층의 조기정지다. semi/anti inner에서는 첫 키가 곧 정답임이 보장될 때 — 인덱스 밖 필터가 없을 때 — 에만 1로 둘 수 있다. ORDER BY LIMIT·`rownum` 범위·`KEYLIMIT` 힌트를 옵티마이저가 인덱스 스캔에 내린 상한·하한(코드 `key_limit_u`·`key_limit_l`)도 같은 기제다. 그 자리의 바인드는 비교·키처럼 값으로 확정하는 소비자다 — 스캔이 열릴 때 값 타입을 보고 BIGINT 로 한 번 바꾼다(CBRD-27615).
_Avoid_: scan_immediately_stop(0건 전용 킬스위치), 단건 정지

**재진입 게이트 (single-fetch gate)**:
NL semi/anti inner에서 첫 통과 행 이후 조인이 같은 outer로 inner를 다시 묻지 않게 하는 조인 층의 래치다. semi join 의미 그 자체이자 anti 판정(매치 유무)의 통신 채널이며, 인덱스 읽기 양은 줄이지 않는다.
_Avoid_: 단건 정지, 조기정지(인덱스 키 한도와 혼동)

**부질의 결과 캐시 (subquery result cache)**:
언네스트되지 않은 상관 부질의의 결과를 상관값별로 기억하는 장치다. 언네스트되면 사라지며, 언네스트 후의 대응물은 메모이즈다.
_Avoid_: 메모이즈(다른 장치), 캐시(무엇의 캐시인지 불명)

**파티션 블록 반복 (partition block iteration)**:
일반 NL 조인이 파티션 inner를 도는 방식으로, inner의 파티션 하나가 바깥 루프의 블록이 되어 파티션마다 outer를 다시 스캔한다. 스캔 체인에서 첫 semi/anti 노드보다 위에서만 쓰인다. 한 블록 안에서 inner는 늘 같은 파티션이므로 메모이즈는 블록(파티션)마다 새로 만든다.
_Avoid_: 파티션 스캔(행 단위 파티션 탐색과 뭉뚱그림)

**행 단위 파티션 탐색 (per-outer-row partition probe)**:
semi/anti inner와 후속 조인이 자기 파티션을 도는 방식으로, outer 행 하나 안에서 전 파티션을 훑고 다음 행에서 첫 파티션으로 되감는다. semi/anti inner는 블록 반복이면 semi는 매치 파티션마다, anti는 무매치 파티션마다 outer를 중복 판정하므로 필연이고, 후속 조인은 블록 반복이 닿지 않으므로 이 방식을 따른다. 메모이즈는 키당 하나이며 한 행의 파티션 순회 전체를 덮는다.
_Avoid_: 파티션 스캔, 파티션당 메모이즈

**후속 조인 (following join)**:
스캔 체인에서 언네스트된 semi/anti 노드보다 아래에 놓인 일반 조인이다. 블록 반복이 첫 semi/anti 노드 위에서 멈추므로 semi/anti 노드를 통과한 outer 행마다 구동된다.
_Avoid_: SA inner(semi/anti 노드 자신), 후속 노드(semi/anti 노드까지 포함하는 것처럼 읽힘), 하위 조인

**파티션 프루닝 (partition pruning)**:
술어의 값으로 읽을 필요가 없는 파티션을 실행 전에 빼는 것. LIST·HASH·RANGE 파티션 모두에 쓰고, DML 이 행을 넣을 파티션을 고르는 일(DML 라우팅)과는 구분한다.
_Avoid_: 가지치기, 파티션 제거

**다중 파티션 스캔 (multi-partition scan)**:
파티션 테이블의 스캔으로, 프루닝로 남은 파티션 하나하나가 스캔 블록 하나다. 블록 반복과 행 단위 파티션 탐색이 도는 단위가 이 파티션이다.
_Avoid_: 다중 블록 스캔(클래스 계층 ALL의 클래스별 스펙까지 끌어들임), 파티션 스캔

**매치 전용 메모이즈 (match-only memoize)**:
semi/anti inner에서 outer 키별로 "매치 있음/없음"만 기억하는 메모이즈 모드다. 값을 저장하지 않고 조인 타입도 모르며, anti의 반전은 재생 시 실행기가 맡는다.
_Avoid_: 값 메모이즈, 부질의 결과 캐시

**메모이즈 생략 판단 (optimizer memoize skip)**:
옵티마이저가 통계로 NL inner의 outer 키가 거의 반복되지 않는다고 보고, 그 inner에 메모이즈 저장소를 만들지 않도록 표시하는 컴파일 시점 결정이다. 생략된 inner에는 실행 중 판단도 없으므로, 오판은 실행 중에 되돌려지지 않는다.
_Avoid_: 메모이즈 비활성(실행 중 해제와 혼동)

**실행 중 판단 (run-time memoize check)**:
실행기가 메모이즈 저장소의 hit 비율을 보고 기준 미만이면 그 저장소를 해제하거나 삽입을 멈추는 결정이다. 언제 판단하는지는 실행기 정책이 정하며, 해제된 저장소는 trace에 나오지 않는다.
_Avoid_: 런타임 비활성화, 메모이즈 off

**수습 단계 (memoize probation)**:
메모이즈 저장소가 키와 결과를 저장하기 전에 키가 반복되는지만 지켜보는 구간이다. 이 구간에서는 결과를 저장하지 않으므로 적중도 없다. 반복이 확인되면 저장을 시작하고, 끝까지 확인되지 않으면 그 저장소는 쓰이지 않는다. 실행 중 판단이 "저장해 본 뒤의 hit 비율"로 정하는 것과 달리 저장 전에 정한다 (CBRD-28466, 방향만 정해졌고 기준값은 측정 전).
_Avoid_: 워밍업(버퍼의 warm과 혼동), 샘플링

**메모이즈 키 (memoize key)**:
NL inner가 바깥 행 하나에 대해 내는 결과를 정하는, inner 밖에서 온 값의 묶음이다. join 순서에서 inner보다 앞선 스캔의 컬럼만 들어가며, 한 probe가 끝날 때까지 바뀌지 않는다. inner 뒤 스캔의 컬럼, inner 자신의 컬럼, 부질의 결과는 키가 아니다. 바깥 질의의 상관 값도 키가 아니다: 메모이즈 저장소는 그 부질의가 실행될 때마다 새로 만들어지므로 저장소가 사는 동안 바뀌지 않는다 (CBRD-27993, CBRD-27567).
_Avoid_: 바깥 키(outer 쪽 조인 키와 혼동), 캐시 키(부질의 결과 캐시의 키와 혼동)

**결과 재사용 (result reuse)**:
같은 키에 앞서 구한 결과를 다시 쓰는 실행 방식으로, 메모이즈와 상관 부질의 캐시가 여기에 속한다. 한 문장 안에서 같은 키의 결과가 바뀔 수 있는 식(비결정 연산자, DETERMINISTIC이 아닌 저장 함수, 세션 변수의 읽기와 대입)이 있으면 재사용하지 않는다. 세션 변수는 문장이 실제로 대입하는지와 상관없이 거부한다 (CBRD-27993).
_Avoid_: 캐싱(plan cache, 페이지 버퍼와 혼동), volatile(엔진에서는 fetch가 캐시하지 않는 연산자를 뜻함)

### SEMI/ANTI 해시 조인의 조건 분류 (CBRD-27379, PR 8001 리뷰 그릴링 2026-10-08)

**during-join 조건 (during-join term)**:
외부 조인이나 ANTI JOIN의 ON 절 조건 가운데 조인 키가 되지 않는 것으로, 바깥쪽 행과 안쪽 행 한 쌍이 짝인지를 판정한다. 거짓이면 그 짝만 버려지고 바깥쪽 행은 결과에 남을 수 있다(외부 조인은 NULL 채움, ANTI는 무매치).
_Avoid_: sarg(바깥쪽 스캔에서 행을 미리 거르는 조건과 혼동), ON 필터

**after-join 조건 (after-join term)**:
WHERE 절 조건 가운데 외부 조인의 NULL 채움 쪽을 참조해, NULL로 채운 행까지 포함한 조인 결과 행에 평가해야 하는 조건이다. ANTI JOIN에서는 일치 판정에 끼지 않고 무매치로 남은 바깥쪽 행만 거른다.
_Avoid_: during-join 조건, 일치 조건

### 해시 조인 split 과 사용자 취소 (CBRD-27557, PR 8105 리뷰 그릴링 2026-10-10)

**파티션별 임시 리스트 (partition temp list)**:
해시 조인 split 단계에서 튜플을 파티션 리스트에 옮기기 전에 잠시 모아 두는 리스트로, 직렬 split 은 파티션마다 하나, 병렬 split 은 워커 x 파티션마다 하나를 둔다. 여러 워커가 공유하고 build/probe 가 읽는 파티션 리스트와는 다른 객체다.
_Avoid_: 파티션 리스트(공유 리스트와 혼동), 워커 리스트

**빌드 입력 / 프로브 입력 (build input / probe input)**:
해시 조인의 두 입력 중 해시 테이블을 만드는 쪽이 빌드 입력, 그 해시 테이블을 찾아보며 한 행씩 읽는 쪽이 프로브 입력이다. outer/inner 는 질의에서의 자리, 빌드/프로브는 해시 조인 안에서의 역할이라 둘은 서로 다른 축이다.
_Avoid_: outer/inner(역할과 혼동), 작은 쪽/큰 쪽

**일회성 취소 플래그 (one-shot interrupt flag)**:
사용자 취소(`KILL QUERY`, csql Ctrl-C)가 트랜잭션에 거는 플래그로, 처음 검사한 지점(`pgbuf_fix` 진입 등)이 지운다. 그 지점이 에러를 버리면 취소 자체가 사라져 질의가 부분 결과로 끝날 수 있다. 매 검사마다 다시 감지되는 query timeout 과 다르다.
_Avoid_: query timeout, 인터럽트 상태(지속 상태로 오해)

### no-logging 인덱스 빌드의 실패 전파 (CBRD-27592 그릴링 2026-10-11)

**최초 실패 워커 (first-failure worker)**:
no-logging 병렬 인덱스 빌드에서 빌드를 멈추게 한 첫 실패를 낸 리프 구축 워커로, 그 빌드가 보고하는 오류는 이 워커의 오류다. 리더의 페이지 공급이 먼저 실패한 빌드에는 없다.
_Avoid_: 먼저 보고한 실패 워커(보고 순서와 실패 순서는 다르다), 원인 샤드(CTP 샤드와 혼동)

**멈춘 형제 워커 (stopped sibling worker)**:
최초 실패 뒤 페이지를 더 받으려다 멈춘, 같은 빌드의 리프 구축 워커다. 빌드 실패의 원인이 아니며 그 오류는 보고되지 않는다.
_Avoid_: 실패 워커, 취소된 워커(사용자 취소와 혼동)

### 임시 리스트 튜플 포맷 (지도: xmilex-git/workspace#179)

**복합 값 (composite value)**:
이 기획에서 집합, JSON 문서, 객체·외부 객체처럼 내부 구조나 참조 의미를 갖는 값을 묶어 부르는 말이다. 문자열은 길이가 가변이라는 이유만으로 이 분류에 포함하지 않는다.
_Avoid_: scratch(임시 작업 공간과 혼동), overflow(넘침 저장과 혼동), 가변 값(문자열까지 포함하는 다른 분류)

**레이아웃 디스크립터 (tuple layout descriptor)**:
리스트의 `type_list`에서 결정적으로 파생되는, 컬럼별 폭·정렬·캐시 오프셋과 리스트별 헤더 크기·비트맵 크기·상수 오프셋 접두 경계를 담은 스키마 상수 표다. 튜플 안에는 기록되지 않는다.
_Avoid_: 튜플 디스크립터(`QFILE_TUPLE_DESCRIPTOR` — 쓰기용 값 묶음과 혼동), 스키마

**상수 오프셋 접두 (constant-offset prefix)**:
튜플 안에서 첫 비캐시 컬럼 또는 이 튜플의 첫 NULL 컬럼 이전까지, 컬럼 위치가 레이아웃 디스크립터만으로 결정되는 선두 구간이다. 그 뒤 컬럼은 접두 증분 deform으로 읽는다.
_Avoid_: 고정 슬롯 구간, fixed-width 영역

**첫 비캐시 컬럼 (first non-cached column)**:
레이아웃 디스크립터가 상수 오프셋을 제공하지 않는 첫 컬럼. 첫 가변 컬럼과, 오프셋이 디스크립터 표현 상한을 넘는 첫 컬럼 중 앞선 것이다. 이후 컬럼은 모두 비캐시다.
_Avoid_: 첫 가변 컬럼(오프셋 상한 사례를 놓침), slow 컬럼

**첫 값 도메인 확정 (first-value domain resolve)**:
`DB_TYPE_VARIABLE`로 열린 컬럼의 도메인이 첫 non-NULL 값을 보고 구체 타입으로 결정되는 사건이다. 확정 전 그 컬럼의 값은 반드시 NULL이다.
_Avoid_: 도메인 확정(2026-09-29부터 가변 도메인을 정하는 행위 일반, #374), 레이아웃 확정과 혼용, 타입 추론

**레이아웃 확정 (layout finalize)**:
확정된 도메인 배열과 헤더 크기에서 레이아웃 디스크립터를 파생하는 순수하고 멱등한 계산이다. 도메인을 바꾼 코드가 같은 자리에서 다시 수행한다.
_Avoid_: 첫 값 도메인 확정과 혼용, 스키마 컴파일

**기존 튜플 호환성 (existing-tuple compatibility)**:
리스트의 도메인이나 레이아웃이 변경된 뒤에도 이미 기록된 튜플의 값과 컬럼 경계를 올바르게 해석할 수 있는 성질이다.
_Avoid_: 레이아웃 내부 일관성(현재 도메인과의 일치만으로 기존 튜플 호환성을 보장하지 않음)

**NULL-only 컬럼**:
해당 리스트에 지금까지 기록된 모든 튜플에서 값이 NULL인 컬럼이다. 이후 non-NULL 값이 기록될 수 있는지와는 별개의 상태다.
_Avoid_: nullable 컬럼(NULL 허용 여부와 기록 이력을 혼동), 빈 리스트

**접두 증분 deform (incremental prefix deform)**:
컬럼 k를 읽을 때 마지막으로 푼 컬럼 다음부터 이어서 걷고 진행 오프셋을 deform 캐시에 남기는 읽기 방식이다. 임의 순서 접근을 O(1) 재접근으로 만든다.
_Avoid_: 임의 접근 테이블, 오프셋 테이블

**역방향 가능 리스트 (backward-capable list)**:
생성 시점에 역방향 스캔이 허용된다고 선언된 리스트로, 튜플 헤더에 `prev_len`을 포함한다. 최종 결과 리스트·merge join 입력·분석함수 group/value 리스트가 해당하며, 그 외 리스트에서의 역방향 스캔은 계약 위반이다.
_Avoid_: scrollable 리스트, 양방향 리스트

**in-place 덮어쓰기 계약 (in-place overwrite contract)**:
리스트 안의 값을 제자리에서 바꾸는 것은 이미 bound인 값을 같은 인코딩 크기의 값으로 바꿀 때만 허용된다는 규약이다. NULL을 값으로 바꾸는 것은 허용되지 않는다.
_Avoid_: 튜플 갱신, 컬럼 업데이트

**튜플 슬롯 (tuple slot)**:
현재 튜플, 그 리스트의 레이아웃 디스크립터, 그리고 deform 캐시(걸어온 컬럼 수와 진행 오프셋)를 한 덩어리로 묶어 리더에게 건네는 객체다. 새 포맷은 자기 기술적이지 않으므로 튜플 포인터 혼자서는 읽을 수 없고 슬롯이 읽기의 단위가 된다. 튜플을 바꾸는 유일한 길은 슬롯 setter이며 그때 캐시가 리셋된다.
_Avoid_: 튜플 레코드(버퍼 소유만 뜻함), 커서

**위치 접근자 / 값 접근자 / 일괄 접근자 (locate / read / bulk accessor)**:
슬롯에서 컬럼을 읽는 세 층 — 위치 접근자는 본문 포인터와 길이·NULL 여부만 돌려주고, 값 접근자는 그것을 DB_VALUE로 만들며, 일괄 접근자는 튜플 전체를 값 리스트로 한 번에 푼다. DB_VALUE를 만들지 않는 소비자(해시 키, 카운터, 비교자)만 위치 접근자를 직접 쓴다.
_Avoid_: L0/L1/L2(CPU 캐시 용어와 혼동), getter

**튜플 조립기 (tuple assembler)**:
컬럼별 소스(DB_VALUE 또는 원시 바이트)의 배열을 받아 크기 계산과 채우기 두 패스로 새 포맷 튜플 한 개를 임의 버퍼에 만드는 단일 라이터다. 모든 튜플 생성 경로가 이것을 거치므로 "같은 입력은 같은 바이트"가 구조적으로 보장된다.
_Avoid_: 튜플 디스크립터, fast writer

**peek 값 (peeked value)**:
리스트 튜플의 바이트를 복사하지 않고 가리키는 DB_VALUE다. 스캔이 그 튜플을 떠나기 전까지만 유효하고, 문자열의 끝은 값의 크기로만 정해진다 — 본문 뒤에 종료 문자가 없고 다음 컬럼이나 다음 튜플의 바이트가 바로 이어진다.
_Avoid_: 공유 값(`pr_share_value`와 혼동), C 문자열

### HTAP POC (지도: xmilex-git/workspace#30)

**CUBRID CDC 인프라**:
CUBRID에 이미 존재하는 로그 변경 추출 층 — 서버측 `cdc_*`(log_manager.c) 데몬과 클라이언트 라이브러리 `cubrid_log` C API. 이벤트를 서빙할 뿐, 소비 루프는 포함하지 않는다.
_Avoid_: CDC agent(소비자와 혼동), 복제 기능

**CUBRID Debezium 커넥터 (debezium-connector-cubrid)**:
CUBRID CDC 인프라를 소비해 Debezium envelope로 Kafka에 내보내는 정식 Debezium 소스 커넥터. 이 프로젝트가 만드는 유일한 CDC 소비자다. CDC 접근은 POC의 JNA 래핑(ADR 0002)에서 `cubrid_log` wire protocol의 순수 Java 재구현으로 전환 (ADR 0012).
_Avoid_: cubrid-cdc-agent(자체 agent 안 — 기각됨), CDC 도구

**이벤트 카운터 (event counter)**:
커넥터가 CUBRID CDC 스트림의 비-TIMER 로그 아이템에 부여하는 결정적 일련번호. per-item LSA가 없는 CUBRID CDC에서 이벤트 position의 역할을 하며 `_version`과 `source.lsn`의 재료다. 같은 이벤트는 재전송돼도 같은 번호를 받는다.
_Avoid_: LSA(배치 커서일 뿐), Kafka offset

**재시작 anchor**:
커넥터가 재시작 시 로그 추출을 재개하는 배치 경계 LSA — 아직 COMMIT되지 않은 가장 오래된 in-flight 트랜잭션의 첫 DML이 도착한 배치의 경계(없으면 마지막 배치 out_lsa). COMMIT 위치가 아니다.
_Avoid_: 마지막 커밋 위치, 마지막 처리 위치

**current-state 복제본**:
ClickHouse ReplacingMergeTree(`_version`, `_is_deleted`)에 유지되는 원본 테이블의 최신 상태 사본. 정확한 조회는 canonical `FINAL` view를 통해서만 한다.
_Avoid_: 미러, 실시간 동기 테이블(동기 복제로 오해)

**full image 병합 (cond ⊕ changed)**:
`all_in_cond=1`로 확장된 cond(전 컬럼 before-image)에 changed(바뀐 컬럼의 after 값)를 덮어써 full after-image를 만드는 커넥터측 순수 계산. 상태 저장·추가 조회·엔진 패치가 없다 (ADR 0003).
_Avoid_: full image 제공(엔진이 준다는 오해), lookback

**쓰기 정지 스냅샷 (write-stop snapshot)**:
대상 테이블 쓰기를 멈추고 barrier LSA를 기록한 뒤 full scan을 적재하고, CDC를 barrier 이후부터 시작하는 POC용 초기 적재 방식. online snapshot은 제품 단계 과제다.
_Avoid_: 온라인 스냅샷, 일관 스냅샷(MVCC token 기반과 혼동)

**트랜잭션 버퍼 (transaction buffer)**:
커넥터가 trid별로 DML을 COMMIT까지 in-memory로 모으는 버퍼 — CUBRID CDC가 log-order raw(미커밋 포함)를 주므로 커밋-순서 재조립은 커넥터 몫이다(ADR 0004, 정책 ADR 0007). 상한은 opt-in 이벤트 개수 threshold뿐이며 bytes 상한·spill은 없다.
_Avoid_: Kafka producer buffer, 큐(순서 재조립 없이 흘리는 구조로 오해)

**abandon (트랜잭션 abandon)**:
threshold/retention 초과 트랜잭션을 버퍼에서 통째로 폐기하고 metric·WARN으로 알리는 동작(ADR 0007). 다운스트림 영구 유실이며 복구 수단은 재스냅샷뿐이다 — ABORT에 의한 정상 폐기와 다르다.
_Avoid_: rollback(정상 경로와 혼동), drop(경보 없는 유실로 오해)

**barrier LSA**:
쓰기 정지 중 캡처한, 스냅샷과 스트리밍의 경계가 되는 로그 위치. 스냅샷이 담은 상태와 CDC가 이어받는 지점의 정합을 보장하는 유일한 기준점이며, 재시작 anchor의 초기값이 된다. 스냅샷 row는 모두 이 경계 "이하"의 version(이벤트 카운터 0)을 받는다.
_Avoid_: 시작 LSA(스트리밍 관점만), 체크포인트(서버 내부 개념과 혼동), DDL halt(무관한 개념)

**DDL halt (DDL 정지)**:
커넥터가 captured 테이블의 DDL 중 **halt 판정 기준**에 걸리는 것을 감지하면 재시작 anchor를 DDL 이전에 고정한 채 fail-fast로 정지하는 1.0 동작(ADR 0008). 조치 없는 재시작은 같은 DDL에서 결정론적으로 다시 멈추며, 복구는 resnapshot 단일 절차뿐이다. mid-stream CREATE TABLE은 halt 대상이 아니다(WARN+metric).
_Avoid_: schema barrier(§7.8 구 용어 — 개명됨), barrier LSA(스냅샷 경계와 혼동), DDL 지원(자동 전파로 오해)

**halt 판정 기준 (halt criterion)**:
DDL이 로그 이벤트 없이 다음 중 하나를 바꿀 때만 DDL halt가 발동한다는 4축 기준(#75) — ① 행 인코딩(컬럼 추가·삭제·변경) ② 테이블 identity(rename, owner 변경) ③ 이벤트 key identity(PK 추가·삭제) ④ 테이블의 논리적 내용(TRUNCATE, DROP/PROMOTE PARTITION). 인덱스·FK·UNIQUE 추가/삭제와 행이 파티션 사이에서만 움직이는 파티션 재편(ADD/REORG/COALESCE 등)은 네 축 어디에도 안 걸려 계속 진행한다. 판별 불가면 halt가 기본값(fail-safe).
_Avoid_: "모든 ALTER는 halt"(면제 목록 무시), 스키마 변경(4축보다 넓은 말)

**HA halt (HA 정지)**:
커넥터가 재접속 시 소스 노드가 바뀌었거나 접속 노드가 master 상태가 아님을 감지하면 fail-fast로 정지하는 1.0 동작(ADR 0010). 캡처 대상은 master 단일 노드이며, failover 후 이어읽기는 미지원 — 복구는 새 master 대상 resnapshot 단일 절차뿐이다. 노드 identity는 snapshot barrier 캡처 시점부터 offset에 stamp되며(#78/P0-5), identity 없는 anchored offset은 fail-closed로 halt한다.
_Avoid_: HA 지원(무중단 이어읽기로 오해), failover 추적(자동 전환으로 오해), DDL halt(발동 조건이 다른 별개 가드)

**CDC 대상 집합 (extraction set)**:
커넥터 설정 `table.include.list`에서 나와 세션마다 서버에 선언되는 **휘발성** 캡처 대상 목록. 구별 기준은 이름이 아니라 classoid(OID)이며 서버가 이벤트마다 `cdc_is_filtered_class()`로 강제한다. DB에는 "이 테이블이 CDC 대상"이라는 영속 표식이 남지 않는다 — Oracle의 `ADD SUPPLEMENTAL LOG DATA`나 PG의 publication과 달리 유일한 출처는 커넥터 설정이다(ADR 0011 D12). 목록을 좁혀도 supplemental log는 전 테이블에 기록된다(전달만 줄고 기록은 안 줄어든다).
_Avoid_: publication(영속 카탈로그 객체로 오해), CDC 활성 테이블(DB에 표식이 있다고 오해), supplemental log 대상(기록 범위와 혼동)

**relation 사전 (relation dictionary)**:
서버가 CDC 스트림 안에서 `(classoid, owner, table)`을 알려주는 in-band 아이템. 해당 classoid의 첫 사용 아이템보다 반드시 앞서며, 세션이 갈리면 다시 전송된다(커넥터는 영속 캐시하지 않는다). 이것이 있어 커넥터는 `_db_class`(DBA 전용)를 읽지 않고도 이벤트를 테이블로 라우팅한다(ADR 0011 D4). 범위는 extraction 대상으로 지정된 테이블뿐이며, 그래야 권한 경계와 일치한다(D5). **이벤트 카운터에서 제외된다** — 세면 재연결 시 같은 이벤트가 다른 `_version`을 받아 RMT 수렴이 깨진다(D6).
_Avoid_: schema history topic(Kafka 토픽과 혼동), 스키마 사전(컬럼·타입은 별개 — JDBC 카탈로그 뷰에서 온다), 캐시(세션 간 보존으로 오해)

### javasp 병렬 (지도: xmilex-git/workspace#87)

**병렬 안전 선언 (parallel-safe declaration)**:
SP가 병렬 워커에서 평가되어도 안전함(읽기 전용·세션 상태 비의존)을 사용자가 자기선언하는 신규 DDL 속성. 결정성과는 별개 축이며(deterministic ≠ parallel-safe — PG `PARALLEL SAFE`/Oracle `PARALLEL_ENABLE` 선례), 무검증 신뢰 + 매뉴얼 경고 책임 모델을 따른다. 기존 DETERMINISTIC 선언에 소급 적용하지 않는다.
_Avoid_: DETERMINISTIC(서브쿼리 캐시용 별개 속성), READS SQL DATA(데이터 접근 특성 컬럼과 혼동)

**중첩 직렬 강등 (nested serial demotion)**:
병렬 문맥에서 평가 중인 SP가 콜백 SQL로 재귀 호출한 SP/질의를 병렬 플랜 없이 직렬로 실행하는 정책. 호출을 거부하는 게 아니라 강등하며, 중첩 깊이 제한(15)은 그대로다.
_Avoid_: top-SP-only(거부 정책으로 오해), 중첩 금지

**실행 체인 (execution chain)**:
하나의 SP 호출에서 시작해 재귀 호출로 이어지는 논리 호출 사슬. PL 세션은 체인을 복수 보유할 수 있고(체인 포레스트), 체인 내부는 LIFO(중첩), 형제 체인끼리는 독립이다. 재귀 깊이 제한(15)과 직렬 강등 플래그는 물리 세션이 아니라 체인 기준이며, 세션 경계(helper)를 넘어 전파된다(ADR 0013).
_Avoid_: 스택(세션 단일 LIFO 시절의 구조와 혼동), 워커(체인은 스레드가 아니라 논리 사슬 — 프레임마다 스레드가 다를 수 있다)

**체인 서브컨텍스트 (chain sub-context)**:
PL 서버 `Context`에서 체인별로 분리되는 실행 상태 — JDBC 연결·inBound 큐·tranId 검사. 클래스로더·TargetMethodCache·시스템 파라미터는 세션 Context에 남아 공유된다(Java static 상태의 세션 내 단일성 보존). 체인 첫 호출 시 지연 생성, 체인 종료 시 파기.
_Avoid_: 복합 키 Context(클래스로더까지 갈라지는 폐기된 후보), 서브세션

**병렬 적격 판정 (parallel eligibility judgment)**:
"이 SP 포함 질의를 병렬로 실행해도 되는가"의 판정. SP별 검사는 병렬 안전 선언 비트 **단독**이고("비트 set ⇒ Java SP"는 선언 DDL이 강제), 질의당 1회의 환경 게이트(`pl_transaction_control==no`)가 공통 판정 유틸 진입부에서 함께 확인된다. 판정은 클라이언트측 XASL 생성 시점에 내려져 플랜 비트로 동결된다.
_Avoid_: SP 성질 검증(선언은 무검증 신뢰), DETERMINISTIC/sql_data_access 검사(판정에 비관여)

**런타임 one-way 강등 게이트 (runtime one-way demotion gate)**:
실행 시점에 조건을 재검사해 캐시된 병렬 플랜을 **그 실행에 한해 직렬로 강등만** 할 수 있는(되살릴 수는 없는) 서버측 게이트 — 기존 `px_scan.cpp:391-403` 재검사 패턴과 동형. SP 포함 병렬 플랜이 `pl_transaction_control=yes` 세션에서 캐시 히트되는 구멍의 봉인과, 강등 체인(중첩 직렬 강등)에서 실행되는 질의의 px 경로 차단(#106 — 이 조건은 SP 플래그와 독립인 OR 분기)에 쓴다.
_Avoid_: 런타임 백스톱(선언 진위 검증으로 오해 — 환경 전제 확인일 뿐), 정책 거부(에러가 아니라 강등)

**싱글스레드 콜백 경로 (single-threaded callback path)**:
병렬 워커들의 콜백 SQL을 기존 클라이언트 콜백 채널(리더 rid) 하나로 한 번에 하나씩(K=1) 통과시키는 1단계 경로. 와이어 변경이 없고 클라이언트 관점에선 오늘의 순차 콜백과 동일하다. 2단계에서도 helper 고갈 시 강등 목적지로 남는다(정확성 무영향, 속도만 손해). 구현체는 `pl_session`의 재진입 락(`acquire/release_px_single_thread_callback`)이다.
_Avoid_: 콜백 funnel(구 용어 — #106에서 개명됨), 직렬 폴백(질의 전체를 직렬 플랜으로 되돌리는 것과 혼동 — 이 경로는 콜백 구간만 직렬), 다중화(태깅 멀티플렉싱은 폐기된 후보)

**콜백 helper (callback helper)**:
병렬 워커의 콜백 SQL을 실행하기 위해 cub_server가 fork+exec로 띄우는, 클라이언트 라이브러리를 링크한 브로커 비의존 경량 프로세스. 구현 바이너리는 PL 전용이 아닌 범용 `cub_compile_engine`(서버가 스폰하는 클라이언트측 SQL 컴파일·실행 엔진). cub_master 정상 경로로 서버에 접속·등록하고, 잡은 자신이 여는 전용 잡 소켓으로 px 워커가 직접 배달하는 2채널 구조다(#104 — 클라이언트 요청 채널 long-poll은 기각). helper 연결 하나가 곧 콜백 채널 하나. 질의당 helper ≤ DOP.
_Avoid_: 미니 csql(초기 비유 — csql 바이너리 재사용은 기각됨), helper CAS(브로커 CAS 풀 차용은 폐기된 후보 — csql발 질의가 깨짐), 워커(서버 내부 px 워커 스레드와 혼동)

**가시성 재현 (visibility reproduction / join-tran)**:
콜백 helper가 별도 트랜잭션이면서 호출자의 스냅샷을 import하고 호출자 MVCCID를 가시 집합에 포함해, 동일 트랜잭션에서 실행한 것과 같은 읽기 결과를 재현하는 것(PG 병렬 워커 snapshot/XID import 선례). "동일 트랜잭션 요구"의 공식 완화형 — tran_index 공유가 아니다.
_Avoid_: 같은 MVCCID 공유(helper가 쓰기 주체가 되는 것으로 오해 — helper는 읽기 전용, 가시 집합에만 포함), 스냅샷 격리 위반(직렬↔병렬 결과 동일성이 목적)

**join-tran 핸드셰이크 (join-tran handshake)**:
서버가 콜백 잡을 helper에 디스패치하는 시점에 원자적으로 수행하는 가시성 재현 절차 — vacuum pin을 먼저 publish한 뒤 스냅샷을 복제하고(pin-먼저-복사-나중, ADR 0014), 호출자 MVCCID를 helper의 가시 집합에 넣고, attach 레지스트리에 등록한다. 잡 완료 시 역순으로 purge하며, "잡 없이 join된 helper"라는 중간 상태는 존재하지 않는다.
_Avoid_: 별도 join RPC(helper발 왕복으로 오해 — 서버측 디스패치 시점 수행이 맞다), 연결 수명 상태(잡 단위가 맞다)

**attach 레지스트리 (attach registry)**:
호출자 트랜잭션에 두는 "지금 join 중인 helper 트랜잭션 집합". 호출자 인터럽트의 helper 전파, 호출자 종료(커밋/어보트/연결단절) 시 helper 전원 인터럽트+detach 대기, 정리 훅 — 세 문제를 푸는 단일 매개체다. 락 매니저에는 "같은 편 트랜잭션" 개념이 없으므로 락 면제와는 무관하다.
_Avoid_: 락 그룹(락 호환성 예외로 오해), 세션 레지스트리(트랜잭션 단위가 맞다)

### CAS 통합 (지도: xmilex-git/workspace#112)

**서버 공용 스키마 캐시 (shared schema cache)**:
모든 세션이 함께 쓰는, 서버에 하나뿐인 테이블 정보다(CBRD-29537, ADR 0109). 세션 워크스페이스를 대신한다. 스키마 락이 보호하고, 행은 담지 않는다.
_Avoid_: 공유 워크스페이스(행과 세션 상태까지 공유하는 것으로 읽힌다)

**실행 영역 (execution memory)**:
계획을 실행하는 동안에만 있는, 실행마다 따로인 메모리다(CBRD-29538, ADR 0109). 읽는 위치, 중간 결과, 집계 값처럼 바뀌는 것이 여기 있고, 계획에는 바뀌지 않는 것만 남는다.
_Avoid_: 계획 사본(clone: 바뀌지 않는 부분까지 복사한 것)

**커넥션 프런트 (connection front)**:
CAS 통합 아키텍처(#112)에서 브로커 마스터의 축소된 새 역할 — accept·접속 선별·IP ACL·admission control(잡큐)을 수행한 뒤 클라이언트 fd를 CAS 대신 로컬 cub_server에 핸드오프하고 데이터 경로에서 빠지는 접속 시점 전용 계층(#116 D1). 브로커 호스트 = DB 호스트가 강제되며(핸드오프는 로컬만), 질의당 왕복은 jdbc→server 1-hop이다.
_Avoid_: 브로커 제거(폐기된 초기 목적지 — 마스터는 존치한다), 프록시/중계(Linux에서 바이트를 중계하지 않는다), CAS(프로토콜 처리·SQL 실행 주체가 아니다)

**세션 객체 컨텍스트 (session object context)**:
client workspace(MOP 테이블·MOBJ heap·AREA 할당자·SM_CLASS·트리거/템플릿 상태)가 서버 편입 후 서버 스레드 문맥에서 갖는 재규정된 역할(#123). 역할은 셋으로 분해된다 — ① 컴파일러·DDL 코드가 소비하는 스키마 표현, ② 트랜잭션 스테이징(DDL의 쓰기 경로 그 자체: SM_TEMPLATE·dirty MOP·flush), ③ 네트워크 왕복 회피 캐시. 서버 편입으로 존재 이유가 사라지는 것은 ③뿐이므로 구조는 존치하고(SA 모드가 산 증거), 표현 통합(서버 카탈로그와의 이중 표현 해소)은 이 맵 밖 후속 트랙이다. 불변식: **실행 핫패스는 세션 객체 컨텍스트를 참조하지 않는다**.
_Avoid_: 카탈로그 캐시(역할 ③만 가리키는 옛 프레임 — 캐시가 아니라 표현이자 쓰기 경로), 워크스페이스 제거(폐기된 후보 — 컴파일러 재작성과 등가)

**역접속 콜백 종단 (in-server callback termination)**:
PL 실행 중 JVM(cub_pl)에서 돌아오는 `INTERNAL_JDBC` 콜백(SQL prepare/execute·OID·collection·트랜잭션 제어 등)과 PL/CSQL 컴파일 semantics 질의를 CAS로 중계하지 않고 cub_server가 자기 안에서 끝내는 구조(#120). SA_MODE의 in-process `method_dispatch()` 분기가 템플릿이며, invoke 루프에 블록된 그 서버 워커 스레드가 동기 처리한다(트랜잭션 조인 = 연결 동일성→스레드 동일성). cub_pl 프로세스·서버↔JVM 와이어는 무변경 — 재배선은 전적으로 cub_server 내부다. 핸들 캐시는 CAS 프로세스-전역 싱글턴(사실상 per-session이던 것)의 충실한 번역으로 `cubpl::session`이 소유한다.
_Avoid_: JVM 편입/JNI 직결(기각 — 순방향은 이미 직결, 크래시 격리 상실), 역접속 제거를 cub_pl 제거로 오해(존치한다), 콜백 프로토콜 변경(Java측 무변경 계약)

**reset-테이블 사전 적용 (connect-time reset-table pre-application)**:
CAS 통합 후 HA 접속-시 판정의 원칙(#121 D2) — 서버가 세션 수립 시점에 `xtran_should_connection_reset`의 타입×HA상태 테이블을 미리 적용해, 받아봤자 즉시 reset될 조합(RW×standby, SO×active, 복제지연×standby, replica 불일치, maintenance×비허용)을 드라이버가 재시도 가능한(retryable) 형태로 거절하는 것. 현행 2-pass 능력 XOR(CAS내 클라이언트 라이브러리 검사)을 대체하는 서버측 단일 진실 소스이며, 트랜잭션 경계 reset은 백스톱+치유 트리거로 축자 생존한다. 테이블에 행이 없는 조합(RO×active 등)은 수용한다.
_Avoid_: 관용 단일-pass(기각 — failover 후 구-active가 RW 세션을 받아버려 드라이버가 신-active로 못 가는 고착 회귀), 능력 XOR의 대칭 거절 승계(RO×active 거절은 미승계)

**트랙 A / 트랙 B (track A / track B)**:
CAS 통합 실행의 2대 작업 트랙(#122 D1) — **트랙 A** = 컴파일러·client 절반의 서버 편입(전역상태 세션-로컬화, RPC 접기, DDL, plcsql), **트랙 B** = 접속 프런트(핸드오프, CAS 프로토콜 화자화, HA 의미론, CAS 제거). A 선행이 원칙: 프런트가 먼저 서면 서버에 컴파일러가 없어 동작하는 중간 상태가 성립하지 않는다.
_Avoid_: 티켓 원안의 "프런트 먼저" 순서(기각), 트랙 병행 착수(A3↔A4의 병렬은 트랙 A 내부 이야기다)

**통합 브랜치 (integration branch, `cas-merge`)**:
CAS 통합 산출물이 누적되는 fork(`xmilex-git/cubrid`)의 장수 브랜치(#122 D3) — upstream `CUBRID/cubrid` develop 기준으로 절단하고 주기적 머지(리베이스 아님)로 추종하며, 스테이지 PR(`wf122/<스테이지>-<슬러그>`)의 머지 대상. 중간 스테이지는 단독 upstream 반입이 불가하므로(1-hop 없이는 사용자 가치 없음) 여기에 모아 기존 CAS 통합 upstream PR로 제출한다.
_Avoid_: develop 직행 PR 스택(기각), 리베이스 추종(공개 브랜치 이력 파괴)

**폴드 단독 바닥 (fold-alone floor)**:
PR 7837이 담는 폴드(컴파일러·CAS 프로토콜 처리의 서버 편입 + 핸드오프)만 적용한 상태의 성능 — 의도적으로 compact하지 않은 bolt-on이며 develop 추종을 위해 compaction 단계를 건너뛴 결과다. 폴드의 가치가 아니라 바닥이고, 그 위의 독립 최적화(U1~U3 등 서버 단독 변경)는 폴드와 별건으로 센다. 논의 자료에서는 숨기지 않고 첫 문단에 둔다(2026-10-06 그릴링).
_Avoid_: 2.17배를 폴드 효과로 서술, 독립 최적화를 폴드 필요성의 근거로 서술, 폴드 단독 수치의 생략

**최신 커밋 권한 읽기 (committed authorization read)**:
(폐기, ADR 0101로 대체) ADR 0048에서 폴드 서버(SERVER_MODE)의 권한 캐시 갱신(`authenticate_cache::update`)이 사용자의 그룹과 grant를 `LC_FETCH_COMMITTED_VERSION`으로 읽고 `au_revoke_class`가 `sm_touch_class`로 클래스를 touch하던 규칙이다. develop의 `CBRD-28724`(auth epoch, #9038)와 `CBRD-28482`(statement cache, #8811)가 같은 목적을 맡고 열린 읽기 트랜잭션 중 `REVOKE`를 막지 않으므로, 폴드는 ADR 0101에서 ADR 0048과 locator H2/H3 두 줄을 모두 되돌려 develop과 같은 스냅샷·`snapshot_auth_epoch` 규칙을 따른다.
_Avoid_: ADR 0048을 현재 폴드 규칙으로 서술, 폴드 `REVOKE`가 `SCH_M_LOCK`을 잡는다는 서술

**native METHOD 거절 (native method refusal)**:
(바뀜: ADR 0109 — CBRD-29540이 C 메서드를 되살린다. 아래는 PR 7837의 상태다.) 폴드 서버(SERVER_MODE)가 클래스의 사용자 정의 native C METHOD를 `sm_dynamic_link_class`에서 METHOD 파일을 적재하기 전에 `ER_SM_DYNAMIC_LINK_PROBLEMS`(-237)로 거절하는 규칙(ADR 0049). 내장(static) 메서드와 Java·PL/CSQL 루틴은 해당 없다. CS/SA는 바뀌지 않는다.
_Avoid_: "METHOD 미지원"(내장 메서드와 PL 루틴은 지원된다)

**client 절반 AREA abort (client-half AREA abort)**:
폴드 서버에서 AREA 할당 실패가 트랜잭션을 abort하는 범위: 등록된 세션 브래킷의 client 절반(`db_on_server == 0`, dispatch 안 포함)일 때만, 국면(컴파일·읽기·변이) 무관하게 abort한다(develop CAS와 같음, ADR 0050). 브래킷 없는 스레드·등록 클라이언트 없는 브래킷·서버 절반은 할당만 실패시킨다.
_Avoid_: "OOM이면 세션 abort"(서버 절반은 문장 에러), "변이 중 OOM만 abort"(#128 D8의 대체된 문언)

**발급 로케이터 (issued internal LOB locator)**:
서버가 한 세션의 결과로 보낸 내부 BLOB/CLOB 값의 로케이터다(CBRD-26929). 그 세션은 테이블을 읽을 권한 없이도(뷰만 읽는 사용자) 발급 로케이터로 값의 내용을 읽는다. 발급되지 않은 로케이터는 테이블의 SELECT 권한이 있어야 읽는다. develop은 집합을 CAS 프로세스에 두고 CAS가 클라이언트를 놓을 때 서버 세션에 넘긴다. 폴드는 처음부터 서버 세션에 둔다(ADR 0083 결정 79). 세션을 다시 잡은 클라이언트는 두 쪽 모두 그 집합을 본다.
_Avoid_: 채택 로케이터(클라이언트가 보낸 값으로 서버가 받지 않는 로케이터), 업로드 토큰

**파서 중첩 한도 (parser nesting limit)**:
식 트리의 중첩 깊이 한도 16384(`PT_MAX_NESTING_DEPTH`). 넘으면 파스 에러이며 CS·SA·폴드 모두 같다(ADR 0051). 목록을 사슬로 펴는 구문은 목록 길이 + 인자 깊이로 세고, 중첩 서브쿼리는 세지 않는다. VALUES 행, IN 목록, SELECT 목록처럼 나열만 하는 목록의 길이도 세지 않으며 한도가 없다(#731). 집합 연산(UNION·DIFFERENCE·INTERSECTION) 사슬의 깊이는 따로 `max_recursion_sql_depth`(기본 400)와 비교해, 넘으면 develop 실행기와 같은 -1137이며 `CREATE VIEW`·`PREPARE`도 그때 거절된다(#736).
_Avoid_: "스택 가드"(스택 잔량을 재지 않는다)

**머지 조건 / 릴리스 게이트 (merge condition / release gate)**:
폴드가 다음 버전 라인의 시작점(11.5.0 code freeze 직후 develop)에 들어가기 위한 조건과, 그 버전이 출시되기 위한 조건의 구분. 머지 조건 = CI 4종 green·코어 0·YCSB C/sysbench RO develop 비악화; 릴리스 게이트 = 제품화 과제(#259의 6대 과제)·QA 인계 test.md. 머지는 일방향 문이며 실패 시나리오는 롤백이 아니라 릴리스 연기다.
_Avoid_: 머지와 릴리스를 한 "검증" 으로 묶는 서술, feature 브랜치 장기 존치(월 34% 파일 겹침으로 기각), 런타임 CAS 공존 모드(기각)

**표준 smoke 스크립트 (standard smoke scripts)**:
스테이지 게이트의 smoke를 정의하는 단 2개의 누적형 스크립트(#122 D5) — **트랙 A용**: unit 하네스 내 in-process 시나리오(연결→prepare→execute→fetch→커밋; A4 이후 다중-세션 변형 추가), **트랙 B용**: JDBC 실드라이버 스크립트(접속→DML/DDL→취소→재접속; B3부터 failover 1회). 스테이지마다 새로 발명하지 않고 케이스를 누적한다. 중간 CTP는 없으며(#122 D4) 최종 게이트에서만 CTP·YCSB가 돈다.
_Avoid_: 스테이지별 일회성 테스트 스크립트, 중간 CTP sql/medium 게이트(#122 D4로 폐지된 옛 맵 문구)

**유틸리티 채널 (utility channel)**:
(폐기, ADR 0083으로 대체) CAS 통합 뒤에도 관리 유틸리티와 HA 데몬이 legacy client RPC로 서버에 닿게 두려던 옛 결정(#126 D7/D8)의 이름이다. 2026-12-06에 사용자가 뒤집었다: 유틸리티와 HA 데몬의 기능도 서버로 옮기고 이 경로는 없앤다. 지금의 말은 "얇은 명령어 도구"다.
_Avoid_: 이 용어를 PR 7837의 최종 상태를 가리키는 데 쓰는 것

**얇은 명령어 도구 (thin command tool)**:
서버에 명령만 보내고 서버가 실행한 결과를 받아 보여 주는 실행 파일이다. CAS 통합 뒤 서버 밖에 남는 관리 유틸리티(`cubrid lockdb`, `loaddb`, `unloaddb` 등)와 thin csql이 이 형태다. 기능(검사·실행·결과 만들기)은 전부 서버 안에 있고, 도구는 인자 전달·파일 바이트 전달·취소·출력만 한다. SA 모드(`-S`)로 도는 유틸리티와 서버 없이 도는 유틸리티(`createdb`, `restoredb`), 그리고 마스터·브로커는 이 말의 대상이 아니다.
_Avoid_: thin client(드라이버 쪽 2티어 전환을 가리키는 설계안의 말과 섞인다), 유틸리티 채널

**원격 입양 (remote adoption)**:
다른 호스트의 얇은 명령어 도구, thin csql, 로그 수신기가 `db@host`로 붙는 길이다. 그 호스트의 `cub_master`가 받은 소켓을 서버에 넘기고, 서버가 그 소켓을 폴드 세션으로 삼는다. 브로커를 거치지 않으며 브로커 자리를 쓰지 않는다. 누구를 받는지는 develop의 규칙과 같다: 비밀번호가 맞으면 어디서든, 비밀번호 없이 DBA로 도는 관리 유틸리티는 이 호스트나 HA 노드에서, 로그 수신기는 HA 노드에서만.
_Avoid_: 원격 직결(로컬 UNIX 소켓의 `DIRECT_CONNECT`와 섞인다), 유틸리티 채널

**파일 연산 프레임 (file operation frame)**:
원격 입양으로 온 세션의 `loaddb`·`unloaddb`가 파일을 다룰 때 서버가 그 세션의 접속으로 얇은 명령어 도구에 보내는 요청 하나다(열기, 읽기, 쓰기, 닫기, 지우기, 접근 검사). 도구가 자기 호스트에서 그 일을 하고 답한다. 그래서 파일은 명령을 실행한 호스트의 것이고, 서버는 도구가 말한 경로를 열지 않는다. 로컬 소켓으로 온 세션에는 쓰지 않는다: 그때는 서버가 직접 연다.
_Avoid_: 파일 전송·업로드(파일을 통째로 옮기지 않는다), 스트림 세션

**HA 스레드 묶음 (HA thread group)**:
CAS 통합 뒤 `copylogdb`·`applylogdb` 프로세스가 하던 일을 그 노드의 `cub_server` 안에서 하는 스레드들이다. peer 호스트 하나에 로그 수신기 하나와 로그 적용기 하나가 있고, 각각이 묶음 하나다. `cub_master`는 프로세스 때와 같은 항목으로 묶음을 보여 주고, 서버에 시작과 중지를 요청하며, 묶음이 끝나면 서버가 알린다. 한 서버 안에 같은 종류·같은 peer의 묶음은 하나뿐이다. 서버가 죽으면 그 서버의 묶음은 전부 없어진다. 묶음은 시작할 때마다 프로세스가 그랬듯 설정 파일과 환경을 다시 읽고, 서버가 시작할 때 읽은 값이 아니라 그 값으로 일한다.
_Avoid_: HA 데몬(옮긴 뒤의 것을 가리킬 때), HA 프로세스

**로그 수신기 (log receiver)**:
(바뀜: ADR 0109 — CBRD-29535가 끝나면 서버 밖의 프로세스가 되고, 이 노드의 서버가 꺼져 있어도 로그를 받는다. 아래는 PR 7837의 상태다.) peer 서버에서 로그 페이지를 받아 이 호스트의 사본 로그에 쓰는 HA 스레드 묶음이다. `copylogdb`가 하던 일이며 사본 로그의 위치와 형식은 그대로다. peer 서버에는 폴드 세션 하나로 붙는다. 이 노드의 서버가 떠 있지 않으면 수신기도 없다.
_Avoid_: 로그 복사기, copylogdb 스레드

**로그 적용기 (log applier)**:
사본 로그를 읽어 이 서버의 DB에 반영하는 HA 스레드 묶음이다. `applylogdb`가 하던 일이며, 그 스레드(coordinator, `ha_apply_worker_count`개 워커, apply info 스레드)가 저마다 소켓이 없는 폴드 세션 하나로 돈다. 묶음의 중지는 이 세션들의 트랜잭션을 모두 인터럽트한다. 한 DB에 로그를 반영하는 적용기는 한 번에 하나다.
_Avoid_: applylogdb 스레드, 복제 스레드

**로그 전송 세션 (log shipping session)**:
peer 노드의 로그 수신기가 붙어 이 서버의 로그 페이지를 받아 가는 폴드 세션이다. develop에서 `copylogdb`에 로그를 보내던 log writer 요청이 하던 일이다. 서버가 멈출 때 다른 세션보다 늦게, 꼬리 로그를 보낸 뒤에 끝난다.
_Avoid_: 로그 기록자, LOGWR 세션

**꼬리 로그 (shutdown tail log)**:
서버가 멈출 때, 로그 전송 세션이 아닌 세션이 모두 끝난 뒤 마지막으로 flush하는 로그다. 로그 전송 세션은 이 로그까지 peer에 보내고 끝나므로, 그때 연결돼 있던 peer는 이 로그까지 갖는다. 그 뒤 서버가 내려가며 쓰는 로그는 peer에 가지 않는다(develop과 같다).
_Avoid_: 마지막 로그(flush 시점을 말하지 않음)

**thin csql (서버-렌더 텍스트 모델)**:
CAS 통합 후 csql CS 모드의 형태(#126 D1/D2) — CCI 전송으로 CAS V12를 말하는 '또 하나의 드라이버 클라이언트'이며, 값 렌더링은 psql처럼 서버가 한다: additive function code로 서버가 편입된 기존 포매터(csql_result_format)를 세션 워크스페이스 위에서 실행해 완성 텍스트를 반환하고, csql은 정렬·페이징·터미널만 담당한다. 세션 커맨드(;schema 류)도 같은 방식. 로컬 접속은 서버 입양 UNIX 소켓 직결(브로커 무의존), csql -S는 libcubridsa dlopen 그대로 존치.
_Avoid_: CCI 타입 위 포매터 재작성(기각 — ~1000줄+MONETARY 심볼 등 바이트 호환 불가 4점), csql 전용 경량 프로토콜(기각), 클라이언트측 DB_VALUE 재구성

**스캔 패스 (scan pass)**:
병렬 스캔 manager가 `open()`부터 `read()`를 거쳐 `read_finalize()`까지 한 번 도는 단위다. 파티션 테이블은 파티션마다 한 패스를 돌며(`qexec_init_next_partition`이 스캔을 재오픈), 패스가 바뀌어도 원본 XASL의 `agg_list`는 동일한 누산기를 계속 가리킨다. "스캔 블록"이 물리적 분할 단위라면 패스는 manager 수명 단위다.
_Avoid_: 스캔 블록(물리 분할과 혼동), 쿼리 실행 1회(패스는 여러 번)

**누산기 재이주 (accumulator re-homing)**:
`AGGREGATE_TYPE::accumulator.value`/`value2`의 버퍼를 한 힙에서 다른 힙으로 옮기는 동작 — 대상 힙에서 `pr_clone_value`로 복제하고 원래 힙에서 `pr_clear_value`로 해제한 뒤 대입한다. 병렬 BUILDVALUE 경로에서 워커 병합용 heap 0(malloc)과 코디네이터 private heap(lea) 사이를 오간다. 값 복사이지 소유권 표시 변경이 아니므로, 어느 쪽으로 옮겼는지를 코드가 따로 알아야 한다.
_Avoid_: 힙 전환(`db_change_private_heap` 자체와 혼동), 얕은 대입

**GROUP_CONCAT 누적 버퍼 (GROUP_CONCAT accumulation buffer)**:
한 그룹의 GROUP_CONCAT 결과를 쌓는 누산기 값의 버퍼로, 필요할 때만 2^n으로 커지고 `group_concat_max_len`을 넘지 않는다. 그룹의 첫 값에서 새로 잡히고 누산기 재이주로 교체되면 용량을 모르는 상태가 된다(RND-2891).
_Avoid_: 누적 문자열(매 행 새로 만드는 값과 혼동), group_concat 캐시

**빌림·반납 브래킷 (borrow/return bracket)**:
CBRD-27327의 채택 수정 형태 — 패스 **시작**(`manager::open()`의 handler 생성)에서 누산기를 코디네이터 heap → heap 0으로 빌리고, 패스 **안**(`read_node`)에서 heap 0 → 코디네이터 heap으로 반납하는 대칭 규약이다. 반납을 패스 끝(`read_finalize`)에 두면 안 되는 이유는 `read_finalize`가 `manager::end()`를 통해 쿼리 최종 종료 시에도 불리기 때문이다. ADR 0015 참조.
_Avoid_: 파티션 게이트(증상 회피안 — 기각), `read_finalize` 반납(최종 teardown에서 재발)

**체크포인트-조용 레그 (checkpoint-quiet leg)**:
YCSB 게이트 레그를 측정창 안에서 체크포인트가 발화하지 않는 conf(`checkpoint_every_size`·`checkpoint_interval`을 실행 길이 위로)로 수행하는 규약이다. 서버 이벤트 로그의 체크포인트 이벤트 0회가 레그 유효 조건이며, 비교 대상이 cas-merge 자기 자신이라 #125 절대치 비교는 포기한다. 체크포인트를 끄는 것이 아니라 창 밖으로 미루는 것이다.
_Avoid_: 체크포인트 비활성화, #125 conf(축자 conf와 혼동)

**귀속 hold (attribution hold)**:
게이트에서 p99가 기준선 중앙값 대비 허용폭(현재 +10%)을 넘었을 때 자동 fail이 아니라 원인 귀속을 요구하며 판정을 보류하는 상태다. 선존 기계로 귀속되면 기록 후 통과하고, 귀속에 실패하면 fail이다.
_Avoid_: 자동 fail, 참고 지표(무시와 혼동)

**접속 응답 (connect ack)**:
접속 프런트가 드라이버에게 보내는 4바이트 `0`으로, 드라이버는 이것을 받아야 다음 단계로 간다 — 평문 접속은 db_info 전송, SSL 접속은 TLS 시작. CAS 시절에는 배정된 CAS가 보냈고, 통합 후에는 브로커가 대신 보내되 SSL 접속은 핸드오프가 끝난 뒤에 보낸다(그릴링 2026-10-26: 입장 대기 중 핸드셰이크 예산이 소진되는 결함의 수정).
_Avoid_: 접속 성공 응답(세션 수립 전이다 — 거절은 이 뒤에도 가능하다), HANDOFF_ACK(서버→브로커 제어 채널 메시지와 혼동)

**입장 대기 (admission wait)**:
통합 서버의 자리(`max_clients`: 모든 브로커의 붙은 세션을 합친 수)가 차서 접속이 자리를 기다리는 시간으로, CAS 시절의 잡큐 대기와 같은 자리다(#672). 접속은 브로커에서 자기 DB 의 대기열에 서서 기다리고, 다른 DB 의 접속은 막히지 않는다. 쉬는 세션이 있으면 서버가 양보시켜 자리를 만든다. 드라이버는 이 동안 접속 응답을 기다리며, 상한은 60초(고정)다 — develop 은 상한 없이 기다리고 드라이버의 connectTimeout 이 끝낸다. 로그인에서 DBA 그룹 밖으로 밝혀진 평문 접속도 일반 자리가 날 때까지 여기서 기다린다. 새 접속은 먼저 기다리는 접속 뒤에 서지만, 이렇게 일반 자리만 기다리는 접속 뒤에는 서지 않는다 — 새 접속이 DBA 면 예약 자리(`reserved_dba_clients`)로 들어가야 하기 때문이다. `MAX_NUM_APPL_SERVER` 는 상한이 아니다.
_Avoid_: 잡큐(CAS 시절의 이름), 핸드오프 슬롯 대기(없어진 브로커 상한의 대기)

**DB 별 접속 줄 (per-database dispatch lane)**:
한 브로커에서 한 DB 의 접속만 서버로 넘기는 스레드와 그 대기열이다(#675). DB 의 첫 접속에 생기고 브로커가 끝날 때까지 남는다. 그 DB 서버와의 채널 dial, RESYNC, HANDOFF 응답 대기는 이 줄 안에서만 일어나므로, 서버 하나가 멈춰도 다른 DB 의 접속은 기다리지 않는다. 한 줄이 쥐는 접속(대기열과 입장 대기를 합친 수)의 상한은 `JOB_QUEUE_SIZE` 이고, 넘는 접속은 접속 응답 뒤에 거절된다. develop 은 DB 마다 줄을 두지 않았다. 대신 놀고 있는 CAS 아무것에나 접속을 넘겼으므로, 막힌 DB 가 쥐는 것은 그 DB 에 붙은 CAS 뿐이었다.
_Avoid_: dispatch 스레드(폴드의 옛 구조: 모든 DB 에 하나), 잡큐(브로커 전체의 수신 대기열과 혼동)

**세션 양보 (session yield)**:
브로커를 거쳐 온 세션이 요청 경계에서 유휴일 때, 입장 대기 중인 접속(`KEEP_CONNECTION=AUTO` 세션만)이나 `cubrid broker reset`의 요구(AUTO·ON 세션, ADR 0097)로 드라이버 연결을 닫고 자리를 돌려주는 것이다. 세션은 보관 세션으로 남는다. 양보를 정하는 쪽은 통합 서버다(#672): 자리가 차서 기다리는 접속이 있으면 쉬는 세션 하나가 양보한다. CAS 시절의 CHANGE CLIENT와 같은 자리다. 유휴는 트랜잭션 밖, holdable 커서 없음, XA prepare 아님, method/SP 콜백 자원 없음을 모두 만족하며 다음 요청을 기다리는 상태만을 뜻한다.
_Avoid_: 세션 종료(세션은 남는다), 연결 끊김(오류가 아니다), 유휴 타임아웃(`SESSION_TIMEOUT`과 혼동)

**보관 세션 (kept session)**:
양보나 서버가 안전한 자리에서 닫은 연결(세션 메모리 회수, HA 유휴 종료, 경계 reset)로 연결을 잃었지만 서버 세션과 그 client 컨텍스트(세션 변수, 세션 파라미터, 워크스페이스, 현재 스키마)가 남아 있는 세션이다. 세션 메모리 회수로 보관 세션이 된 세션과 소프트 상한을 넘은 채 양보한 세션은 client 컨텍스트를 버리고 서버 세션만 남는다(#676; 바뀜: 구현 중 Q1 — develop 의 CHANGE CLIENT 는 재개하는 클라이언트에 따뜻한 CAS 를 주었다). 연결, 핸드오프 슬롯, 트랜잭션 인덱스, 스레드는 쥐지 않는다. 서버의 접속 자리(`max_clients`)도 쥐지 않고, 보관 세션의 수에 상한도 없다(develop 과 같다, ADR 0084 결정 1). `session_state_timeout`은 양보 시점부터 세며, 그 안에 재개되지 않으면 세션 제어 데몬이 지운다. 브로커의 KEEP 모드(AUTO·ON)를 가리지 않는다. 드라이버의 close, 소켓 오류, `KILL TRANSACTION`, 트랜잭션 밖 `SESSION_TIMEOUT`으로 끝난 연결의 세션은 보관되지 않고 끝난다(develop 과 같다, ADR 0097).
_Avoid_: detach된 세션(코드 주석의 옛 이름), 좀비 세션, 연결이 끊긴 세션(양보가 아닌 종료는 세션을 지운다)

**세션 메모리 (session memory)**:
폴드 세션이 쥔 메모리 영역의 합이다: 작업영역 heap, 그 세션 파서들의 블록, 문장 캐시, 통신 버퍼(#676). 세션 스레드가 하는 모든 할당이 아니라 이 영역들만 센다. develop 에서 CAS 프로세스 크기가 있던 자리이며, `cubrid broker status` 의 PSIZE 와 브로커 conf 의 `APPL_SERVER_MAX_SIZE`(소프트)·`APPL_SERVER_MAX_SIZE_HARD_LIMIT`(하드)가 이 값을 본다.
_Avoid_: 프로세스 크기, RSS(서버 전체의 수다), 세션 상태 메모리(서버 세션의 세션 변수만 뜻하는 것처럼 들린다)

**세션 메모리 회수 (session memory reclaim)**:
세션 메모리가 소프트 상한을 넘은 세션, 또는 하드 상한에서 문장이 실패한 세션이 develop 의 CAS 재시작 자리(트랜잭션 밖)에서 하는 일이다(#676). 응답 뒤 드라이버 연결을 닫고 보관 세션이 되어 client 절반(핸들, 작업영역, 문장 캐시)을 비운다. 드라이버는 다음 요청에서 다시 접속해 문장을 다시 prepare 한다. 연결을 남기는 회수는 없다(바뀜: 2회차 Q2).
_Avoid_: CAS 재시작(재시작할 프로세스가 없다), 제자리 회수(핸들이 쥔 것을 돌려주지 못해 버린 안)

**서버 메모리 상한 (server memory limit)**:
`cub_server` 프로세스의 VmRSS+VmSwap 에 거는 서버 전체의 상한이다(#676, `max_server_memory_size`, 기본 0 = 없음). 닿으면 DBA 그룹 밖 세션의 새 접속과 새 문장만 거절한다.
_Avoid_: 세션 상한(세션 메모리에 거는 브로커 conf 값), 메모리 예산(PoC 의 이름)

**메모리 예약분 (memory reserve)**:
서버 메모리 상한에 닿은 뒤에도 거절하지 않는 일들 — 커밋·롤백·fetch·핸들 닫기·접속 종료, DBA 그룹 세션, 관리 유틸리티, HA — 이 상한 위에서 쓰는 몫이다(#676). 크기를 정하는 파라미터는 없고, 운영자가 상한을 실제 메모리보다 낮게 잡아 남긴다.
_Avoid_: 예약 자리(DBA 에게만 내주는 접속 자리 — 다른 것이다), 예약 메모리 풀(따로 떼어 둔 할당 영역은 없다)

**연결의 비밀번호 증명 (password proof of a connection)**:
서버가 클라이언트를 등록하기 전에 그 연결이 사용자의 비밀번호를 안다는 것을 확인해 연결에 남기는 한 번짜리 기록이다(CBRD-27445). CS 클라이언트는 일회용 challenge에 답해 얻는다. 폴드 세션은 wire가 없으므로 폴드 경계가 세션 자신의 연결에 기록하고, 비밀번호 검사는 등록 직후 같은 프로세스의 client 절반 로그인이 한다(ADR 0062). CBRD-28136부터 증명은 계정이 DBA 그룹인지도 싣는데, 폴드 경계는 그 표시를 켜서 기록한다 — admin 클라이언트 타입은 서버와 같은 OS 사용자의 로컬 csql로만 세션에 닿고, develop은 이 호스트의 admin 클라이언트를 그룹과 상관없이 받기 때문이다.
_Avoid_: 인증 토큰(다음 등록이나 사용자 전환 한 번에 쓰이고 사라진다), 세션 secret(보관 세션을 가리키는 값이다)

**세션 토큰 (session token)**:
통합 서버가 브로커에게서 넘겨받은 드라이버 연결의 세션에 붙이는 번호다. 드라이버에게는 접속 응답의 CAS pid 자리로 가고, 질의 취소와 상태 조회가 이 값으로 세션을 가리킨다. 브로커의 토큰 표는 토큰과 그 세션을 받아 준 채널로 항목을 가른다. 값은 무작위로 뽑은 1..2^31-1 의 수라서, 한 세션의 토큰으로 다른 세션의 토큰을 알 수 없다(ADR 0084, #673; 그 전에는 세션 스레드의 커널 스레드 id 였다, ADR 0064). 브로커가 넘기는 세션의 토큰은 그 브로커가 뽑는다. 뽑는 값은 자기 토큰 표에 없는 것이다(DB 와 상관없이). 서버는 자기 세션이 이미 가진 값이면(다른 브로커의 세션이나 직접 접속의 세션) 거절하고, 브로커는 다시 뽑는다. 브로커를 거치지 않는 직접 접속(thin csql, 도구)의 토큰은 서버가 자기 세션들에 없는 값으로 뽑는다. 그래서 한 서버 안에서는 토큰이 늘 하나뿐이다. 한 브로커 뒤 두 DB 의 세션이 같은 토큰을 갖는 것은 브로커가 어느 서버의 채널을 포기했다가(응답 시간 초과, 재시작) 다시 받아들인 경우뿐이다. 그때 같은 클라이언트 IP 의 포트 없는 취소는 거절된다.
_Avoid_: CAS pid(프로세스도 스레드도 아니다), 세션 id(서버 세션의 번호다)

**세션의 도메인 리스트 (domain lists of a session)**:
클래스 MOP을 든 도메인(객체 도메인, 그런 원소를 가진 set·MIDXKEY 도메인)을 캐시하는, 세션의 client 컨텍스트가 가진 리스트다. MOP은 그 세션의 워크스페이스를 가리키므로 프로세스 공유 리스트(`tp_Domains`)에는 넣지 않고, 워크스페이스를 해제한 뒤에 리스트를 해제한다. develop의 sub-client 리스트(`tp_Sub_client_domains`)와 같은 코드이고, 세션은 스레드를 옮겨 다니므로 스레드가 아니라 컨텍스트가 가진다.
_Avoid_: 세션 도메인 캐시(프로세스 리스트도 세션이 읽는다), 스레드 로컬 도메인

**서버 재확인 (asking the servers again)**:
브로커가 시작한 뒤나 제어 채널 하나가 죽은 뒤, 다음 슬롯을 주기 전에 이 호스트에서 listen 중인 모든 통합 서버에 채널을 열어 자기 세션 목록을 다시 받는(RESYNC) 것이다. 슬롯 수(`MAX_NUM_APPL_SERVER`)가 모든 DB의 세션을 세게 한다. 응답하지 않는 서버는 다음에 그 DB로 접속이 오거나 채널이 또 죽을 때까지 세지 않는다.
_Avoid_: 재접속(드라이버의 일이다), 전체 re-sync(한 채널의 RESYNC와 구분이 안 된다)

**세션 재개 (session resume)**:
드라이버가 다음 접속에서 보관 세션의 드라이버 세션(서버 키, 세션 id, 세션 secret)을 내고, 그 세션의 연결이 처음 로그인한 사용자로 비밀번호 로그인에 성공해 그 세션을 이어 쓰는 것이다. 보관 세션 하나는 한 연결만 재개한다. CAS statement handle은 넘어오지 않아 드라이버가 다시 prepare한다. 클라이언트가 `login ()`으로 바꾼 사용자는 로그인 뒤에 develop CBRD-27950의 규칙으로 되돌린다: 접속 사용자가 DBA 그룹이거나 대상 사용자에게 비밀번호가 없으면 그 사용자로 이어 가고, 아니면 접속을 -1422로 거절하고 세션은 보관된 채 남는다(ADR 0074).
_Avoid_: 세션 reattach(CS 클라이언트의 세션 id 재사용 — client 컨텍스트가 없다), 재접속(새 세션일 수도 있다)

**세션 스레드 풀 (session thread pool)**:
통합 서버가 세션을 돌릴 OS 스레드를 다시 쓰는 곳이다. 스레드는 접속이 왔는데 쉬는 스레드가 없을 때 만들고, 세션이 끝난 스레드는 이전 세션의 스레드 상태를 지운 뒤 풀에 남아 다음 접속을 맡는다. 풀의 스레드 수는 접속 자리의 수를 넘지 않고, 수를 정하는 설정은 없다. thread entry 는 세션마다 새로 받는다(ADR 0084 결정 1, #672 D7).
_Avoid_: executor 재사용(옛 구현의 이름), 요청 워커 풀(요청 풀 — task 를 도는 다른 풀이다)

**유휴 감시 (idle watch)**:
양보시킬 유휴 세션이 하나도 없을 때 접속 프런트가 슬롯을 쥔 서버들에게 걸어 두는 요청으로, 세션 하나가 유휴가 되면 서버가 힌트를 한 번 보내고 접속 프런트는 양보를 다시 시도한다.
_Avoid_: yield 요구 플래그(옛 구현의 방식), 폴링

**세션 설정 사본 (session config)**:
CAS가 브로커의 공유 메모리에서 읽던 브로커 conf 값(SQL_LOG, LONG_QUERY_TIME, MAX_PREPARED_STMT_COUNT, 로그 경로 등)을 통합 서버의 세션이 자기 것으로 갖고 있는 사본이다. 브로커가 핸드오프마다 공유 메모리를 찍어 실어 보내고, `broker_changer`가 값을 바꾸면 그 브로커의 세션이 있는 모든 서버에 다시 보낸다. 세션은 다음 요청 경계에서 새 사본을 가져간다.
_Avoid_: `cas_*` 서버 파라미터(옛 구현의 방식 — 서버 파라미터는 ACCESS_CONTROL 3개뿐이다), shm stub, 브로커 공유 메모리(서버는 그것을 읽지 않는다)

**세션의 쓰기 금지 카운터 (session's modification counter)**:
통합 서버의 세션이 갖는, client 절반의 쓰기 금지 횟수다(`csc_db ()->disable_modifications`). CAS 프로세스의 클라이언트 라이브러리가 `db_Disable_modifications`로 갖던 것과 같다: 읽기 전용 클라이언트 타입(RO·SO 브로커)이나 `read_only`면 세션 부팅 때 1이 되고, builtin 메서드 호출 동안 올랐다 내린다. `db_` 진입점의 `CHECK_MODIFICATION_*`가 이 값만 읽는다. 서버의 `db_Disable_modifications`(standby·`read_only`)와는 다른 값이고, 그쪽은 트랜잭션의 게이트(`tdes->disable_modifications`)로 심겨 폴드 경계와 실행기가 검사한다(ADR 0063).
_Avoid_: 세션의 read-only 플래그(횟수다 — 메서드 호출이 올리고 내린다), tdes 게이트(서버가 트랜잭션 경계마다 심는 다른 값)

**폴드 경계의 쓰기 검사 (modification check at the fold boundary)**:
세션의 client 절반이 `CHECK_DB_MODIFICATION` 요청에 해당하는 서버 함수로 들어가기 직전에 트랜잭션의 게이트를 묻는 검사다(`modification_is_refused`). CS에서 wire 디스패치(`net_server_request`)가 하던 일이다. 거절하면 -581을 내고 트랜잭션을 롤백하며 연결에 `reset_on_commit`을 남긴다. LOB 외부 저장소 요청(`es_posix_*` 6개, 읽기 포함)도 이 검사를 지난다: client 절반의 `es.c`가 in-process 스텁으로 들어가고, 거절은 CS 스텁처럼 -185에 -581의 문구로 돌아온다.
_Avoid_: 진입점 검사(`CHECK_MODIFICATION_*` — 세션의 쓰기 금지 카운터를 읽는 다른 검사)

**접속 판정 (admission check)**:
통합 서버가 세션을 세울 때 브로커의 클라이언트 타입과 서버의 HA 상태를 한 번 보고 받을지 정하는 것이다. reset 표(`xtran_should_connection_reset`)가 첫 트랜잭션 경계에서 닫을 조합과, replica가 아닌 서버의 replica-only 브로커를 `CAS_ER_FREE_SERVER`로 거절한다. CAS가 호스트 목록을 돌 때의 엄격한 1차 pass 자리다. 이 거절은 헤더 ack 뒤에 가므로 CCI만 다음 altHost로 가고, JDBC까지 보내는 거절은 접속 판정 알림을 받은 브로커가 한다(ADR 0063, ADR 0078).
_Avoid_: 접속 제어(ACL — ACCESS_CONTROL의 IP 검사), 능력 검사(CS 클라이언트의 `NET_CAP_*` 비교)

**접속 판정 알림 (admission notice)**:
통합 서버가 control channel로 브로커에 보내는 `ADMISSION` 메시지다. 지금의 HA 상태에서 접속 판정이 거절하는 브로커 타입(접근 모드 × replica-only)의 비트를 싣고, `HELLO_ACK` 바로 뒤와 HA 상태·복제 지연 표시가 바뀔 때마다 간다. 브로커는 채널마다 마지막 것을 들고 있다(ADR 0078).
_Avoid_: 접속 판정(세션 수립 때 서버가 하는 검사 자체), 세션 설정 사본(브로커 → 서버 방향의 conf)

**ack 자리의 거절 (refusal at the header's ack)**:
브로커가 드라이버의 10바이트 헤더에 ack(0) 대신 `CAS_ER_FREE_SERVER`를 보내는 것이다. 채널이 있는 서버가 모두 자기 타입을 거절하거나 호스트에 listen 중인 서버가 없을 때 한다. JDBC와 CCI가 모두 다음 altHost로 가는 유일한 거절 자리다: ack 뒤에는 JDBC가 어떤 오류에도 접속을 끝낸다(ADR 0078).
_Avoid_: ack 뒤의 거절(connect 응답의 -10017·-677 — CCI만, 또는 아무도 다음 호스트로 가지 않는다)

**HA 유휴 종료 (idle close on an HA state change)**:
통합 서버의 HA 상태(복제 지연 표시와 로그 적용기 상태 포함)가 바뀌어 접속 판정이 어떤 브로커 타입을 거절하게 되면, 서버가 그 타입의 유휴 세션의 드라이버 연결을 닫는 것이다. 설계안이 말한 서버 발신 장애 알림을 대신한다: 와이어에 새 메시지는 없고, 드라이버는 다음 사용 때 연결이 닫힌 것을 보고 altHosts로 다시 접속한다(JDBC는 트랜잭션 밖 요청 전의 `check_cas`, CCI는 트랜잭션 밖 요청의 재전송). 트랜잭션 중인 세션과 연결에 묶인 것이 남은 세션(holdable 결과, KEEP 모드, XA prepare, 스트림)은 닫지 않는다: 트랜잭션이 끝날 때 경계 reset이 닫는다. 브로커를 거치지 않은 세션(thin csql, 얇은 명령어 도구, HA 스레드 묶음)은 대상이 아니다. 서버는 그 브로커가 새 접속 판정 알림을 받았다고 답한 뒤(`ADMISSION_ACK`)에 닫는다: 다시 붙는 드라이버를 브로커가 옛 사본으로 ack하지 않게 하려는 것이다. 채널이 없는 브로커의 세션은 바로 닫는다(ADR 0096).
_Avoid_: 장애 알림·FAN(드라이버가 읽는 메시지가 있다는 뜻으로 읽힘), 경계 reset(트랜잭션 경계에서 닫는 다른 자리), broker reset(운영자 명령)

**취소 수락 (cancel acceptance)**:
통합 서버가 세션을 맞게 가리킨 취소(토큰·클라이언트 포트·세션 id)에 수락으로 답하는 것이다. 수락은 무엇을 멈췄다는 뜻이 아니다: 세션에 실행 중인 요청이나 열린 업로드가 있을 때만 트랜잭션에 인터럽트가 걸리고, 둘 다 없는 유휴 세션은 수락만 한다. 세션을 가리키지 못한 취소만 `CAS_ER_QUERY_CANCEL`(-1019)로 거절한다(ADR 0079, ADR 0075의 "유휴 취소 -1019"를 대체).
_Avoid_: 취소 성공(무엇이 멈췄다는 뜻으로 읽힘), 취소 전달(인터럽트가 걸린 경우만 가리킴)

**열린 업로드의 취소 (cancel of an open upload)**:
업로드 스트림이 열린 세션에 요청 사이에 닿은 취소다. 업로드는 요청 여러 개에 걸친 한 문장이라, 세션이 다음 조각을 기다리는 동안에도 취소를 받는다. 업로드의 다음 `STREAM_SEND_DATA`·`STREAM_END`가 `ER_INTERRUPTED`(-4)로 끝나고 스트림이 닫힌다. `STREAM_ABORT`는 성공하며 취소를 지우고, 업로드가 받지 않는 요청은 취소를 건드리지 않는다. 다운로드만 열린 세션은 유휴 세션과 같다(ADR 0079).
_Avoid_: 늦은 취소(요청이 끝난 뒤 닿아 버려지는 취소)

**경계 reset (reset at a transaction boundary)**:
커밋이나 롤백 때 reset 표가 참이면 그 경계에서 세션의 드라이버 연결을 닫는 것이다. 세션은 보관 세션으로 남는다(develop 의 FN_KEEP_SESS 와 같다, ADR 0097; 바뀜: 그 전 폴드는 세션을 끝냈다). CAS는 드라이버 연결을 둔 채 DB 접속만 다시 맺었다. 드라이버가 다시 접속하면 접속 판정이 맞는 호스트로 보낸다.
_Avoid_: 세션 양보(유휴 세션이 요구를 받아 연결을 닫는 것), 연결 오류

**설정 seq (config seq)**:
브로커가 공유 메모리를 찍을 때마다 1씩 올리는 번호로, 세션 설정 사본마다 붙는다. 브로커가 재시작해도 이전보다 큰 값에서 시작한다. 서버는 브로커별로 가장 큰 seq의 사본을 기억하고, 세션의 사본을 더 큰 seq로만 바꾼다. 브로커가 응답을 포기한 변경이 뒤늦게 처리되어도 나중 값을 덮지 못하게 하는 장치다.
_Avoid_: 설정 버전(conf 값 자체의 버전이 아니다 — 같은 값을 두 번 찍으면 seq는 둘이다), 세대(채널 generation과 혼동)

**로그 인덱스 임대 (log index lease)**:
세션이 SQL 로그·slow 로그·DDL 감사 로그 파일 이름(`<브로커>_<N>`)의 N을 쥐는 방식으로, 호스트의 잠금 파일 `var/cas_log_slots/<브로커>_<N>.lock`에 건 `flock`이다. 가장 작은 빈 N부터 잡고, 로그 파일을 닫은 뒤에 놓는다. 한 브로커의 세션이 여러 서버에 있고 브로커 재시작을 넘겨 살기 때문에 서버 안의 할당기가 아니라 호스트의 잠금이다. 서버가 죽으면 커널이 놓는다.
_Avoid_: 세션 슬롯 id(옛 구현의 서버 내 할당기), CAS 번호(CAS는 없다), 핸드오프 슬롯(접속 수 상한 — 다른 것이다)

**세션 제어 소켓 (session control socket)**:
`DIRECT_HANDOFF` 브로커가 여는 유닉스 소켓(`br_session_<appl shm key>`)으로, `broker_changer`와 `cubrid broker reset`이 여기에 요청하면 브로커가 제어 채널로 서버들에게 세션 설정 사본이나 RESET을 보낸다. 같은 OS 사용자만 쓸 수 있다.
_Avoid_: 제어 채널(브로커와 서버 사이의 연결 — 이 소켓은 관리 명령과 브로커 사이다), admin 소켓

**SQL 로그 대상 조건 (SQL log units)**:
`DIRECT_HANDOFF` 브로커 절의 `SQL_LOG_USER`, `SQL_LOG_CLIENT_IP` 로, 그 브로커의 `SQL_LOG` 모드를 적용할 세션을 DB 사용자와 접속 주소로 고른다. 쉼표로 나눈 목록이고 비어 있으면 모든 세션이다. 둘 다 있으면 둘 다 맞아야 하고, 맞지 않는 세션은 SQL 로그를 쓰지 않는다. 세션 설정 사본에 실려 오고 `broker_changer` 로 바꾼다(ADR 0088).
_Avoid_: 접근 제어(ACCESS_CONTROL — 접속을 받을지의 판정이다), 세션 지정 모드(한 세션만 고르는 변경)

**세션 지정 모드 (a session's own SQL log mode)**:
`broker_changer <브로커> <N> SQL_LOG <모드>` 가 한 세션에 준 `SQL_LOG` 모드다. N 은 그 세션의 SQL 로그 파일 `<브로커>_<N>.sql.log` 의 번호이자 `cubrid broker status` 의 ID 다. 그 세션은 SQL 로그 대상 조건과 브로커의 `SQL_LOG` 대신 이 모드를 쓴다. 브로커의 `SQL_LOG`·`SQL_LOG_USER`·`SQL_LOG_CLIENT_IP` 가 그 뒤에 바뀌거나 브로커가 재시작하면 끝나고, 다른 파라미터의 변경으로는 끝나지 않는다. 접속의 것이라 세션 양보 뒤 재개한 연결에는 없다(ADR 0088).
_Avoid_: 세션 설정 사본(브로커의 conf 전체), CAS 번호 지정(폴드에는 CAS 번호가 없다)

**SQL 로그 seq (sql_log_seq)**:
세션 설정 사본이 싣는 번호로, `SQL_LOG`·`SQL_LOG_USER`·`SQL_LOG_CLIENT_IP` 가 마지막으로 바뀐 뒤(또는 브로커가 시작한 뒤) 브로커가 처음 찍은 사본의 설정 seq 다. 세션 지정 모드는 자기 seq 가 이 값보다 클 때만 선다. "뒤에 온 변경이 이긴다"를 메시지가 도착한 순서가 아니라 브로커가 번호를 매긴 순서로 정하는 장치다.
_Avoid_: 설정 seq(사본마다 하나씩 오르는 번호 — SQL 로그 seq 는 그 가운데 SQL 로그 설정이 바뀐 지점의 값이다)

**플랜 로그 (plan log)**:
`SQL_LOG2` 가 켜진 브로커의 세션이 문장마다 컴파일·실행 줄과, 그 실행에서 컴파일한 문장이면 플랜 전문을 쓰는 파일이다. `<SQL 로그 디렉터리>/query/<브로커>.<N>.<초>.<n>` 에 있다. 접속할 때 열고 끊을 때 닫으며, 바뀐 `SQL_LOG2` 는 트랜잭션 끝에 적용된다. SQL 로그의 `disconnect` 다음 줄이 그 이름이다. SQL 로그 대상 조건은 적용되지 않는다(ADR 0088).
_Avoid_: SQL 로그 2, 쿼리 로그(SQL 로그와 혼동)

**크래시 SQL 기록 (crash SQL record)**:
서버가 `SIGABRT` 나 fault 로 죽을 때 크래시 콜스택 파일(`log/coredump/cub_server_<시각>.coredump`)의 콜스택 앞에 쓰는 절로, 그 순간 드라이버의 문장을 컴파일하거나 실행하던 세션마다 세션 id, 트랜잭션 인덱스, 사용자, 접속 주소, 브로커와 SQL 로그 파일 번호, 문장, 바인드 값을 남긴다. `SQL_LOG` 가 꺼진 세션도 남고, 비밀번호가 든 문장은 남지 않는다(ADR 0088).
_Avoid_: SQL 로그(세션이 평소에 쓰는 파일), 코어 덤프(프로세스 메모리 전체)

**크래시 슬롯 (crash slot)**:
세션 스레드가 크래시 SQL 기록을 위해 쥐는 노드로, 실행 중인 문장과 요청 버퍼의 바인드 인자 자리를 포인터와 길이로 게시하는 곳이다. 노드는 늘기만 하는 목록에 있고 해제되지 않아, 크래시 핸들러가 잠금 없이 목록을 훑는다. 핸들러는 노드만 직접 읽고 가리키는 바이트는 시스템 콜로 복사한다.
_Avoid_: 세션 상태 행(`cubrid broker status` 용 복사본 — mutex 아래에 있어 핸들러가 읽지 못한다), 브로커 슬롯

**크래시 차단 기록 (crash block record)**:
DB 마다 하나 있는, 서버가 죽어도 남는 기록으로, 세션 스레드가 client 절반에서 드라이버의 문장을 처리하다 fault 로 서버를 죽일 때마다 그 문장 한 줄이 쌓인다. 함께 돌던 다른 세션의 문장, 서버 절반·워커·데몬의 fault, 사용자가 보낸 시그널은 줄을 남기지 않는다. 서버는 기동할 때 한 번 읽어 자기 빌드의 줄만 세고, 운영자가 줄을 지우고 재시작하면 그 문장이 풀린다. 노드마다 따로이고 HA 로 복제되지 않는다(#678).
_Avoid_: 크래시 SQL 기록(크래시 콜스택 파일 속 실행 중 문장 전부 — 차단과 무관), 블랙리스트

**차단 문장 (blocked statement)**:
크래시 차단 기록에 자기 빌드의 줄이 두 개 있는 문장으로, 그 서버는 이 문장을 컴파일하지 않고 입구에서 오류로 돌려준다. 같은 문장은 컴파일한 문장의 바이트가 같은 것이고 바인드 값은 보지 않는다(`execute_batch` 는 묶음 전체). develop 에서 같은 결함은 CAS 하나만 죽였다(#678).
_Avoid_: 금지 SQL, 정규화된 같은 문장(공백·대소문자가 다르면 다른 문장이다)

**세션 상태 행 (session status row)**:
DIRECT_HANDOFF 브로커의 `cubrid broker status`가 세션마다 찍는 한 줄의 원천으로, 세션이 자기 registry 항목에 mutex 아래에서 게시한 복사본이다. 통계는 로그인 직후와 요청이 끝날 때마다 통째로 복사되고, 상태(BUSY / CLIENT_WAIT / CLOSE_WAIT)·요청 시작 시각·실행 중인 문장은 요청이 실행을 시작할 때 게시된다. develop에서 CAS가 브로커 공유 메모리에 두던 CAS별 줄이 있던 자리다. 출력의 ID는 그 세션의 SQL 로그 파일 번호 N이고 `broker_changer`가 받는 번호와 같다(ADR 0061 결정 5).
_Avoid_: `SHOW SESSION STATUS`(폴드가 한때 두었다가 없앤 문장), 실시간 통계(통계는 요청 경계 기준이다), as_info 슬롯(세션 스레드만 읽고 쓴다)

**핸드셰이크 예산 (handshake budget)**:
SSL 드라이버가 접속 응답을 받은 뒤 서버의 ServerHello를 기다려 주는 시간. JDBC는 1초(`BrokerHandler.TIMEOUT_UNIT`), CCI는 블로킹 `SSL_connect`라 상한이 없다. 접속 응답은 이 예산이 시작되기 전에 서버가 fd를 쥐고 있어야 한다는 제약을 낳는다.
_Avoid_: connectTimeout(접속 응답까지의 예산 — 다른 타이머다), 로그인 타임아웃

**DB 이름 알림 (database name before TLS)**:
SSL 드라이버가 TLS 를 시작하기 전에 평문으로 브로커에 접속할 DB 이름을 알리는 절차다(#674, ADR 0084 I7). 드라이버는 헤더 function flag 에 `BROKER_SSL_DBNAME_BEFORE_TLS`(0x08)를 세운다. 브로커가 65536 으로 답하면 32바이트 이름을 보내고, 브로커는 그 이름의 서버로 넘긴 뒤 서버가 연결을 쥐면 접속 응답을 보낸다. 그 DB 의 서버가 없으면 65537 뒤에 평문 연결 오류(-677)가 온다. develop 브로커는 비트를 무시하고 바로 접속 응답을 주므로, 알리는 드라이버도 develop 에 그대로 붙는다.
_Avoid_: SNI(TLS 의 서버 이름 칸 — 드라이버가 호스트 이름으로 쓴다), 첫 메시지(어느 메시지인지 말하지 않음)

**SSL 기본 DB (SSL default database)**:
DB 이름 알림을 하지 않는 드라이버의 SSL 접속이 가는 DB 로, 브로커 절의 `DIRECT_HANDOFF_SSL_DB` 다. 비어 있어도 브로커는 기동하고, 그런 접속은 접속 응답 자리에서 -10103 을 받는다. 알리지 않는 드라이버(옛 드라이버)는 지원 대상이 아니므로 이 둘 밖의 처리는 없다(사용자 2026-12-14).
_Avoid_: SSL 전용 DB(알리는 드라이버는 어느 DB 로든 간다)

**concurrency slot (동시 실행 슬롯)**:
요청 풀의 코어마다 있는 실행 허가다. 서버 요청 하나는 슬롯 하나를 쥐고 돌며, 코어의 슬롯 수의 합이 `max_request_concurrency`다(CBRD-26662). 락을 50 ms 넘게 기다리는 스레드의 슬롯은 슬롯 데몬이 가져가 다른 요청에 주고, 락을 받은 스레드는 슬롯을 되찾은 뒤에 이어 간다. 요청 워커의 task와 폴드 세션 스레드의 서버 요청(가장 바깥 `enter_server ()`부터 `exit_server ()`까지)이 같은 슬롯을 나눠 쓴다(ADR 0087).
_Avoid_: 핸드오프 슬롯(브로커의 접속 수 상한 — 다른 것이다), 워커 스레드 수(`max_request_worker` — 스레드의 수이지 실행 허가의 수가 아니다)

**요청 대기 (request wait)**:
폴드 세션 스레드가 서버 요청을 시작하려는데 빈 concurrency slot이 없어 슬롯 풀에서 기다리는 것이다. 요청 워커 쪽의 task 큐 대기와 같은 자리이고, 풀은 이 대기를 큐에 든 일로 보아 오래 이어지면 슬롯을 임시로 늘린다. 락 대기 뒤 슬롯을 되찾으려는 스레드가 먼저 슬롯을 받는다. 놓인 슬롯은 4 ms 넘게 기다린 요청에게만 바로 건네지고, 그보다 짧게 기다린 요청은 깨어나서 그 사이 들어온 요청과 슬롯을 다툰 뒤 못 얻으면 제 순서로 다시 기다린다.
_Avoid_: 입장 대기(브로커 접속 프런트의 핸드오프 대기 — 접속 시점의 것이다), 락 대기

**예약 자리 (DBA reserve)**:
일반 자리(`max_clients`)가 모두 찼을 때 DBA 그룹 구성원의 접속에만 내주는 서버의 접속 자리다(`reserved_dba_clients`, 기본 3, ADR 0084). 폴드 서버는 사용자를 알기 전, 접속을 넘겨받을 때 자리를 잡으므로, 일반 자리가 가득하면 접속을 예약 자리에 임시로 받고 로그인에서 가른다: DBA 그룹이면 그대로 두고, 아니면 그 사이 난 일반 자리로 옮기거나 -669로 끊는다. 예약 자리의 DBA 세션은 관리 유틸리티 자리처럼 일반 자리가 나면 그리로 옮긴다. 그래서 비-DBA 세션은 정확히 `max_clients`까지 들어오고, 예약 자리는 DBA만 쓴다.
_Avoid_: 관리 유틸리티 자리(관리 client type의 `max_clients` 밖 1자리 — 다른 것이다), HA 자리, 핸드오프 슬롯(브로커의 접속 수 상한)

**지연 깨우기 (deferred wake)**:
트랜잭션이 undo(savepoint 롤백, 실패한 문장)로 행을 풀었을 때, 그 트랜잭션의 self-lock을 기다리던 다른 writer를 바로 깨우지 않고 그 트랜잭션이 다음에 행을 쓰는 요청의 끝까지 미루는 것이다(CBRD-27654). 깨우기는 그 요청의 끝, 트랜잭션의 끝, 데드락 탐지 중 먼저 오는 자리에서 나간다. 폴드 세션에서는 가장 바깥 서버 요청의 끝과 중첩 요청의 끝이 그 "요청의 끝"이다(ADR 0089).
_Avoid_: 락 해제(깨어난 대기자는 다시 읽을 뿐 락을 받은 것이 아니다), 데드락 해소

**중첩 요청 (nested request)**:
폴드 세션 스레드가 서버 요청을 도는 중에 메서드·PL 콜백이 같은 스레드에서 다시 `enter_server ()`로 들어온 요청이다. develop에서는 다른 워커 스레드가 도는 별도 요청이므로, 폴드에서도 요청 수 통계·리소스 트래커·락 요청 상태(지연 깨우기의 epoch, 락 대기 누적 시간)를 요청마다 따로 갖는다. 고정된 페이지, private heap, concurrency slot, 스레드 상태는 가장 바깥 요청의 것이다.
_Avoid_: 중첩 트랜잭션, 재귀 호출(SP가 SP를 부르는 깊이 — 다른 것이다)

**요청 실행 스레드 (thread that runs a client's request)**:
클라이언트의 서버 요청을 지금 돌고 있는 스레드다: 요청 워커이거나, in-process 요청 안에 있는 폴드 세션 스레드다(`thread_runs_client_request ()`, ADR 0090). develop이 "요청 워커인가"로 가르던 자리(인터럽트의 PL 세션 갈래, 세션 만료 오류, 트랜잭션의 실행 스레드 수)가 묻는 것이 이것이다. 요청 사이에서 드라이버의 소켓을 읽는 세션 스레드, 연결 워커, 코디네이터는 아니다.
_Avoid_: 세션 스레드(요청 사이에도 세션 스레드다), `TT_SERVER` 스레드(연결 워커와 코디네이터도 그 타입이다), 워커(요청 풀의 스레드만 가리킨다)

**문장 실패 표시 (statement failure mark)**:
문장의 서버 요청이 인터럽트, lock timeout 또는 deadlock으로 돌아왔다는 표시다(CBRD-27549). 클라이언트가 그 오류를 지워도 문장은 그 오류로 실패하고, 표시된 문장이 보내는 요청은 정리 요청(abort, query end, 세션 끝 등 20개)을 빼고 거절된다. 표시는 요청이 돌아올 때 남은 오류로만 생긴다. 폴드 세션에서는 가장 바깥 `exit_server ()`가 그 자리라서, 서버가 스스로 무시한 lock timeout(click counter)은 표시되지 않는다. 거절은 요청이 서버에 들어가기 전에 일어난다. 문장 범위는 CAS 요청, csql의 문장, PL 콜백 문장이 연다. 관리 유틸리티는 열지 않는다(ADR 0098).
_Avoid_: 롤백 필요(-1418 — 표시된 문장의 변경이 서버에 닿아 되돌릴 수 없을 때 트랜잭션이 받는 상태), 문장 롤백(표시는 되돌리는 동작이 아니다)

### 스킬 공통 용어 (ADR 0033, 2026-10-28) — 각 스킬 SKILL.md `Terms` 절의 원본

**게이트 (gate)**:
변경을 push·머지하기 전에 통과해야 하는 검증으로, optdebug 설치본의 CTP sql+medium(+대상 집합)과 같은 빌드 타입의 기준 실행(baseline) 비교다. shell 은 upstream CI 의 몫이다.
_Avoid_: 검증(범위가 넓음), 스모크(최종 검토의 첫 확인 — 게이트 증거가 아님)

**최종 검토 (final check)**:
결과를 밖으로 내보내기(PR의 첫 푸시와 그 뒤의 푸시, 리뷰, CI 조치, 이슈 등록) 직전에 컴파일, 빌드, DB 실행, 테스트를 몰아서 하는 하나의 단계. 게이트는 이 단계 안에 있다. 통과할 때까지 고치고 다시 돌리며, 그 전에는 아무것도 돌리지 않는다(ADR 0111).
_Avoid_: 최종 테스트(테스트만이 아님), 중간 검증

**사고실험 (thought experiment)**:
구체적인 사례 하나(행이 든 표, 스레드 순서, 메모리 상태)를 코드 줄을 따라가며 결과를 이끌어 내고, 그 결과가 기대는 전제를 적는 일. 실행 증거가 아니다.
_Avoid_: 검증, 확인(돌려 본 것에만 쓴다), 코드 리뷰

**전제 (assumption)**:
사고실험의 결과가 기대고 있으면서 틀릴 수 있는 한 문장. 무엇이면 틀린 것인지와 확인 방법을 함께 적는다. 코드 줄로 증명한 사실은 전제가 아니다.
_Avoid_: 가정(TLA+의 환경 가정·공정성 가정과 혼동), 추측

**빌드 타입 (build type)**:
`optdebug`(assert 켜짐, gha-ci 의 "debug" 슬롯)와 `release`(assert 제거)의 둘. 실패 수·코어 수는 반드시 빌드 타입과 함께 적고, 서로 다른 타입끼리는 비교하지 않는다.
_Avoid_: debug(plain debug 프리셋은 폐기됨), 모드

**지문 (fingerprint)**:
`sha256sum lib/libcubrid.so.11.5`(SA 는 `libcubridsa.so` 포함)로 두 빌드를 구별하는 값. `bin/cub_server`(런처)와 버전 문자열(커밋하지 않은 변경을 보이지 않음)은 지문이 아니다.
_Avoid_: cub_server 해시, cubrid_rel

**엔진·TC 어긋남 (skew)**:
엔진 커밋과 TC ref 가 서로 다른 develop 시점과 짝지어진 상태. 변경과 무관한 케이스가 실패하며, 브랜치와 develop 기준선이 같이 실패해도 `git log <base>..origin/develop` 에 짝 엔진 PR 이 없음을 확인하기 전까지는 "develop 공통"이 아니다.
_Avoid_: 환경 문제, develop 공통

**거짓 NOK (false NOK)**:
러너 환경이나 `just build` 설치본(SUPPORT_XA 없음, CUBRID Manager 없음, 이미지의 CTP 리비전)이 develop 과 브랜치에서 똑같이 만드는 NOK. 변경의 결함이 아니다.
_Avoid_: 플레이크(flake — CI 에서 무관한 PR 들에도 간헐 실패하는 케이스)

**플레이크 (flake)**:
무관한 PR 이나 develop dispatch 에서도 실패하는 CI 케이스. `/run rerun <run id>` 로 다시 돌리며 리뷰 지적이 아니다. 한 head 에서만 2/2 실패하면 플레이크가 아니라 신호다.
_Avoid_: 거짓 NOK

**상시 실패 케이스 (always-failing case)**:
엔진 develop 과 TC develop 의 조합에서도 매번 실패하는 CI 케이스. 어느 PR 의 변경과도 무관하며, 머지하려는 PR 의 봇 브랜치에서 임시로 제외할 수 있다.
_Avoid_: 거짓 NOK(러너 환경·설치본이 만드는 NOK), 플레이크(간헐 실패), always-false

**동기화 불일치 (sync mismatch)**:
합친 run 이 시험한 엔진(head + E)과 TC(`tc/pr-N` + E 의 TC pin 표 줄)의 짝이 맞지 않아서 나는 CI 실패. 봇이 TC PR 을 엔진 PR 뒤에 머지하게 된 뒤로는, `tc/pr-*` 가 아닌 TC PR(QA·fork)이 그 엔진 변경보다 먼저 TC develop 에 들어가 `tc/pr-N` 이 그것을 품은 경우로 좁아졌다(ADR 0093).
_Avoid_: sync 실패(PR 동기화 스크립트의 실패와 혼동), 플레이크

**임시 제외 (temporary exclusion)**:
엔진 탓이 아닌 실패 케이스를 PR 동기화 뒤의 봇 브랜치에서 지우는 커밋을 올려 CI 를 통과시키고, 엔진 머지 전에 그 커밋을 revert 하는 것. 봇의 squash 머지는 봇 브랜치를 그대로 TC develop 에 옮기므로, revert 를 빠뜨리면 그 케이스가 TC develop 에서 지워진다. 제외한 케이스와 이유는 엔진 PR 에 남긴다.
_Avoid_: skip, exclude list(CTP 의 `EXCLUDE` 파일과 혼동)

**정지된 샤드 (stopped shard)**:
hang 또는 crash-loop 감시자가 끝낸 샤드. 그 판정은 `failed.list` 와 콘솔에 없고 `feedback.log` 에만 있다.

**판별 행 (discriminating row)**:
주장한 메커니즘이 참일 때만 매치되는 탐침 데이터의 행. develop 동작을 말하기 전에 이 행을 넣은 탐침을 develop 빌드에서 돌린다.
_Avoid_: 예시 행

**구동 행 (driver row)**:
`/*+ ordered use_nl */` 의 한 행짜리 외부 테이블로, 내부 테이블의 모든 방출을 루트 행 하나 안에 두어 행마다 dptr 를 초기화하지 않는 결함을 드러낸다.

**음성 대조 (negative control)**:
케이스가 실패할 수 있음을 보이는 고의 실패 변형(기대값 +1 등). shell TC 의 `.result` 줄 수가 `write_ok`/`write_nok` 호출 수와 같은지도 함께 센다.
_Avoid_: 양성 대조(실행 경로를 증명하는 검사)

**아카이브 빌드 (archive build)**:
gha-ci 가 `http://192.168.1.48:30080/builds/develop/<sha>/{debug,release}/CUBRID.tar.gz` 에 남기는 develop 빌드. 창은 약 한 달이라 `curl -sfI` 로 먼저 확인하고, RPATH 가 `/home/CUBRID/lib` 라 `LD_LIBRARY_PATH` 로 띄운다.
_Avoid_: CI 빌드(PR 빌드 `builds/pr/<sha>` 와 혼동)

**릴리스 라인 설치본 (release-line install)**:
ftp.cubrid.org 의 공식 릴리스를 `~/release/CUBRID-<stamp>` 에 푼 것. "어느 버전부터" 를 답할 때 쓰며 conf 는 포트만 바꾼다.

**네임스페이스 잡 (namespace job)**:
`tools/fast-gate/fast-sa.sh` / `fast-cs-*.sh` 가 `unshare -Urmipnf` 아래 휘발성 overlay 로 설치본과 새 DB 를 덮어 띄우는 탐침 실행. fsync 없음, 포트·shm 사유, 설치본에 아무것도 쓰지 않음, 안에서는 사용자가 `root`.
_Avoid_: fast-sa(스크립트 이름), 컨테이너(podman 의 CTP 샤드와 혼동)

**봇 브랜치 (bot branch)**:
엔진 PR N 이 열릴 때 app/cubrid-tc-sync-bot 이 두 TC 저장소에 만드는 `tc/pr-N`. 봇의 "chore: Initialize" 커밋이 올라온 뒤에만 push 한다. 지우거나 이름을 바꾸지 않는다: 엔진 PR 이 머지되면 봇이 이 브랜치의 TC PR 을 squash 머지하고 브랜치를 지운다. TC 변경을 빼려면 revert 커밋을 push 한다(ADR 0093).
_Avoid_: TC 브랜치

**합친 run (merged run)**:
gha-ci `/run` 이 시작할 때 잡은 base 끝 commit E 를 엔진 PR head 에, E 의 TC pin 표 줄 TC commit 을 `tc/pr-N` 에 runner 안에서 합쳐 시험한 run. 체크 설명에 `merged develop <E>` 가 붙고, 합치다 충돌하면 빌드 없이 멈춘다. `/run rerun` 은 원래 run 의 E·TC pin·CTP 를 그대로 쓰고 PR 쪽만 지금 끝을 쓴다(ADR 0093).
_Avoid_: head run(`/run <suite> head`, 합치지 않고 브랜치 그대로 시험한 run)

**TC pin 표 (TC pin table)**:
엔진 develop commit 마다 그 commit 을 시험할 TC commit 을 적은 표. pin workflow 가 `tc-pin` 브랜치의 `develop/<VERSION>.tsv` 에 쓰고 CTP 와 gha-ci 가 읽는다. 봇이 TC PR 을 머지하지 못하면 그 엔진 commit 부터 줄이 멈춘다.
_Avoid_: TC 고정(브랜치 pin 과 혼동)

**TC 룰북 (TC rulebook)**:
QA 가 cubrid-agent 에 정본을 두고 TC 저장소에 배포한 TC 작성 규칙. cubrid-testcases 에는 sql·medium 룰북(`AGENTS.md`, `sql/AGENTS.md`, `medium/AGENTS.md`, `<category>/rules/{test-perspectives,writing-rules}.md`), private-ex 에는 shell 룰북(`AGENTS.md`, `shell/AGENTS.md`, `shell/rules/…`)이 있다. TC 를 쓰거나 고치거나 리뷰할 때의 기준이며, cubrid-tc-author 의 규칙 파일은 룰북에 없는 CUBRID 내부 판정법과 룰북과 다르게 하기로 정한 점만 담는다.
_Avoid_: sql-rules·shell-rules(우리 스킬의 차이 파일), QA 스킬(cubrid-agent 의 `skills/` 는 별개)

### CTP 실행 도구 (컨테이너 격리 러너)

**설치본 (install)**:
`just build`가 만든 실행 가능한 CUBRID 디렉토리(`~/<mode>/CUBRID-<ver>`)다. 러너는 항상 설치본을 컨테이너에 마운트하며, 빌드 트리나 소스 체크아웃을 가리키지 않는다.
_Avoid_: 빌드(build — 빌드 트리·행위와 혼동), `--build` 옵션 이름을 개념명으로 쓰기

**시나리오 부분집합 (scenario subset)**:
사용자가 지정한 테스트케이스 하위트리들의 집합으로, "부분 실행"의 입력이다. 스위트(sql·medium·shell·ha_shell)마다 트리 루트가 다르며 한 실행의 부분집합은 한 루트 아래에 있어야 한다.
_Avoid_: 버킷(bucket — shell 카테고리 디렉토리 `_22_ha`처럼 트리의 한 계층을 가리킬 때만 쓴다), 케이스 리스트

**샤드 (shard)**:
오케스트레이터가 전체 스위트를 시간 균형으로 나눈 실행 단위로, 컨테이너 한 개와 1:1이다. 부분 실행은 샤드 1개짜리 실행이다.
_Avoid_: 노드(CircleCI 용어), 버킷, bulk(분할 입력 단위 — 샤드는 그 출력)

**순서 의존 실패**:
같은 샤드에서 앞서 돈 케이스가 정리하지 않은 상태(테이블, 세션 변수, 대기 중인 trace plan, 파라미터) 때문에 뒤 케이스가 실패하는 것이다. 순서가 같으면 항상 재현되고 그 디렉터리만 돌리면 통과하며, 고칠 곳은 실패한 케이스가 아니라 상태를 남긴 케이스다.
_Avoid_: flaky(순서가 정해지면 결정적이다), develop 공통 실패

**캠페인 conf (campaign conf)**:
이 리포 루트의 `cubrid.conf`로, 호스트 설치본 conf의 유일한 원본이다. 호스트 `$CUBRID/conf/cubrid.conf`는 캠페인 conf와 포트 클레임의 파생물이며 직접 편집 대상이 아니다. 컨테이너 안 실행은 CTP가 자기 conf 섹션으로 덮으므로 캠페인 conf와 무관하다.
_Avoid_: 설치된 conf(파생물)를 원본처럼 부르기, 테스트 conf(CTP의 `[sql/cubrid.conf]` 섹션과 혼동)

**출처 (provenance)**:
한 CTP 실행이 정확히 무엇을 검증했는지를 사후에 판별하게 하는 기록 — 설치본, 러너 이미지, CTP 리비전, 테스트케이스 리포별 ref와 커밋. 실행 요약 첫머리와 실행 디렉토리에 항상 남긴다.
_Avoid_: 로그(실행 과정 기록과 혼동), 메타데이터

**CAS 통합 JIRA**:
CAS 통합의 목적·영향·종합 평가·제품화 판단을 정리하는 상위 이슈와, 기존 GitHub 티켓의 결정·구현·측정 근거를 기록하는 하위 이슈로 구성된다. 완료된 작업은 기존 결과를 기록하며, 기록을 분리하기 위해 재구현·재측정하지 않는다.
_Avoid_: 별도 결함 PR 시리즈, 기록 분리를 위한 재검증 작업

**CAS 통합 PoC 검토**:
CAS와 서버를 통합했을 때의 사양·운영 영향을 정리하고, 추가 최적화 후보를 실험적으로 구현·측정하여 제품화 판단의 근거를 확보하는 작업이다. OLTP 성능 개선과 CAS별 중복 자원의 공유를 통한 메모리 감소를 핵심 목적으로 삼으며, 근거와 후속 과제가 정리되면 도입 보류도 완료로 인정한다. develop 반영은 완료 조건에 포함하지 않는다.
_Avoid_: 제품 반영 완료, 성능 개선 보장

**CAS 통합 성능 선측정**:
통합 후 최적화 후보를 제품 수준의 제약·오류 처리를 모두 갖추기 전에 구현하여 성능 효과를 먼저 확인하는 PoC 단계다. 측정 효과와 적용 조건을 근거로 제품화 여부를 판단하며, 제품화에 필요한 안정성 확보는 후속 단계에서 수행한다.
_Avoid_: 제품화 완료, 가능성 조사만 수행

**CAS 종속 운영 표면**:
CAS 프로세스나 CAS 풀 슬롯을 직접 식별·제어하는 명령, 상태 출력, 로그 파일 식별 규약을 뜻한다. SQL 실행·설정·진단이라는 사용자 기능 자체와 구분한다.
_Avoid_: 운영 기능 전체, 드라이버 wire protocol

**CAS 통합 클라이언트 종류**:
접속자가 사용하는 프로토콜 계열을 구분하는 이름으로 csql·JDBC·ODBC·CCI 등을 뜻한다. 실제 애플리케이션 이름과는 다르며, CCI로 자신을 알리는 래퍼도 CCI에 속한다.
_Avoid_: 애플리케이션명, CAS 프로세스명

**세션별 상세 계측**:
선택한 접속의 요청 종류별 횟수·송수신량·서버 처리시간을 수집하는 진단 기능이다. 서버 처리시간은 클라이언트가 관측하는 왕복시간과 구분한다.
_Avoid_: 서버 전체 statdump, 클라이언트 RTT

### XASL 과 값의 타입 (도메인 계획 해체 그릴링, 2026-10-16)

**도메인 (domain)** — 코드 이름 `TP_DOMAIN`(`DB_DOMAIN` 은 같은 구조체의 typedef):
타입과 그 매개변수(precision·scale·codeset·collation·collation 처리 표시·ENUM 원소·집합 원소 도메인)를 묶은 전역 표의 한 항목. 프로세스마다 한 벌의 캐시에 한 번만 등록되어 모든 질의가 공유하고, 등록된 뒤에는 바뀌지 않으며, 포인터가 같으면 도메인이 같다. XASL 노드는 자기 값의 도메인을 이것으로 가리킨다.
_Avoid_: "DB 도메인"·db domain 을 값 헤더의 뜻으로 쓰는 것(코드의 `DB_DOMAIN` 은 이 구조체다), 도메인이 값이나 행마다 바뀐다는 서술

**값 헤더 (value header)** — 코드 이름 `DB_VALUE.domain`(`DB_DOMAIN_INFO`):
값 컨테이너(`DB_VALUE`) 안에서 그 값이 스스로 지닌 타입·NULL 여부·precision·scale·길이(문자·비트의 precision)·collation. 값마다, 행마다 다르다. 실제 바이트 수는 헤더가 아니라 값 본문에 있다. 도메인 캐시를 가리키지 않는다 — 값의 도메인이 필요하면 헤더로 캐시에서 찾는다.
_Avoid_: DB 도메인·db domain(코드의 `DB_DOMAIN` 과 혼동), 헤더를 도메인 캐시 항목처럼 서술

### 도메인·collation 사전 확정 (지도: xmilex-git/workspace#312, 옛 말과 새 말의 대응: #374) — 옛 말

**2026-10-16 부터 이 절의 용어는 옛 말이다.** CBRD-27583 (ADR 0028) 이 PR 8022 의 도메인 계획·실행 전 도메인 확정·확정 도메인 표·실행 도메인·실행 임시값 층을 없앤다. 새 말: 타입은 컴파일이 정하고 그 결정은 비교 항·연산자 노드·집계/분석 노드·키 원소에 실린다("결정 필드"); 플랜은 바인드 타입 서명마다 하나다; 바인드 값은 develop 처럼 클라이언트가 보내기 전에 기대 도메인으로 바꾸고, 한 호스트 변수가 두 도메인을 요구하면 "파생 자리" 를 더 보낸다. 서버는 실행 전에 아무것도 바꾸지 않는다. 아래 항목은 PR 8022 코드와 #312 기록을 읽을 때만 쓴다.

현재 구현의 필드·값 흐름·소유권·PX 복사 설명: [PR #8022 도메인 상태 필드 가이드](docs/research/pr8022-domain-state-guide.md) (`c997c02d5`, 2026-09-30).

**공통 타입 (common type)**:
서로 다른 타입의 피연산자가 만났을 때 현행 타입 규칙(문자×숫자 → DOUBLE, 정수×NUMERIC → NUMERIC, 날짜±숫자 → 날짜 …)이 정하는 결과 타입이다. 이 캠페인은 타입 규칙을 바꾸지 않는다(D-317-03·23). "애매한 자리에 DOUBLE/VARCHAR 를 강제한다" 는 초기 안은 실행 전 도메인 확정으로 대체됐다(D-317-02).
_Avoid_: 승격(promotion) 규칙과 혼용, DOUBLE/VARCHAR 폴백이 아직 있다는 서술, 격자·G-row grid(옛 이름 — 타입 규칙)

**도메인 확정 (domain resolve)**:
가변 도메인의 도메인(과 collation)을 정하는 행위다. 언제 하느냐로 구분한다: 이 지도의 실행 전 도메인 확정(실행당 한 번, 행 전)과 develop 의 행 시점 확정·첫 값 도메인 확정(제거 대상)(D-374-16).
_Superseded (2026-10-20)_: CBRD-27583(ADR 0028 D-93~D-95)부터 실행 전·실행당 1회 도메인 확정 단계와 확정 도메인 표는 없다. 타입 결정은 컴파일(XASL 생성)이 XASL에 싣고 역직렬화가 포인터만 두며, 남는 실행 중 결정은 데이터가 타입을 지니는 값(컬렉션 원소·JSON 스칼라)뿐이다.
_Avoid_: 결정·계획된(decided·planned — 확정으로 통일, D-374-10), 시점 없이 "도메인 확정" 만 써서 develop 기법과 섞는 것

**고정 도메인 (fixed domain)**:
값 없이 컴파일(과 로드)이 정할 수 있는 도메인 — 타입과 collation 이 모두 정해져 있다. 도메인 계획 항목에 그 답이 그대로 실린다(D-374-17).
_Avoid_: 컴파일 확정 도메인(옛 표현), 도메인 계획 전체를 FIXED 라 부르는 것(가변 도메인 자리도 담는다)

**가변 도메인 (variable domain)**:
값이 있어야 정해지는 도메인 — 타입이 `DB_TYPE_VARIABLE` 이거나, 타입은 고정이고 collation 을 값이 정하는 것(LEAVE·ENFORCE)이다. 실행 전 도메인 확정이 실행마다 정한다(D-374-17).
_Avoid_: 열린 도메인·open domain(옛 이름), 미확정 도메인(확정 전의 상태를 말할 때만 쓴다)

**도메인 계획 (domain plan)**:
"어떤 regu_var 를 어떤 domain/collation 으로 변환하는가" 의 표. 컴파일(클라이언트 파서 → XASL 생성)이 기존 도메인 필드로 XASL 에 싣고, 로드 도출이 노드마다 도메인 계획 항목으로 펼친다 — 항목마다 고정 도메인의 답이나 가변 도메인의 확정 도메인 표 번호가 들어 있다. 산술 항목은 피연산자 변환과 함께 연산자가 만드는 값(종류·타입)까지 싣고, 로드 도출은 그것을 생산자 연결이 끝난 뒤 한 번만 정한다(파생 소비자는 생산자의 도메인으로 읽힌다). 실행은 이 계획을 읽기만 하고 새로 확정하지 않는다 — 행은 값의 타입으로 규칙을 읽지 않는다.
_Avoid_: 변환 계획·conversion plan(옛 이름), 맨 "plan"(쿼리 플랜과 혼동 — 늘 도메인 계획, D-374-11), 기대 도메인(POS 하나의 추론 결과)과 혼용, 플랜 캐시 키, 스트림에 팩되는 별도 섹션으로 서술, 재계획(로드 안에서 한 번 정하는 것을 두 번 정하는 것처럼 부르는 것), 실행기가 값의 타입으로 연산자를 고르는 서술

**실행 전 도메인 확정 (resolve domains)** — 코드 이름 `qexec_resolve_domains`:
실행마다 한 번, 값 배열을 만든 직후·mainblock 에 들어가기 전에 가변 도메인을 전부 확정하는 단계다. 가변 POS 의 도메인과 collation 을 바인드 도메인으로 정하고, 그 위의 늦은 바인딩 노드·확정 비교·원소·인덱스 키·파생 소비자를 실행당 1회 확정한 뒤 확정 도메인 표를 봉인한다. 집계·분석 함수의 누산 도메인(합의 도메인, 첫 값과 각 값의 변환기, 끝의 나눗셈)도 셋업이 실행당 1회 적고 파티션은 읽기만 한다. POS 값 자체를 도메인 계획의 도메인으로 바꾸지 않는다 — 기대 도메인이 있는 자리의 값은 클라이언트가 이미 캐스트했고(D-335-08), 이 단계가 만드는 변환 값은 비교의 상수 쪽·상수식처럼 계획이 실행당 1회로 둔 사본뿐이다(행의 변환은 확정 변환기가 한다). collation 축의 마지막 확정 지점이기도 하다 — 이 뒤에 값을 보고 collation 을 정하는 코드는 없다. 결과는 XASL_STATE 에만 두고 도메인 계획은 불변이다. 확정 지점은 컴파일(로드 포함)과 이 단계 두 곳뿐이며 PX 워커는 깊은 복사를 상속만 한다. mainblock 안에서는 확정도 표 쓰기도 없다(D-323-08, D-318-08 대체).
_Superseded (2026-10-20)_: CBRD-27583(ADR 0028 D-93~D-95)부터 실행 전·실행당 1회 도메인 확정 단계와 확정 도메인 표는 없다. 타입 결정은 컴파일(XASL 생성)이 XASL에 싣고 역직렬화가 포인터만 두며, 남는 실행 중 결정은 데이터가 타입을 지니는 값(컬렉션 원소·JSON 스칼라)뿐이다.
_Avoid_: 서버 게이트·실행 게이트·게이트·G1(옛 이름, D-374-07), G1 step N·7b(단계는 함수 이름으로 부른다), 블록 게이트·G2(폐기), execute 직전 잔여 확정(이전 캠페인 용어), 세 번째 확정 지점(PX 워커), 도메인 계획 안의 DB_VALUE 를 바꾸는 제자리 coerce, 스캔 open 마다 도메인을 정하는 것, 파티션 초기화에서 변환·누산 도메인을 정하는 것

**가변 POS (variable POS)**:
타입이나 collation 을 바인드 값이 정하는 호스트 변수·auto-param 자리(`TYPE_POS_VALUE` 이고 도메인이 가변 도메인) — 형제가 전부 POS 인 자리, 집계·분석 인자, ENUM 산술, 값 요구 함수 인자, 형제 없는 세션변수 읽기, 그리고 숫자 컬럼과 비교하는 `?`(`int_col = ?`, `id IN (?, ?)`, `bigint_col = ?` — develop 파서가 기대 도메인을 주지 않아 클라이언트가 캐스트하지 않고, 값의 타입이 답을 정한다: `id IN (?, ?)` 에 1, 2.5 를 주면 1 행, #372 탐침). 실행 전 도메인 확정이 실행당 1회 값 타입으로 확정한다(D-317-02·12·13). 문자 POS 이면 collation 도 같은 자리에서 값의 collation 으로 기록된다 — 도메인과 collation 은 확정 도메인 표의 한 항목이다. 컴파일이 타입을 정했지만 collation 이 LEAVE·ENFORCE 인 문자 POS(auto-param 포함)도 값 도메인을 기록하는 가변 POS 다(코드 `DOMAIN_PLAN_LATE_BIND_COLLATION`, #336·#338).
_Superseded (2026-10-20)_: CBRD-27583(ADR 0028 D-93~D-95)부터 실행 전·실행당 1회 도메인 확정 단계와 확정 도메인 표는 없다. 타입 결정은 컴파일(XASL 생성)이 XASL에 싣고 역직렬화가 포인터만 두며, 남는 실행 중 결정은 데이터가 타입을 지니는 값(컬렉션 원소·JSON 스칼라)뿐이다.
_Avoid_: 게이트 확정 슬롯·게이트 슬롯·slot(옛 이름 — CUBRID 에서 slot 은 힙 slotted page 의 것이다, D-374-08·18), 행 시점 확정과 혼용, 타입만 실행 전에 정하고 collation 은 행에 남기는 서술

**collation 병합 (collation merge)**:
문자 피연산자들의 collation 에서 하나의 공통 collation 을 고르는 규칙. 컴파일에서는 coercibility 레벨로(컬럼 > 식 > 리터럴 > POS), 실행 전 도메인 확정에서는 피연산자의 확정 도메인(바인드 값·확정 도메인 표 칸·컴파일 도메인)의 collation 으로 현행 `LANG_RT_COMMON_COLL`(같으면 그것, 한쪽만 coercible 이면 다른 쪽, 둘 다 coercible 이면 ISO 바이너리, 둘 다 비-coercible 이면 충돌) 규칙대로 병합한다. 규칙 자체는 현행이다. 실행 전 확정이 정하는 것은 결과의 도메인 라벨(실행당 1회)이고, 문자 함수는 여전히 값끼리 병합하며 충돌 오류(-1150/-622)도 develop 처럼 행 계산이 낸다 — 병합이 실패한 노드는 값 없음이다(오류가 값보다 먼저 난다, #343). 행이 고르는 ELT 가지의 collation 이 서로 다르면 실행 전 확정이 이 규칙으로 가지들을 합쳐 문장에 하나로 정하고, 행은 고른 값을 그 도메인으로 바꾼다 — 합칠 수 없으면 실행 전 -1150(D-343-01, 사용자 결정, MySQL 의 ELT 와 같은 뜻).
_Avoid_: LEAVE 계약(실행이 값을 보고 도메인을 정하는 develop 기법 — 제거 대상), 세션 collation 을 컴파일에 고정하는 서술(PG/MySQL 모델, 이 캠페인은 채택하지 않음), 충돌 오류를 실행 전 확정으로 앞당긴다는 서술(D-322-01 의 초기 안 — Q2 로 대체)

**형제 ENFORCE (sibling enforce)**:
문자 형제(컬럼·리터럴·CAST·ENUM 컬럼)가 있는 연산자·함수의 직접 인자 POS 에 컴파일이 형제 collation 을 고정하는 현행(develop) 규칙. 중첩 식 안의 POS 까지 내려보내지 않고(D-322-02), 안쪽 식은 컴파일이 넣는 `CAST(… AS VARCHAR COLLATE c)` 래퍼(ENFORCE)로 바깥 collation 에 맞춘다. 이 캠페인은 이 규칙을 바꾸지 않는다 — ENFORCE POS 는 값 도메인을 기록하는 가변 POS 이고, ENFORCE 래퍼는 collation 늦은 바인딩 노드다(#338).
_Avoid_: 하향 전파(previous-campaign 용어), 형제 미러와 혼용(타입 축), "컴파일 ENFORCE 로 POS collation 이 확정된다"(값은 클라이언트가 보낸 그대로라 실행 전 확정이 값의 도메인을 기록한다, F-336-01)

**collation 늦은 바인딩 노드 (collation late-binding node)**:
컴파일이 타입을 정했지만 collation 을 값에 맡긴(LEAVE) 또는 타입을 모르는 피연산자에 ENFORCE 한 문자 식 노드(`concat(?, ?)`, `upper(?)`, `to_char(dt, ?)`, CAST 래퍼, 문자 결과 함수). 로드 도출이 확정 도메인 표 번호를 주고(코드 `DOMAIN_PLAN_LATE_BIND | DOMAIN_PLAN_LATE_BIND_COLLATION`), 실행 전 도메인 확정이 피연산자의 확정 도메인에 그 연산자가 값에 하는 규칙(병합·첫 문자 인자·서식 인자·LANG_SYS·분기, CAST LEAVE/ENFORCE)을 실행당 1회 적용해 타입·codeset·collation 을 정한다. precision 은 값이 정한다(floating, D-338-03). 병합이 실패하면 값 없음이고 행 계산이 develop 처럼 오류를 낸다. 행이 고르는 분기의 도메인이 다르면, ELT 의 인덱스가 실행 전 확정에서 값(바인드·리터럴)일 때는 그 가지의 도메인이고 그 밖에는 가지 collation 을 합친 도메인이다(D-343-01) — 확정 없음은 없다(#343, D-338-02 대체).
_Avoid_: collation 게이트 노드(옛 이름, D-374-15), 늦은 바인딩 노드(타입이 가변인 노드 — 타입 축)와 혼용, 컴파일이 LEAVE 를 없앤다는 서술(컴파일은 develop 그대로, Q2), 실행이 첫 값으로 라벨을 정한다는 서술(S-02 는 확정을 읽는다)

**피연산자 부류 (operand class)**:
변환 시점을 정하는 네 부류. 상수 부류(리터럴 = 컴파일 폴딩, POS = 실행 전 확정 1회) · 행 의존 부류(컬럼·컬럼 식 = 확정 변환기로 행마다) · 상관 부류(외부 행 값·비상관 서브쿼리 결과 = 스코프 진입 시 실행 임시값으로 스코프당 1회) · 캐시하지 않는 부류(세션변수·난수 등 = 도메인은 실행 전 확정 1회, 값은 행마다)(D-317-17, D-323-18). 부류는 로드 도출이 정하며 도메인 계획 항목에만 있다.
_Avoid_: "행당 변환 0회" (목표는 행당 확정 0회), "세 부류" (캐시하지 않는 부류 신설 전 서술), 휘발 부류(옛 이름)

**확정 변환기 (resolved converter)**:
로드 도출(고정 도메인 자리) 또는 실행 전 도메인 확정(가변 도메인 자리)이 술어·산술·키 원소마다 고정한 (목표 도메인, 피연산자별 변환기, 실패 정책). 실행은 타입 판정 분기 없이 이 변환기만 부른다. 변환 방향과 도메인은 현행 서버 표를 그대로 옮긴 것이다(D-317-16·19).
_Avoid_: 계획된 변환기(planned converter, 옛 이름), 실행 시 rank 판정·타입 switch 를 거치는 변환, 변환기 안에서 다시 타입을 판정하는 래퍼

**변환 모드 (conversion mode)**:
변환기를 고르는 첫 기준. 변환 실패의 정의만 다르고 성공 값은 같다 — 대입(현행 `tp_value_cast` 명시 모드: 정수 목표 반올림·인쇄·절단 검사; 대입 자리와 CAST 노드 아래 POS) · 비교(현행 `tp_value_coerce_strict`: 손실이면 실패, 비교와 인덱스 키가 공유) · 피연산자(비교 모드 + NUMERIC ← 실수 허용; 산술·함수 인자·집계·공통값·리스트 컬럼)(D-325-01·02). 현행 `tp_value_cast_internal` 의 암시 강제(컬렉션 원소를 암시 변환)는 넷째 모드다(F-374-02). 값 변수(regu)에 실리는 변환 모드 1바이트는 이 선택에 "ENUM 이름"(ENUM 을 더할 때 순번이 아니라 이름을 거쳐 DOUBLE 로)을 더하고, "실패하면 `return_null_on_function_errors` 가 켜졌을 때 NULL"(산술 피연산자) 표시 비트를 함께 둔다. CAST 는 변환 자체가 연산이라 변수 변환이 아니다(실패·잘림 처리는 CAST 종류가 정함).
_Avoid_: 문맥(`DOMAIN_CTX`) 9종을 그대로 모드로 쓰는 서술, "산술은 전부 strict" 처럼 CAST 소비자 POS 를 빠뜨리는 서술, 늦은 바인딩 노드 안의 피연산자 변환(날짜×실수 → BIGINT 등)을 피연산자 모드로 서술(대입 모드다, D-328-04), KEEP 뒤 행 비교 변환을 비교 모드로 서술(대입 모드 변환기다, D-328-05)

**피연산자 목표 도메인 (operand target domain)**:
타입 규칙이 결과 도메인과 별도로 피연산자마다 내는 변환 목표. 확정 변환기는 이 목표에 대해 고르며, 날짜 + 정수처럼 연산이 이종 입력을 그대로 받는 경우에는 결과 도메인과 다르다(D-328-03).
_Avoid_: 결과 도메인으로 피연산자 변환기를 고르는 서술

**KEEP 판정 (keep test)**:
비교·키 자리에서 값을 형제 도메인으로 무손실 변환할 수 있는지를 비교 모드 변환기(strict)로 1회 묻는 것. 실패하면 값은 원 도메인을 유지하고(keep) 타입 규칙이 비교 도메인을 정한 뒤, 행 비교의 변환기는 대입 모드 변환기로 잡힌다(D-328-05). 판정은 실행 전 도메인 확정·range open 에서만 일어나고 행 루프에는 없다.
_Avoid_: strict 변환 실패를 곧 "비교 불가" 로 서술(INT 3600 = TIME 01:00:00 은 동등이다), 행마다 판정

**값에 따른 인자 타입 (value-dependent argument type)**:
값의 내용으로 결과 타입이 갈리는 자리(MEDIAN/PERCENTILE POS 의 DOUBLE→DATETIME→TIME 시도, STR_TO_DATE 포맷 토큰, ADDTIME 의 존 유무)에서 실행 전 도메인 확정이 타입 규칙을 부르기 전에 값을 한 번 보고 타입을 정하는 것. 타입 규칙의 입력은 여전히 타입뿐이다(D-328-06).
_Avoid_: 값 분류·classify·class(옛 이름 — CUBRID 에서 class 는 테이블이다), 타입 규칙에 값을 넘기는 서술, 행마다 다시 정하는 것(세션변수 읽기도 실행 시작 때 값으로 한 번 — #366 D-366-06)

**절단 수용 (truncation acceptance)**:
문자·비트를 짧은 길이의 도메인으로 바꿀 때 변환기가 절단 값과 함께 `DOMAIN_TRUNCATED` 를 돌려주고, 그 값을 받아들일지는 항목이 정하는 규칙 — 사용자 CAST 의 컬럼·세션변수·식 피연산자는 무조건 수용(현행 FORCE 캐스트), 대입·시그니처 CAST·CAST 아래 POS 는 `allow_truncated_string` 을 따른다(D-328-02).
_Avoid_: 절단을 OVERFLOW 실패로만 서술, 사용자 CAST 를 명시 모드(설정을 보는) 캐스트로 서술

**값 변수의 읽을 때 타입 (regu original domain)** — 코드 `REGU_VARIABLE.original_domain`:
XASL 의 값 변수(regu 변수)가 값을 읽어 오는 곳의 도메인. 컬럼이면 컬럼 도메인, 바인드면 클라이언트가 보낸 값의 도메인, 식이면 결과 도메인. 컴파일 뒤 불변(CBRD-27583 2-1-1, 2026-10-16). develop 의 같은 필드는 클론 복원용이었고 뜻만 고정한다.
_Avoid_: 실행 중 값에 맞춰 바뀌는 도메인(CBRD-27510 이전의 늦은 바인딩 뜻, 폐기), "원래 도메인" 이라는 복원 서술.

**값 변수의 내놓아야 하는 타입 (regu domain)** — 코드 `REGU_VARIABLE.domain`:
그 값을 쓰는 쪽(연산자·비교 항·집계·인덱스 키·대입·출력 열)이 요구하는 도메인. 컴파일이 규칙 모듈로 정해 변수에 적고, 요구가 없으면 읽을 때 타입과 같다. 쓰는 쪽은 지금처럼 이 필드를 읽는다. 클라이언트의 호스트 변수 기대 도메인과 같은 개념을 XASL 로 옮긴 것.
_Avoid_: 문장에 CAST 를 끼워 넣는 변환(문장 모양이 바뀌어 인덱스를 못 쓴다), 소비자 노드의 "피연산자 목표 도메인" 필드.

**값 변수의 변환 함수 (regu conv)** — 코드 `REGU_VARIABLE.conv`:
읽을 때 타입에서 내놓아야 하는 타입으로 바꾸는 함수. 둘이 다를 때만 있고, 역직렬화가 규칙 모듈로 찾아 두며 값을 읽는 코드(`fetch_peek_dbval`)가 변수의 자기 그릇(`vfetch_to`)으로 바꿔 넘긴다. 스트림에 없다. 값을 받아 새 값을 만드는 소비자(산술·함수 인자·집계·대입·출력 열·키 값 쪽)에만 쓴다.
_Avoid_: 비교를 위한 변환(비교는 값을 소비하지 않으므로 비교 함수 묶음이 양쪽을 임시로 바꿔 견준다; 한 변수가 여러 타입과 비교돼도 변수는 하나), 변환 슬롯을 XASL val_list 에 두는 것(전체 순회하는 전송·캐시에 섞인다).

**변환기 (converter)**:
(원 타입, 목표 타입, 변환 모드)가 고정된 변환 함수 하나. `tp_value_cast_internal`·`tp_value_coerce_strict` 의 안쪽 case 본문을 뽑은 것으로, 안에서 값 타입을 다시 판정하지 않고 상태(`TP_DOMAIN_STATUS`)만 돌려준다. 실패 정책은 항목을 읽은 호출자가 적용한다(D-325-03·04·07).
_Avoid_: 셀 함수·leaf·cell(옛 이름, 실행 도메인과도 혼동), `tp_value_cast` 를 다시 부르는 래퍼를 변환기라 부르는 것, 변환기 안의 `er_set`(변환기가 부르는 파서도 상태만 돌려주는 코어여야 한다, D-328-07), 변환기 한 단계 아래의 타입 switch(검수 범위는 호출 경로 전체, D-328-01)

**비교 연산자 함수 (comparison operator function)**:
확정 비교(`DOMAIN_COMPARE`)가 비교 방법마다 드는 연산자별 함수 표(코드 `operator_functions`)의 한 원소 — 비교 항의 행이 현재 연산자로 인덱싱해 한 번 부른다(DIRECT 방법: 두 쪽 값 선택·NULL 규칙·`cmpval`·결과 읽기, #371 D3). 변환기와 다르다.
_Avoid_: 비교 leaf(옛 이름), 커널(kernel, 옛 이름 — 비교 방법이라 부른다), 로드 시 연산자를 고정한 함수(`qexec_eval_instnum_pred` 가 항의 연산자를 바꾼다), 이 함수 안의 perfmon·er_*·thread entry 호출

**검색 키 비교기 (search compare)**:
인덱스 스캔이 open 때 한 번 고르는 B-tree 검색 키 비교 방식(`BTID_INT.search_compare`: DIRECT·MIDXKEY_PLAIN·RESOLVED, #371 D1). 키 컬럼이 제 키가 아닌 값을 받지 않으면(`other_keys` 거짓) 모든 값이 컬럼의 타입·콜레이션이라 비교마다 검사하지 않는다. 비교 확정이 아니라 빠른 길 선택이다(D-374-23).
_Avoid_: 원소 규칙(INDEX/STRICT)으로 DIRECT 를 판정하는 것(단일 컬럼은 어떤 타입이든 INDEX), 계획 밖 검색(RESOLVED, `search_keys` NULL)을 DIRECT 로 두는 것

**기대 도메인 (expected domain)**:
컴파일 시 파서가 `?` 를 비교·대입 상대(컬럼 등)로부터 추론한 도메인. 도메인 계획의 입력이다. 비교에서는 상대에 따라 다르다 — 문자열·날짜 컬럼과 비교하는 `?` 는 그 컬럼의 도메인을 받고(클라이언트가 캐스트), 숫자 컬럼과 비교하는 `?` 는 받지 않는다(가변 POS).
_Avoid_: 바인드 도메인(실제 값의 타입과 혼동), 호스트 변수 타입

**바인드 도메인 (bound domain)**:
execute 시 드라이버가 보낸 실제 값의 도메인. 기대 도메인이 있는 자리에서는 클라이언트가 그 도메인으로 캐스트한 값이다(develop 이 캐스트하던 자리, D-335-08). 가변 POS 는 이 도메인을 그 실행의 타입으로 받는다.
_Avoid_: 기대 도메인과 혼용, "클라이언트는 캐스트하지 않고 실행 전 확정이 변환한다"(D-M4 의 초기 모형 — D-335-08 로 바뀌었다)

**바인드 타입 서명 (bind type signature)**:
한 실행의 가변 POS 에 묶인 값들의 도메인 목록(타입·precision·scale·codeset·collation·NULL 여부). 플랜 캐시 키는 `?` 를 타입 없이 적으므로 이 서명을 담지 않는다 — 한 플랜이 서명이 다른 실행들을 모두 받는다.
_Avoid_: 캐시 키의 일부라는 서술, 기대 도메인 목록과 혼용(기대 도메인은 컴파일이 정한 것이라 실행마다 같다)

**형제 미러 (sibling mirror)**:
POS(호스트 변수·auto-param·세션변수 읽기)의 타입을 같은 식에서 타입이 알려진 형제(컬럼·리터럴·CAST 결과·PL 선언 타입)로부터 확정하는 규칙이었다. **철회(D-336-B, 2026-09-24)**: 컴파일은 POS 타입을 만들지 않는다 — develop 이 이미 클라이언트에서 캐스트하는 비교·대입 자리만 고정 도메인이고, 산술·함수 인자·공통값·집계·UNION/VALUES·TO_CHAR·세션변수 자리는 가변 도메인이다(형제 미러는 develop 의 값 의존 답을 바꾼다; `docs/research/domain-pin-slot-gate-design.md`). 용어는 이력 문서(규칙표 §7·#319·#327)를 읽을 때만 쓴다.
_Avoid_: 기대 도메인(추론 결과물)과 혼용, 타입 승격, 시그니처 CAST 뒤의 노드를 형제로 세는 것(형제는 원 노드), 늦은 바인딩 식을 형제로 미러하는 것(미러는 직접 POS 인자에만, D-327-08)

**소비자 도메인 우선 (consumer-domain precedence)**:
형제 미러의 우선순위였다 — 식 결과의 소비자(대입 대상 컬럼)가 정한 기대 도메인이 중첩 식 안의 POS 에 먼저 닿는다(D-327-11). **형제 미러와 함께 철회(D-336-B)**: `INSERT decimal(10,5) VALUES (IFNULL(?, 0))` 의 `?` 는 가변 POS 이고 값(NUMERIC)이 그대로 대입되어 develop 답(12.34568)이 유지된다.
_Avoid_: 하향 전파(이전 캠페인 용어; collation 축 형제 ENFORCE 는 내려보내지 않는다 D-322-02), 노드 단위 "컬럼 > 리터럴" 순위표

**늦은 바인딩 (late binding)**:
도메인이 컴파일이 아니라 실행 때 바인드·세션 값으로 정해지는 것. 이 지도에서는 실행 전 도메인 확정이 실행당 한 번 정하고, 그 대상이 늦은 바인딩 노드다(develop 파서 `pt_is_op_hv_late_bind` 가 가리키던 것과 같은 뜻, D-374-15).
_Superseded (2026-10-20)_: CBRD-27583(ADR 0028 D-93~D-95)부터 실행 전·실행당 1회 도메인 확정 단계와 확정 도메인 표는 없다. 타입 결정은 컴파일(XASL 생성)이 XASL에 싣고 역직렬화가 포인터만 두며, 남는 실행 중 결정은 데이터가 타입을 지니는 값(컬렉션 원소·JSON 스칼라)뿐이다.
_Avoid_: develop 이 행·첫 값을 보고 도메인을 정하던 기법을 늦은 바인딩이라 부르는 것(그것은 행 시점 확정이다 — 2026-09-29 전 기록은 그 뜻으로 썼다), HV late binding 을 파라미터 `hostvar_late_binding` 하나로 좁혀 부르기

**늦은 바인딩 노드 (late-binding node)**:
가변 POS 나 다른 늦은 바인딩 노드를 피연산자로 가진 식 노드(`abs(?) + 1`, `(? + ?) + 1`, `coalesce(?, ?) + 1`). 형제가 있어도 미러하지 않고, 실행 전 도메인 확정이 생산자 우선 순서로 현행 타입 규칙을 실행당 1회 적용해 도메인을 확정 도메인 표에 확정한다(D-327-08). 현행 파서의 "인자 하나라도 MAYBE 면 결과 MAYBE" 를 실행 전 1회 확정으로 옮긴 것이라 답은 그대로다. 로드 도출이 그 목록을 만든다.
_Superseded (2026-10-20)_: CBRD-27583(ADR 0028 D-93~D-95)부터 실행 전·실행당 1회 도메인 확정 단계와 확정 도메인 표는 없다. 타입 결정은 컴파일(XASL 생성)이 XASL에 싣고 역직렬화가 포인터만 두며, 남는 실행 중 결정은 데이터가 타입을 지니는 값(컬렉션 원소·JSON 스칼라)뿐이다.
_Avoid_: 게이트 의존 노드·gate-dependent node(옛 이름, D-374-09), 바깥 형제 타입으로 미러 + 계획된 CAST(collation 축의 방식, 타입 축에서는 답이 바뀐다), 행마다 타입 규칙을 다시 푸는 것

**행 시점 확정 (row-time resolve)**:
도메인을 `DB_TYPE_VARIABLE` 로 남겨 두고 실행 하위에서 행·값을 보고 푸는 develop 기법 전반 — fetch 의 `tp_domain_resolve_value` 확정, 산술 도메인 탈착·복원, 집계 첫 non-NULL 대기, 리스트 스캔 도메인 확정(첫 값 도메인 확정), 키 범위의 매 실행 변환 등. 이 지도의 제거 대상.
_Avoid_: 늦은 바인딩(2026-09-29 전의 이름 — 지금은 다른 뜻, D-374-15), 실행 전 도메인 확정과 혼용

**파생 소비자 (derived consumer)**:
다른 노드(생산자)가 쓴 값을 읽기만 하는 자리 — 값 포인터(val_list·산술 결과·누산기·분석 결과·단일 행 부질의 결과를 가리키는 regu), 리스트 위치와 정렬 키, 집합 연산·CTE 리스트 컬럼, 집계·분석의 누산기와 distinct/정렬 리스트. 도메인은 생산자에서 온다: 생산자가 가변 도메인이면 그 확정 도메인 표 칸을 공유하고(ALIAS), 고정 도메인이면 그 도메인을 로드 도출이 싣는다. 값 포인터의 컴파일 도메인은 읽는 쪽의 것이라(INSERT…SELECT 는 대상 컬럼) 값의 타입을 설명하지 못할 수 있다(F-335-07, #337).
_Avoid_: 값 포인터의 컴파일 도메인을 값의 타입으로 믿는 것, 파생 소비자마다 확정 도메인 표 칸을 따로 두는 것, 첫 값을 기다려 정하는 것(행 시점 확정)

**행 오류 노드 (row-raising node)**:
연산자가 피연산자 타입 조합을 받지 않는 식 노드다(문자열 열 + BIT 바인드 `t.s + ?`). 컴파일은 이 노드를 값이 없는 NULL 도메인으로 확정하고, 행이 이 노드를 계산할 때 그 연산자의 오류(Incompatible code sets 등)가 난다. 행이 없으면 오류도 없다. 이 노드의 값을 읽는 파생 소비자(부질의 결과 열, 집계·분석 함수와 그 값을 읽는 자리)는 파스 트리가 collation 을 값에 맡겼어도 NULL 도메인을 받는다 — 정할 값이 오지 않는다(CBRD-28134, CBRD-28629).
_Avoid_: 미확정 도메인(NULL 은 확정된 도메인이다), 실행 전 오류(상수의 실패와 달리 행 값에 달린 계산이다)

**바인드로 바뀐 선언 문자열 (bind-retyped declared string)**:
타입 검사가 문자열로 선언했지만 바인드 타입 서명이 숫자나 날짜로 만든 값이다. 문자열 열 + 호스트 변수(`t.s + ?`)를 받은 MAX, FIRST_VALUE, 파생 테이블 열, 스칼라 부질의가 그렇다. 타입 검사는 이 값을 이미 문자열로 보아 문자열 인자 자리에 캐스트를 넣지 않는다. 그래서 모든 시그니처가 문자열을 받는 인자 자리는 이 값을 선언 문자열로 바꿔 읽고, 값을 돌려주는 NVL·IFNULL·COALESCE·NVL2 는 이 값을 선언 문자열로 보고 타입을 정한다(CBRD-28629). 결과는 같은 함수를 `t.s + ?` 에 바로 쓴 것과 같다. TYPEOF·CAST·산술처럼 문자열만 받지 않는 자리는 값의 타입 그대로 읽는다.
_Avoid_: 문자열 값(값은 숫자·날짜다), 타입 미정 값(타입 검사의 MAYBE 와 달리 선언 타입이 있다)

**실패 정책 (failure policy)**:
도메인 계획 항목마다 붙는, 실행 전 확정의 변환이 실패했을 때의 의미 — 오류(-494) / NULL(`return_null_on_function_errors=yes` 인 산술·함수 인자 자리) / keep(비교의 strict-or-keep). 현행이 그 문맥에서 하던 대로를 실행 전 확정 시점으로 옮긴 것이다(D-327-10). 한 `?` 가 여러 자리에서 참조되면 NULL 은 그 POS 참조에만 들어가고 공유 값 배열의 원 값은 바뀌지 않는다.
_Avoid_: 실행 전 확정의 실패를 일률적으로 -494 또는 NULL 로 서술, 파라미터를 대입 자리까지 적용

**문맥 없는 POS (context-free POS)**:
같은 식의 형제가 전부 POS 라 컴파일이 타입을 정할 수 없는 자리(`SELECT ?`, `? + ?`, `? = ?`, `sum(?)`, `coalesce(?, ?)` 등). 컴파일은 가변 도메인으로 표시만 하고 실행 전 도메인 확정이 바인드 값의 타입으로 실행당 1회 확정한다(D-317-02). 가변 POS 의 한 경우다.
_Avoid_: 문맥 없는 슬롯(옛 이름), DOUBLE/VARCHAR 기본형을 강제하는 서술, 행 시점 확정과 혼용

**로드 도출 (load-time derivation)**:
XASL 스트림을 트리로 언팩한 직후, 로드된 트리의 순수 함수로 계산해 비팩 필드에 두는 것 — 확정 도메인 표 번호, 피연산자 부류, 변환기 선택, 늦은 바인딩 노드 목록. 새 확정이 아니다: 컴파일이 실은 도메인에서 기계적으로 따라 나오며, 세 로드 경로(플랜 캐시 클론·비캐시·PX 워커 언팩)가 같은 결과를 얻는다. 스트림 레이아웃을 바꾸지 않고 실행마다 다시 계산하지도 않는다(D-318-01·02).
_Avoid_: 실행 중 플랜 필드에 쓰는 것(행 시점 확정), 계획을 스트림에 별도 섹션으로 팩하는 것

**확정 도메인 표 (resolved domain table)** — 코드 이름 `XASL_STATE.resolved_domain` 의 `RESOLVED_DOMAIN`, 번호 `resolved_index`:
XASL_STATE 에 사는 실행별 항목 — 가변 POS·늦은 바인딩 노드와 그 파생 소비자(산술 결과·리스트 컬럼·누산기·정렬 키·비교 도메인)의 실행당 답(도메인, collation, 변환기)이 여기에만 있고 도메인 계획에는 없다. 실행 전 도메인 확정이 채운 뒤 봉인되어 실행 중 누구도 쓰지 않으며, PX 워커는 이 표를 값 배열과 함께 깊은 복사로 상속한다(D-318-03·06, D-323-08).
_Avoid_: 게이트 표(gate table, 옛 이름), 슬롯 번호(`slot`, 옛 이름 — 번호는 `resolved_index`, D-374-18), 플랜 노드의 `domain` 필드(불변), 바인드 값 배열과 혼용, 실행 중 쓰기

**실행 도메인 (execution domain)** — 코드 이름 `XASL_STATE.domain_execution`(`DOMAIN_EXECUTION_STATE`)의 `node_domains` · `interpolation_list_domains` · `operand_types`, 항목의 `node_domain_index`:
develop 이 실행 중 노드 필드에 쓰고 XASL clear 에서 되돌리던 답(문자 LEAVE 노드의 첫 계산, 셋업이 주는 집계·분석·위치·출력 열 도메인과 연산자 타입 — 행이 정하던 D-336-E 바인딩은 #366 에서 없어짐)을 두는 XASL_STATE 의 실행별 자리. 집계의 누산기 도메인과 SUM/AVG 피연산자 변환, 분석 SUM/AVG 의 피연산자 변환, 블록의 보간 첫 값 확인 대기도 여기에 둔다(PR 8022 리뷰 9번, 2026-10-06 사용자 결정 — 플랜 노드에 남아 있던 실행별 쓰기를 옮긴다). 로드가 컴파일 도메인이 가변 도메인인 노드와 모든 집계·분석에 번호를 주고, 노드마다 따로다(생산자 항목을 공유하는 값 포인터도 자기 실행 도메인). 실행의 주인 스레드만 쓰고, 읽는 곳은 실행 도메인 ?: 컴파일 도메인을 읽으며, 실행 동안 남아 develop 의 쓰기·원복 이력과 같다(#355 D-355-01·09).
_Avoid_: 노드 칸·cell(옛 이름, 변환기와 혼동), 확정 도메인 표(봉인된 확정)와 혼용, 플랜 노드 필드에 쓰는 것(누산기 도메인 포함), 새 확정 지점으로 서술(develop 이 쓰던 답의 자리일 뿐이다)

**보간 첫 값 확인 (interpolation first-value check)** — 코드 이름 `qexec_aggregate_first_values`, `qexec_interpolation_first_value`:
문자 컬럼·식을 받는 MEDIAN/PERCENTILE 집계가 블록의 첫 non-NULL 값(스캔 순서)을 셋업이 정한 함수 도메인(DOUBLE)으로 캐스트해 보는 확인. 실패하면 -1118 이고 그 뒤 값의 실패는 -181 이다 — develop 의 오류 구분을 지킨다(D-335-10, 스펙 변경 §2). 도메인을 정하지 않는다: 셋업이 정한 도메인을 확인할 뿐이고 값에 따라 다른 도메인을 고르는 일이 없다. 첫 값의 기준이 스캔 순서라 스캔 시점에 한다(정렬 뒤 누산 경로로 옮기면 어느 값이 첫 값인지가 바뀐다). 확인 대기는 블록의 실행 도메인에 둔다(PR 8022 리뷰, 2026-10-06).
_Avoid_: 행 시점 집계 도메인 확정으로 서술(develop 의 `qexec_resolve_domains_for_aggregation`, #341 에서 없어짐), 첫 값 캐스케이드(DOUBLE→DATETIME→TIME 분류 — 문자 컬럼·식에는 없고 값 인자만 실행 시작 값으로 분류한다, D-366-06), `g_agg_domains_resolved`(develop 이름 — 도메인 확정 여부가 아니다)

**도메인 계획 항목 (domain plan item)** — 코드 이름 `DOMAIN_PLAN_ITEM`:
로드 도출이 트리의 노드(regu·산술·집계·분석·위치 서술자)마다 하나씩 만들어 도메인 계획에 두는 불변 기록 — 피연산자 부류, 가변 도메인의 확정 도메인 표 번호 또는 고정 도메인의 답, POS 참조, 변환기. 플랜 캐시 클론과 수명을 같이한다(D-323-01).
_Avoid_: 변환 계획 항목·plan item(옛 이름), 확정 도메인 표(실행별)와 혼용, 스트림에 팩되는 것으로 서술

**실행 임시값 (execution temporary)** — 코드 이름 `DOMAIN_EXECUTION_TEMPORARY`:
스코프(실행·스캔·range·집계 그룹·바깥 행)에 진입할 때 확정 변환기를 1회 적용해 그 스코프의 기존 실행 상태에 두는 값, 그리고 상관 복합 키의 혼합 setdomain 같은 스코프 한정 파생물. 실행 스코프의 값(산술·SUM/AVG 의 상수 피연산자)은 실행 전 도메인 확정이 바꾸고 실패는 상수 오류다. 상관 값은 스코프 진입 뒤 첫 읽기가 바꾼다. 스코프에 다시 들어가면 세대(generation)가 바뀌어 새로 변환한다. 확정이 아니라 캐시이며, 도메인 계획과 확정 도메인 표는 그대로 읽기 전용이다(D-323-08, D-374-17).
_Avoid_: held value·보유값·epoch(옛 이름, 옛 코드 `DOMAIN_HELD_VALUE`), 확정 도메인 표에 쓰는 것, 두 번째 확정 지점으로 서술

**POS 참조 (POS reference)**:
같은 `?`(val_pos) 를 참조하는 regu 마다 따로 두는 변환값. (val_pos, 목표 도메인, 실패 정책)이 같으면 POS 참조를 공유하고, 다르면(등식 축약·UNION 푸시다운이 다른 형제 옆에 같은 `?` 를 복사한 경우) 갈린다. 실패 정책의 NULL 은 그 POS 참조에만 들어가고 원 바인드 값은 불변이다(D-323-03·04).
_Avoid_: 참조 자리·reference slot(옛 이름), val_pos 와 혼용, 바인드 값 배열을 제자리 변환하는 것

**리스트 바인드 (list bind)** — 코드 이름 `DOMAIN_PLAN_LIST_BIND`:
출력 목록(파생 테이블의 컬럼, UPDATE SET 값, INSERT 값)이 쓰는, 컴파일이 타입을 정한 `?`·auto-param 자리. 계획을 함께 쓰는 다른 문장이 다른 타입을 바인드할 수 있으므로 실행 전 도메인 확정이 그 POS 참조 사본을 컬럼 도메인으로 1회 변환한다(튜플 쓰기의 캐스트와 같은 변환, D-345-06). 변환을 거부당한 값은 그대로 두고 튜플 쓰기가 오류를 낸다. 이 자리를 피연산자로 읽는 늦은 바인딩 노드는 그 변환된 사본을 보고 타입을 정한다 — 원 바인드 값이 아니다(CBRD-27615).
_Avoid_: 출력 바인드(output bind, 코드에 없는 이름), 원 바인드 값을 바꾸는 서술(원 값은 불변이고 바뀌는 것은 POS 참조 사본이다)

**캐시하지 않는 피연산자 (non-cacheable operand)**:
값이 실행 중 바뀌거나 부작용이 있는 연산자(세션변수 읽기·쓰기, 난수, serial, last_insert_id, row_count, guid 등)와 그것을 품은 식. 피연산자 3부류에 더한 넷째 부류로, 도메인은 실행 전 도메인 확정이 1회 정하되 값은 행마다 읽어 확정 변환기로 맞춘다(D-323-18).
_Avoid_: 휘발 피연산자·volatile(옛 이름, C 키워드와 혼동), 상수 부류로 오분류(값을 실행 전에 한 번 읽고 캐시하는 것), 잎이 상수라는 이유만으로 부분트리를 상수화하는 것

**세션변수 문장 타입 (session variable statement type)** — 코드 이름 `DOMAIN_SESSION_VARIABLE`, `qexec_resolve_session_variables`:
문장이 읽는 세션변수가 그 문장 동안 갖는 한 타입. 실행 시작 때 값의 타입과 문장 안 대입식의 계획 도메인을 합친다 — 열이 어떤 행에서 NULL 이어도 열의 타입이고, 명시적 NULL·미정의 시작만 타입이 없다. codeset·collation 이 같은 문자열은 길이·CHAR/VARCHAR 와 무관하게 한 타입(대입하는 변수의 확정은 가변 길이 VARCHAR)이고, 그 밖의 다른 타입은 실행 전 `ER_QPROC_SESSION_VARIABLE_TYPE`(-1384)이다. 실행 전 도메인 확정이 정하고 행의 읽기는 그 타입만 받는다 — 실행 전 확정이 보지 못한 쓰기(저장 프로시저)의 다른 타입 값도 같은 오류다(#366, 사용자 결정 U1~U4, D-366-01~06).
_Avoid_: 행마다 타입이 바뀌는 변수(D-336-E, #366 에서 없어짐), 대입만 하고 읽지 않는 문장에 적용하는 것, 숫자끼리는 같은 타입이라는 서술(INT 에 DOUBLE 을 넣으며 읽으면 오류다), G1 7b 단계(옛 이름)

**상수 오류 (constant error)** — 코드 이름 `qexec_evaluate_constant_expression`, `qexec_raise_deferred_errors`:
상수(리터럴·바인드·상수식 — 컴파일이 상수에 씌운 암시적 CAST 포함)의 계산이나 변환이 실패하는 것. 실행 전 도메인 확정이 실행 전 오류로 낸다. 행이 0개여도, 행이 고르는 안 쓰인 분기에 있어도, 행 값이 막는 단락 뒤에 있어도 그렇다(#367, 사용자 결정 (가)). 대상은 상수식 계산, 술어 항·ALL/SOME 의 상수 쪽 변환(-181), 산술(`+ - * /`)·SUM/AVG 의 상수 피연산자 변환(D-379-31, `return_null_on_function_errors=yes` 면 오류 없이 NULL), 인덱스 키 상수의 키 타입(-181), MEDIAN/PERCENTILE 값 인자의 인자 타입(-1118)이다(D-367-01~04). 행이 계산하는 실패(열 값이 원인인 오류, 대입, LEAD/LAG 기본값, 항 밖 비교의 순위 답)는 행에 남는다(D-367-05). 상수 조건이 막는 가지는 상수 가지를 본다(D-367-07).
_Avoid_: 행에 맡긴 상수(D-352-05, #367 에서 없어짐), 행이 원인인 오류를 실행 전 확정으로 옮기는 서술, 상수 부분트리(옛 이름 — 상수식)

**상수 가지 (constant branch)** — 코드 이름 `DOMAIN_PLAN_CONSTANT_BRANCH`, `qexec_constant_branch_reached`:
develop 의 평가가 상수 조건으로 고르는 가지. CASE·IF·DECODE 의 상수 조건, 도메인이 정해진 COALESCE·NVL·IFNULL·NVL2 의 상수 첫 피연산자, AND/OR 의 상수 앞 항, 블록의 상수 if_pred, 최상위 블록의 상수 LIMIT 가 상수 가지를 만든다. 여기서 상수 조건은 행이 값을 바꾸지 못하는 조건이다(로드 항목의 `row_invariant`, #368 C1). 상수식, 그리고 그런 피연산자 위의 CASE·IF·DECODE·술어 노드·캐시 함수·컬렉션 생성자가 든다(`case when if(? = 0, 0, 1) = 0 then …`). 캐시 부류 `OPERAND_CONST` 와는 다르다. develop 은 이 노드들을 캐시하지 않는다. 세션변수 읽기는 상수 조건이 아니다. 문장이나 그 문장이 부르는 저장 프로시저가 대입할 수 있기 때문이다(D-368-03). 로드가 가지 아래 항목·항·인덱스 스캔에 가장 안쪽 상수 가지를 적는다. 실행 전 도메인 확정은 상수 가지 아래 상수 오류를 미뤄 두었다가(미룬 상수 오류, deferred constant error), 끝에서 상수 가지를 바깥부터 develop 대로 평가해 행이 닿는 첫 실패만 낸다. 어떤 데이터로도 닿지 않는 상수는 develop 답이다(사용자 결정 2026-09-27, D-367-07). 행이 주는 조건의 가지는 상수 가지가 아니다(어느 행이든 탈 수 있다). 가변 도메인의 COALESCE 류도 상수 가지가 아니다(develop 이 첫 행에서 모든 피연산자를 읽는다). 한 노드가 서로 감싸지 않는 두 상수 가지 아래에서 만나면 계획은 상수 가지를 두지 않는다.
_Avoid_: 가지 가드·가드·guard·selector(옛 이름), 행 값으로 가지를 판단하는 것, 상수 가지를 확정 지점으로 서술(도메인은 그대로 실행 전 도메인 확정이 정한다)

**미확정 도메인 오류 (unresolved-domain error)**:
로드 또는 실행 중 미확정 도메인에 닿았을 때 내는 전용 오류(-1383) — 로드 검사와 실행 검사 두 곳에서 난다. 조용한 재컴파일을 유발하는 기존 오류 코드를 재사용하지 않으며 재컴파일 트리거 목록에 넣지 않는다(D-318-04, D-323-09).
_Avoid_: 경계 오류·boundary (a)/(b)(옛 이름), `ER_QPROC_INVALID_XASLNODE` 재사용

**확정 비교 (resolved comparison)** — 코드 이름 `DOMAIN_COMPARE_PLAN`, `DOMAIN_COMPARE`:
두 값을 비교하는 자리마다 로드가 하나씩 붙이는 비교의 확정이다. 자리는 술어 항, FIELD·NULLIF·LEAST·GREATEST 노드, LIMIT 의 row count, 머지 조인의 열 쌍이다. 두 쪽 키가 고정 도메인이면 로드가 확정하고, 한쪽이라도 가변 도메인이면 실행 전 도메인 확정이 실행당 1회 확정한다. 확정하는 것은 develop 비교의 내용이다: 어느 쪽을 무엇으로 변환하는지, 어떤 cmpval 을 쓰는지, collation, 변환이 실패할 때의 답. 행은 비교 방법만 돈다(D-352-01·02, D-354-03~05).
_Avoid_: 비교 기록·comparison record(옛 이름), 비교 자리·site(옛 이름 — 실행마다 확정할 비교의 번호는 `compare_index`), 비교 도메인을 피연산자 regu 항목이나 `SCAN_ID` 에 두는 서술

**타입 쌍 비교 표 (type pair comparison table)**:
값이 가질 수 있는 모든 키 쌍의 비교를 행 전에 정해 둔 한 벌의 표다. 키는 원소 타입이고, 문자열·ENUM 이면 등록된 collation 까지 포함한다. 강제 변환 있음·없음 두 모드를 담는다. 키를 데이터만 아는 비교가 이 표를 읽는다: 컬렉션 원소, JSON 스칼라, 파티션 경계, 해시 그룹 키, 두 ORDERBY_NUM 항의 상한, 스트림의 리터럴 아닌 쪽. 이들은 두 값의 키로 칸을 찾아 읽을 뿐, 확정하지 않는다(D-354-01, D-352-07 의 모든 키 규칙).
_Avoid_: 키 쌍 표(key pair table, 옛 이름 — 키가 인덱스 키로 읽힌다), 키를 계획이 아는 비교(술어 항·산술 노드)에서 이 표로 값의 타입을 찾는 것, 행에서 처음 만난 쌍을 그때 정해 담는 캐시

### 바인드 타입별 플랜 (CBRD-27583, 그릴링 2026-10-11·10-16)

**바인드 타입 서명 (bind type signature)**:
플랜 캐시 키 텍스트가 호스트 변수 자리마다 찍는 타입 토큰의 열(` ?:0:22 `, 문자열은 ` ?:0:25.3.0 ` = 타입 번호.codeset.collation id; plandump 의 sql hash text 에 그대로 보인다). 사용자 바인드와 자동 파라미터 리터럴을 같은 형식으로 찍고, 문자열은 CHAR/VARCHAR·codeset·collation 까지(리터럴의 collation 은 텍스트가 아니라 SET NAMES 가 정한다), NUMERIC 은 정밀도·스케일 없이 하나, NULL 은 NULL. 문맥 타입 자리는 토큰을 찍지 않는다(` ?:0 `; 텍스트와 스키마가 도메인을 정하고 모든 값이 그 도메인으로 바뀐다) — CHAR 컬럼과 비교하는 자리, collation 을 값에서 받는 자리, 바인드 도메인을 받은 자리, STR_TO_DATE 포맷·ELT 인덱스 자리는 예외로 찍는다. 다만 NULL 이 답을 바꾸지 못하는 자리 — 타입 무관 자리, 열·상수와 비교하는 피연산자, NULL 을 빼고 결과 타입을 정하는 인자(NVL·IFNULL·COALESCE·NVL2 의 인자; 그 노드의 결과 도메인이 NULL 일 때와 정밀도·스케일·collation 까지 같은 플랜에서만) — 에서는 NULL 이 서명을 나누지 않는다(D-70, D-72). 같은 문장이 같은 서명으로 실행되면 같은 타입 변형 플랜을 쓴다.
_Avoid_: 키와 별개의 서명 문자열·접미사(서명은 키 텍스트 자체다; 2026-10-11 의 "키의 일부가 아니다" 와 collation 제외는 폐기), 값 서명·히스토그램 지문(bind sensitivity 의 값 버킷 — 다른 축)과 혼용.

**타입 변형 플랜 (typed plan)**:
어떤 바인드 타입 서명 하나를 위해 컴파일된 플랜. 모든 바인드 자리가 클라이언트 타입 검사가 정한 기대 도메인으로 컴파일되어 정해지지 않은 타입이 남지 않는다. 값으로부터는 컴파일하지 않는다 — 상수 접기·값 코어션·대입 상수·LIMIT 외의 값 peek 없이 PREPARE 와 같은 시야로 생성한다(D-27583-21).
_Avoid_: 값별 플랜·custom plan(PG 의 값 peek 플랜 — 여기서는 타입만), "바인드 피킹 플랜" 과 혼용, 일반 플랜·generic plan(2026-10-16 폐기 — 타입이 정해지지 않은 플랜은 없다).

**값 타입 자리 (value-typed position)** — 코드 `host_var_compiled_domains`:
문맥이 타입을 정하지 못해 바인드 값의 타입으로 컴파일되는 호스트 변수 자리(`int_col = ?`, `? + ?`, `sum(?)`). 다른 타입의 값이 오면 캐스트하지 않고 그 서명의 플랜으로 다시 컴파일한다. 비교에서 규칙 모듈이 바인드 쪽 목표를 주면 그 비교가 목표 도메인의 파생 자리를 받아 클라이언트가 보내기 전에 한 번 바꿔 채운다(사용자 자리는 묶은 값 그대로). 산술·함수·집계 인자의 값 타입 자리는 값을 그대로 보내고 XASL 의 값 변수(읽을 때 타입 = 서명 타입, 내놓아야 하는 타입 = 소비자 목표)가 서버에서 바꾼다. NULL 값은 열·상수와 비교하는 피연산자에서는 그 자리의 어느 플랜이든 쓰고(비교 결과가 UNKNOWN), NULL 을 빼고 결과 타입을 정하는 인자에서는 그 결과 타입의 값처럼 컴파일된다(D-70).
_Avoid_: 가변 POS·가변 자리(옛 말, 실행 전 확정의 대상), 늦은 바인딩 자리, 값이 플랜을 정한다는 서술(타입만 정한다), 산술·함수 인자의 값 타입 자리를 클라이언트가 캐스트한다는 서술(`return_null_on_function_errors` 의 NULL 답이 바뀐다).

**문맥 타입 자리 (context-typed position)** — 코드 `host_var_expected_domains`:
타입 검사가 문맥(INSERT 대상 컬럼, 문자열·날짜 컬럼과의 비교, 함수 서명)으로 기대 도메인을 정한 호스트 변수 자리. 어떤 타입을 바인드하든 클라이언트가 그 도메인으로 바꿔 보내고, 바꿀 수 없으면 바인드 시점 오류다. develop 과 같다. 예외: 기대 도메인이 CHAR(n)·BIT(n) 이면 VARCHAR·VARBIT 값은 패딩하지 않고 그대로 보낸다 — VARCHAR 값은 뒤쪽 공백까지 비교하므로 CHAR(5) 열의 `'ab   '` 와 VARCHAR `'ab'` 는 같지 않고 CHAR `'ab'` 와는 같다 — 그래서 그 자리의 플랜은 보낸 타입에 따라 둘 중 하나다. 대입 자리는 이 예외가 없다.
_Avoid_: 고정 자리(fixed position, 옛 말), 컴파일 타입 자리.

**대입 자리 (assignment position)**:
바인드 번호의 모든 쓰임이 컬럼에 저장되는 값인 문맥 타입 자리다(INSERT·REPLACE 의 VALUES, UPDATE·MERGE 의 SET, MERGE 의 INSERT 값, ON DUPLICATE KEY UPDATE). 저장이 어차피 컬럼 타입으로 바꾸므로 클라이언트가 바인드 때 컬럼 타입으로 바꿔 보내고(CHAR 는 패딩), 바꿀 수 없으면 바인드 시점 오류다. 그래서 플랜은 하나이고 값 없는 PREPARE 가 만든다. ENUM 컬럼은 대입 자리가 아니다(develop 이 바꾸지 않는다, CUBRIDSUS-9007). 같은 번호가 비교 등 다른 쓰임에도 있으면 대입 자리가 아니다.
_Avoid_: INSERT 자리(UPDATE SET 도 같다), 저장 자리.

**타입 무관 자리 (type-irrelevant position)**:
값이 NULL 인지만 쓰이는 호스트 변수 자리(IS NULL·IS NOT NULL 의 피연산자, ISNULL 의 인자). 값의 타입이 답을 바꾸지 못하므로 서명에 들지 않고, 어떤 타입의 값이든 한 플랜을 쓴다. 그 자리의 모든 출현이 이런 소비자일 때만이다(다시 쓰기가 같은 `?` 를 값이 쓰이는 곳에 복사했으면 값 타입 자리다).
_Avoid_: NVL2 의 첫 인자를 여기에 넣는 것(그 타입이 결과 타입에 들어간다), NULL 자리, 타입 미정 자리(타입이 정해지지 않은 것이 아니라 쓰이지 않는다), 문맥 타입 자리와 혼용(기대 도메인으로 바꾸는 변환이 아니라 NULL 여부만 남긴다).

**선언 타입 (declared type)**:
클라이언트가 바인드 자리에 미리 선언하는 타입(PostgreSQL 의 매개변수 타입, JDBC `setNull` 의 SQL 타입). CUBRID 바인드에는 선언 타입이 없다 — 값의 타입이 곧 바인드의 타입이고, NULL 은 타입이 없다(드라이버와 브로커가 NULL 의 선언 타입을 버린다; 지키는 안은 CBRD-27679). 예외(D-76): develop 이 바인드 시점에 문자열 기대 도메인으로 바꾸는 번호(문자열 문맥에 다시 쓰인 `?:N`, 뷰 병합이 바깥 문자열 연결에 복사한 `?`)의 NULL 은 그 문자열 타입의 NULL 이다 — develop 의 `tp_value_cast_preserve_domain` 이 NULL 에만 타입을 찍기 때문이다.
_Avoid_: 기대 도메인(타입 검사가 문맥으로 정한 것)과 혼용, 값 타입(값이 지닌 타입)과 혼용, NULL 에 타입이 있다는 서술.

**선언 타입이 있는 NULL (declared-type NULL)**:
드라이버가 선언 타입과 함께 보내는 NULL 바인드다(JDBC `setNull (i, sqlType)` 의 SQL 타입, `cci_bind_param` 에 값 없이 넘긴 u_type). CBRD-27679 가 드라이버에서 엔진까지 이 타입을 지키면, 같은 타입 값과 같은 바인드 타입 서명을 쓴다.
_Avoid_: 타입이 붙은 NULL, 타입 있는 NULL(`CAST (NULL AS T)` 와 혼동)

**타입만 보이는 컴파일 (types-only compilation)**:
한 바인드 타입 서명의 플랜을 만드는 컴파일. 바인드 값의 타입은 보이지만(값 타입 자리의 타입, 규칙 모듈의 비교 결정) 값은 보이지 않는다 — SELECT 는 값의 타입 헤더만 가진 NULL 을 묶고 컴파일하고, 값은 컴파일 뒤에 묶는다. 타입으로 캐시되는 플랜에 값이 들어가면 같은 타입의 다른 값이 그 플랜을 쓰기 때문이다.
_Avoid_: 값을 묶고 컴파일(develop 의 bind-first — `pt_coerce_value` 가 값을 바꾸는 값 굽기), 바인드 피킹 컴파일(선택도에만 값을 쓰는 다른 축).

**파생 자리 (derived position)**:
한 호스트 변수가 두 자리에서 서로 다른 기대 도메인을 요구할 때(옵티마이저 전이 항, 파생 테이블로 복사된 항, `?:0` 재사용) 뷰 변환·옵티마이저 재작성이 끝난 뒤의 클라이언트 단계가 두 번째 자리에 주는, 자동 파라미터처럼 뒤 번호가 붙는 호스트 변수 자리(2026-10-19 D-76: 번호의 도메인은 타입 검사가 남긴 develop 의 마지막 쓰기이고 — `?:0` 재사용에서 값 타입 첫 노드 뒤의 문자열 문맥 쓰기는 번호 자체의 도메인이 되어 파생 자리를 만들지 않는다; 값의 타입이 그 도메인과 다르면 바꾼 값으로 한 번 더 컴파일한다 — 규칙 캐스트와 옵티마이저 복사본만 파생 자리다)(2026-10-16: 파생 자리를 주는 것은 타입 검사가 아니다. 2026-10-22 정정: 재작성 뒤 상수 접기를 위해 타입 검사가 한 번 더 돌므로 복사된 항도 타입 검사를 지난다 — 복사본의 `CAST (? AS T)` 는 그때 사용자 자리의 기대 도메인을 T 로 정해 원래 항까지 바꾼 값을 읽게 한다). 값 타입 자리의 비교가 바인드 쪽을 바꾸기로 한 경우(규칙 캐스트)도 2026-10-17 부터 사용자 자리가 아니라 그 비교의 파생 자리다 — 사용자 자리는 늘 묶은 값 그대로이고, XASL 생성 안에서 뒤늦게 같은 호스트 변수를 가리키게 되는 자리(MERGE 의 INSERT 값)가 원래 값을 읽는다. 늘 문맥 타입 자리다. 클라이언트가 사용자 값을 그 도메인으로 바꿔 채워 보내고, SQL PREPARE/EXECUTE 는 PREPARE 정보에 원본 번호와 기대 도메인을 실어 EXECUTE 가 채운다.
_Avoid_: 바인드 변환 자리·`BIND_CONVERSION`(뼈대 1차의 서버 변환 자리, 폐기), POS 참조(옛 말), 서버가 채운다는 서술, "타입 검사가 만든다"는 서술(2026-10-16 이전 정의).

**바인드 복사본 (bind copy)**:
옵티마이저 재작성(등식 축약의 상수 전파, 전이 항, 파생 테이블로 밀어 넣은 항)이 같은 `?` 를 다른 항이나 SELECT 목록의 상수 표시에 옮겨 놓은 출현. 원래 쓰임이 읽는 값을 그대로 읽는다 — 원래 쓰임이 바인드를 어떤 도메인으로 바꿔 읽으면(규칙 캐스트의 목표, 문맥 타입 자리의 도메인) 복사본은 그 도메인의 파생 자리를 읽고, 바꾸지 않으면, 복사본이 놓인 문맥이 형을 주는 경우(`SUBSTR` 의 위치 인자는 INTEGER) 그 형의 파생 자리를, 아니면 사용자 자리를 읽는다(CBRD-28563). 복사본은 사용자 자리의 종류(문맥 타입·값 타입)를 정하지 않는다. CHAR 열과의 등식에서 문자열 바인드의 복사본은 열 길이로 채운 CHAR(n) 값을 읽는다 — 원래 비교가 CHAR 비교이기 때문이며, 그 파생 자리는 VARCHAR 값도 클라이언트가 CHAR(n) 으로 바꿔 채운다(사용자 자리는 VARCHAR 를 그대로 보낸다). 원래 쓰임의 요구를 알 수 없는 컴파일에서는 복사본을 만들지 않는다(CBRD-27583 그릴링 2026-10-23).
_Avoid_: 복사본에 `CAST (? AS T)` 를 씌운다는 서술(타입 검사가 그 CAST 로 사용자 자리를 바꾼다), 복사본이 새 자리의 비교 규칙으로 타입을 받는다는 서술(축약 전과 답이 달라진다), 열의 선언 타입으로 바꾼다는 서술(원래 쓰임이 바꾸지 않는 값을 바꾸다 바인드 시점 오류가 난다).

**스텝 프로그램 (step program)**:
CBRD-27215 가 더한, 서버가 XASL 클론의 첫 평가에서 식 트리를 번역해 만드는 스텝 열(`EXPR_PROG`). CBRD-27583 부터는 노드의 결정 필드와 regu 도메인만 읽어 번역하는 "낮추기" 이고 타입 결정이 아니다: 프로그램 자체의 바인드 타입 서명·재컴파일은 없고, 해석기와 같은 필드를 읽어 같은 답을 낸다.
_Avoid_: 프로그램이 타입을 정한다는 서술, 프로그램만의 서명.

**세션변수 문장 (session variable statement)**:
세션변수(`@a`)를 읽거나 대입하는 문장. 플랜을 캐시하지 않고 실행마다 컴파일한다(CBRD-27583 사양 변경 10, 2026-10-16). 컴파일은 세션의 고정 타입을 변수마다 한 번 묻는다.
_Avoid_: 세션변수 타입을 캐시 키에 찍는다는 서술(폐기안), 실행마다 타입을 다시 묻는다는 서술(폐기안).

**문장의 세션변수 타입 (statement session variable type)**:
한 문장 안에서 세션변수가 갖는 하나의 타입(문자열은 codeset 까지). 문장이 그 변수에 대입하면 대입 식의 타입이고, 아니면 컴파일 때의 세션 값 타입이다. 별도의 SET 문장은 타입을 바꿀 수 있고, NULL 은 타입을 주지도 받지도 않는다(CBRD-27583 D-40).
_Avoid_: 세션 변수의 고정 타입·"처음 대입된 값의 타입을 DROP 까지 지킨다"(2026-10-16 안, D-40 으로 폐기), 세션 변수 deprecate(별도 제안), 한 문장 안에서 대입마다 타입이 바뀐다는 서술(develop 의 동작, 이 이슈에서 오류).

**floating point numeric** — 코드 `tp_domain_resolve_default (DB_TYPE_NUMERIC)` = `tp_Numeric_domain` = NUMERIC(`DB_DEFAULT_NUMERIC_PRECISION` 40, 0):
자릿수(precision/scale)가 정해지지 않은 NUMERIC 도메인. 값이 자기 자릿수를 지니고(저장 길이는 값 머리의 바이트 수, 스트림 길이 17 고정) 도메인은 "NUMERIC"만 말한다. 사용자가 선언할 수 있는 최대 자릿수는 38(`DB_MAX_FIXED_NUMERIC_PRECISION`)이라 40은 선언된 열·CAST 에 나타나지 않는 표식이다. 산술 결과·SUM/AVG 누산·해시 키의 기본(CBRD-27575)·`TYPEOF` 의 'numeric' 표기가 이 도메인이고, CBRD-27583 부터 값 타입 자리에 바인드된 NUMERIC 의 컴파일 도메인도 이것이다(D-58: 서명은 타입만 들므로 첫 값의 자릿수로 플랜을 굳히면 다음 값이 잘린다).
_Avoid_: NUMERIC(-1)·`TP_FLOATING_PRECISION_VALUE` 의 NUMERIC(그 표식은 문자열·비트열의 것이다 — `tp_domain_match` 가 NUMERIC 은 정확 일치만, `tp_domain_disk_size` 가 NUMERIC 의 -1 을 assert, `tp_domain_check` 의 floating 허용은 CHAR/BIT 길이 검사), "정밀도 40 의 고정 NUMERIC" 이라는 서술, NUMERIC(38,x) 와 혼용.

**컴파일 오류 (compile error)**:
파싱, 타입 검사, XASL 생성이 문장 텍스트와 바인드의 타입만 보고 내는 오류. 코드는 -493(Syntax:) 과 -494(Semantic:) 이고, 리터럴로 쓴 타입 오류도 여기에 속한다.
_Avoid_: "semantic check 오류"(의미 검사 단계 이름이지만 타입 검사와 XASL 생성의 오류도 -494 로 나온다), 의미 오류.

**바인드 시점 오류 (bind-time error)**:
클라이언트가 바인드 값을 그 자리의 기대 도메인으로 바꾸다 실패한 오류. 서버에 보내기 전에 나므로 행이 없거나 그 항에 닿지 않아도 난다. 문구는 몇 번째 자리인지와 값의 타입을 적고 값 자체는 적지 않는다(CBRD-27583 D-63).
_Avoid_: 실행 오류로 서술(서버에 가기 전이다), 컴파일 오류로 서술(문장이 아니라 값의 실패다).

**실행 오류 (execution error)**:
서버가 어떤 값을 계산하는 행에서 내는 오류. 그 행이나 가지에 닿지 않으면 나지 않고, 오류마다 고유 코드(-181, -1118, -1384 등)를 쓴다.
_Avoid_: 런타임 오류(바인드 시점 오류와 섞인다), 실행 전 오류(CBRD-27510 이 넣은 로드 시점 보고 — CBRD-27583 이 없앤다).

**미확정 도메인 오류 (unresolved-domain error)** — 코드 `ER_QPROC_DOMAIN_UNRESOLVED`(-1383), `domain_unresolved_error`:
컴파일이 도메인·collation·비교를 정해 싣지 않은 자리에 실행이 닿았을 때 서버가 내는 오류. 컴파일이 모든 자리를 정한다는 원칙이 깨졌다는 표시이며, 재컴파일을 일으키지 않는다(CBRD-27817).
_Avoid_: 대비 갈래(값의 타입이나 collation 으로 대신 처리해 조용히 넘어가는 행 경로 — 이 오류와 다르다), `ER_QPROC_INVALID_XASLNODE`(-452) 재사용(CAS·db_vdb 가 받으면 조용히 재컴파일한다).

### 바인드 값과 캐시된 플랜 (CBRD-27582, PR 8176 리뷰 그릴링 2026-10-16)

**bind-peeking**:
바인드 값 없이 PREPARE 때 고른 플랜을, 값이 주어진 실행에서 그 값의 선택도로 다시 고르는 것. 값은 플랜 선택에만 쓰이고 플랜 안에 상수로 남지 않는다. 값이 상수로 접혀 남으면, 같은 문장 텍스트로 캐시를 함께 쓰는 모든 실행이 그 값에 묶이는 결함이 된다.
_Avoid_: 첫 실행 재계획, bind-peek replan, `hostvar_peeking`(LIKE 재컴파일 파라미터와 혼동), peek 값(리스트 튜플을 가리키는 값과 혼동).

### 온디스크 바이트오더 조사 (CBRD-27366)

**고정 LE 전환 (fixed little-endian)**:
온디스크 정수 표현을 플랫폼과 무관하게 little-endian 하나로 못박는 포맷 변경이다. 볼륨을 기록한 기계의 바이트오더를 따르는 host-native와 다르며, 어느 시점에도 두 바이트오더를 동시에 지원하지 않는다.
_Avoid_: native 바이트오더(host-native와 혼동), 엔디안 지원

**이중 지원 (dual-format support)**:
하나의 바이너리가 구 BE 볼륨과 신 LE 볼륨을 함께 읽는 상태로, 마이그레이션 창에서만 나타날 수 있는 과도 상태다. 설계 목표가 아니며 레코드 언패킹 hot path에 런타임 분기를 수반한다.
_Avoid_: 하위 호환, 엔디안 중립

### MVCC 레코드 헤더 조사 (CBRD-27368)

**헤더 고정화 (fixed-size MVCC header)**:
가변 8~32B인 MVCC 레코드 헤더를 플래그와 무관하게 한 크기(제안된 값은 32B)로 못박는 포맷 변경이다. 온디스크 포맷과 WAL(undo 이미지)을 동시에 바꾸므로 `disk_compatibility_level` 인상과 마이그레이션을 수반한다.
_Avoid_: 헤더 크기 계산 호이스팅(포맷 무관한 코드 변경과 혼동), 레이아웃 현대화(세 제안을 뭉뚱그림)

**vacuum 헤더 축소 (vacuum header shrink)**:
vacuum이 전역 가시 레코드의 INSID·PREV_VERSION 플래그를 끄고 페이로드를 좌측으로 옮겨 레코드 길이 자체를 줄이는 동작이다. 현행 엔진이 이미 수행하며 home 레코드를 8B 하한까지 내린다. REC_BIGONE(오버플로)은 의도적 예외로 32B에 고정된다.
_Avoid_: 플래그만 끄는 것(길이가 실제로 줄어듦), 최소 헤더 비율 상향(이미 달성된 상태를 미달성처럼 부름)

**헤더 크기 계산 호이스팅 (header-size hoisting)**:
헤더 크기를 레코드당 한 번만 구해 재사용하도록 코드를 바꾸는 최적화다. 현행은 속성 접근 매크로가 레코드당 O(속성 수)회 `or_header_size()`를 아웃오브라인 호출하며 매번 다시 계산한다. 온디스크 포맷과 무관하다.
_Avoid_: 헤더 고정화(포맷 변경을 수반함), 헤더 크기 룩업 제거(룩업 자체가 아니라 반복 호출이 대상)

**회수 공간 재사용 (reclaimed-space reuse)**:
헤더 축소로 페이지 안에 생긴 여유가 값을 갖기 위한 조건 — 이후 INSERT가 그 페이지를 다시 쓰는 것이다. OID가 물리 주소라 기존 레코드는 옮길 수 없으므로, 사후 축소는 힙 페이지 수를 줄이지 않고 이미 적재된 데이터의 풀스캔 I/O도 줄이지 않는다.
_Avoid_: 축소 가능 바이트를 곧바로 스캔량 감소로 환산, 공간 이득과 스캔 이득을 같은 지표로 취급

**OR 레이어 (OR layer)**:
`OR_GET_*`/`OR_PUT_*` 매크로와 그 위의 `or_pack_*`/`or_unpack_*` 함수군이 이루는 단일 직렬화 계층으로, 바이트오더 결정 하나가 디스크 레코드와 클라이언트-서버 와이어 프로토콜을 함께 지배한다. 반면 슬롯 페이지·볼륨·로그·btree 노드 헤더는 이 계층을 타지 않는 native 구조체다.
_Avoid_: 온디스크 포맷(디스크 전용이라는 오해를 부름), 레코드 포맷

### 락 대기 시간 (CBRD-27486)

**트랜잭션 대기 시간 (transaction wait time)**:
클라이언트가 정한 lock·page latch 대기 시간(`lock_timeout` 파라미터, `SET TRANSACTION LOCK TIMEOUT`)으로, `LOG_TDES.wait_msecs` 하나에 산다. 커밋해도 바뀌지 않아 접속 동안 유지되며, 그 트랜잭션의 형제 스레드가 모두 읽는다.
_Avoid_: 세션 lock_timeout(파라미터 이름과 혼동), 스레드 대기 시간

**스레드 대기 시간 (thread wait override)**:
엔진이 한 스레드의 몇 호출 동안만 트랜잭션 대기 시간 대신 쓰게 하는 대기 시간(무한 대기 -1, 오류 없는 no-wait -2 등)으로, 그 스레드만 읽는다. 없으면 스레드는 트랜잭션 대기 시간으로 기다린다.
_Avoid_: tdes 임시값, tdes 에 여는 저장/복원 창

**형제 스레드 (sibling threads)**:
같은 tran_index 로 한 트랜잭션을 함께 실행하는 스레드들 — 요청 스레드와 그 PX·정렬·히스토그램 워커, 그리고 시스템 트랜잭션(tran 0)의 tdes 를 함께 쓰는 데몬들. 트랜잭션 대기 시간을 공유하므로 누가 그 값을 잠시 바꾸면 나머지에게 보인다.
_Avoid_: 워커(데몬 포함 여부가 흐려짐), 자식 스레드(상속 방향을 말할 때만 부모 스레드를 쓴다)

### 병렬 실행과 system operation (CBRD-27492)

**문장 단위 sysop (statement-level system operation)**:
엔진이 한 문장의 원자성을 위해 `xtran_server_start_topop`으로 열어 그 문장이 끝날 때까지 쥐는 sysop이다. 저장 계층이 한 호출 안에서 잠깐 여닫는 내부 sysop(temp 파일 생성·확장 등)과 구분하며, 둘 다 형제 스레드가 공유하는 트랜잭션의 sysop 스택에 쌓인다.
_Avoid_: topop(두 종류를 다 가리킴)

**PL 재진입 (PL re-entry)**:
저장 프로시저를 부른 스레드가 sysop을 쥔 채 그 프로시저를 기다리는 동안, 같은 트랜잭션의 다른 스레드(프로시저 안의 SQL을 받아 도는 요청 스레드 등)가 그 sysop에 소유자 자격으로 들어가는 것이다. 들어간 스레드는 소유자와 같게 취급되므로 병렬 워커를 띄우지 않는다(CBRD-27938). 형제 워커가 내부 sysop을 잠깐 쥔 것은 PL 재진입이 아니다.
_Avoid_: 재진입(소유자 자신의 중첩 sysop과 혼동)

### 인덱스 빌드 정렬과 임시 볼륨 I/O (CBRD-27625~27627, 그릴링 2026-10-14·11-05, xmilex-git/workspace#435)

**임시 용도 볼륨 (temporary-purpose volume)**:
임시 데이터만 담고 장애 복구가 그 내용을 쓰지 않는 볼륨이다. 두 종류가 있다 — 서버가 필요할 때 자동으로 만들고 재시작 때 지우는 임시 볼륨, 그리고 미리 만들어 두고 재시작 때 비워 다시 쓰는 영구 임시 볼륨(`addvoldb -p temp`). 페이지 버퍼가 "임시 페이지"로 다루는 페이지는 이 두 종류에 놓인 페이지다.
_Avoid_: 임시 볼륨(자동 생성분만 가리키는 좁은 말), temp 파일(볼륨 안의 파일 단위와 혼동)

**즉시 내림 (write-through)**:
페이지를 다 채운 스레드가 그 페이지를 놓기 전에 직접 OS로 써서 깨끗한 상태로 만드는 것이다. 내구성 보장(fsync)은 포함하지 않는다. no-logging 인덱스 빌드의 리프 구축 워커와 인덱스 빌드 정렬 워커가 이렇게 쓴다. 쓰지 않고 버퍼에서 지우는 질의 정렬의 "읽고 버리기"(CBRD-27787)와는 반대 정책이다.
_Avoid_: flush(데몬의 victim 쓰기와 혼동), sync(fsync와 혼동)

### 페이지 복사 스캔과 문장 내 변경 (CBRD-27041, CBRD-27590 그릴링 2026-10-11)

**페이지 복사 스캔 (cached scan)**:
래치 유지 스캔이 아닌 순차 힙 스캔이 페이지에 처음 들어갈 때 그 페이지를 통째로 복사해 두고, 그 페이지의 나머지 행을 복사본에서 읽는 읽기 방식이다(CBRD-27041; 조인의 안쪽 스캔까지는 CBRD-27926). 안쪽 스캔은 다음 바깥 행에서 다시 시작할 때 이전 복사본을 버린다. bitmap heap scan의 힙 단계도 블록의 가장 안쪽 스캔이 아니면 표시된 행이 있는 페이지를 이렇게 한 번 복사해 두고, 스냅샷이 보는 REC_HOME 행을 복사본에서 읽는다. 그 밖의 행(스냅샷 이후 바뀐 행, 다른 페이지로 옮겨진 행)은 그 행만 힙에서 다시 찾는다(CBRD-28805). 페이지 래치를 쥔 채 행을 읽는 래치 유지 스캔, 행마다 페이지를 다시 잡아 그 행만 복사하는 COPY 읽기와 구분한다.
_Avoid_: 페이지 캐시, fixed scan(래치를 쥐는 방식과 혼동)

**래치 유지 스캔 (fixed scan)**:
순차 힙 스캔이 페이지 래치를 쥔 채 그 페이지의 행을 차례로 읽고, 다음 페이지로 넘어가거나 스캔이 끝날 때 래치를 놓는 읽기 방식이다. 조인 스캔 사슬에서는 가장 안쪽 스캔만 이렇게 읽고, 첫 일치에서 멈춘 경우를 포함해 바깥 단계로 제어가 넘어가기 전에 래치를 놓는다(CBRD-27926). 바깥에 인덱스 스캔이 있어도 그렇다.
_Avoid_: 고정 스캔, 래치 캐시

**페이지를 놓았다 다시 잡기 (ordered-fix let-go)**:
스레드가 페이지를 쥔 채 순서상 그보다 앞선 페이지(클래스 레코드가 있는 페이지 등)를 잡으려는데 바로 잡지 못할 때, 쥔 페이지를 놓고 앞선 페이지를 기다려 잡은 뒤 놓았던 페이지를 다시 잡는 것이다. 그 사이 다른 세션이 페이지를 바꿀 수 있고, 페이지가 버퍼의 다른 자리에 다시 올라올 수 있다. 그래서 놓기 전에 페이지 안을 가리키던 것(PEEK 레코드, 그 레코드에서 읽은 값, 배치의 행)은 페이지가 같은 자리에 같은 LSA로 돌아왔을 때만 그대로 쓸 수 있다(CBRD-29127). LSA만 같다는 것은 그 조건이 아니다.
_Avoid_: 페이지가 바뀌었다(LSA만 보는 표현), refix(다시 잡는 쪽만 가리킴)

**리프에서 받는 커버링 스캔 (covered visit)**:
커버링 인덱스 스캔이 리프에서 키를 고르는 자리에서 그 행을 블록에 바로 넘기는 읽기 방식이다(CBRD-28031). 블록이 가장 안쪽 스캔에 페이지를 쥐게 하는 판정은 래치 유지 스캔과 하나이고, 그 스캔이 순차 힙 스캔이면 힙 페이지를, 커버링 인덱스 스캔이면 리프를 쥐고, 키 순서로 힙을 찾는 인덱스 스캔은 행과 행 사이에 힙 페이지를 쥐지 않는다(CBRD-28689). 스캔 노드에 메모이즈가 붙어 있어도 쓰며, 기억해 두지 않은 키의 행은 넘기는 자리에서 저장한다. 그 판정에 들지 못한 커버링 스캔(페이지 복사 스캔이 될 자리이거나 둘 다 아닌 자리)은 키를 커버링 리스트(스캔의 임시 리스트)에 복사해 두고 래치를 놓은 뒤 다시 읽는다.
_Avoid_: 직접 평가, 리스트 생략

**MVCC 미사용 클래스 (MVCC-disabled class)**:
행에 버전을 두지 않고 그 자리에서 고치는 시스템 클래스다. root 클래스, `_db_serial`, `_db_collation`, `db_ha_apply_info`가 해당한다. 이 클래스의 행은 스냅샷과 관계없이 읽는 순간의 값으로 보이므로, 시리얼 `NEXT_VALUE`처럼 트랜잭션 끝을 기다리지 않는 변경이 같은 문장의 뒤이은 읽기에 바로 보여야 한다(CBRD-28684).
_Avoid_: 비MVCC 테이블(일반 테이블은 모두 MVCC), non-transactional class

**문장 내 변경 (in-statement change)**:
한 문장이 실행 도중 SP나 시리얼 `NEXT_VALUE`를 통해 자기 트랜잭션으로 행을 바꾸는 일이다. CUBRID MVCC에는 문장 경계가 없어 자기 트랜잭션의 변경이 즉시 보이므로, 같은 문장의 스캔이 아직 읽지 않은 행에 영향을 준다.
_Avoid_: 자기 변경, self-update, Halloween(UPDATE 대상 재방문 문제와 혼동)

**읽는 시점 의미 (read-time visibility)**:
문장 내 변경으로 바뀐 행이, 스캔이 그 행을 읽는 시점의 내용으로 보이는 것이다. 선행·안쪽, 힙·인덱스(커버링 인덱스 포함) 같은 접근 경로와 행의 페이지 배치에 따라 달라지지 않는다. 결과는 힙 안의 행 순서에는 따른다: 이미 읽은 행이 나중에 바뀌면 그 변경은 그 스캔에 보이지 않는다(CBRD-27590 Q1). 커버링 인덱스 읽기는 미리 모은 키를 돌려주어 CBRD-27041 이전부터 이 의미를 어겼고, CBRD-27590에서 함께 맞췄다. `db_serial` 뷰는 이 의미 대신 문장 시작 시리얼 값을 돌려준다(ADR 0085).
_Avoid_: 문장 시작 스냅샷, statement-level snapshot(PostgreSQL의 command id 의미)

**문장 시작 시리얼 값 (statement-start serial value)**:
`db_serial` 뷰의 `current_val`이 돌려주는 값으로, 바깥 질의가 행을 읽기 전에 뷰가 결과를 만들 때의 시리얼 현재 값이다(CBRD-28127부터, 2026-12-07 스펙으로 확정). 같은 문장이 부른 `NEXT_VALUE`는 이 값에 보이지 않고, 행의 페이지 배치나 질의 모양에 따라 달라지지 않는다. `_db_serial` 클래스를 직접 읽을 때는 읽는 시점 의미를 따른다.
_Avoid_: 옛 값·stale 값(결함이 아니라 정해진 의미), 문장 시작 스냅샷(MVCC 스냅샷과 무관)

### trace 정확성 전수조사 (그릴링 2026-10-11)

**11.5 시작 지점 (guava start point)**:
release/11.4 분기 직후 develop의 버전을 11.5.0으로 올린 커밋 `91be5b11f`(CBRD-26049)의 엔진이다. 병렬 실행, hash join, subquery unnest, 히스토그램이 들어오기 전의 비교 기준이다.
_Avoid_: 11.4(별도 릴리스 브랜치), guava base

**trace 진실값 (trace ground truth)**:
한 질의 실행 동안 서버 전역 성능 카운터(statdump)가 늘어난 양과, 같은 조건으로 센 SQL COUNT 결과다. 클라이언트 콜백 요청이 없는 문장에만 쓴다: 그런 요청도 statdump는 세지만 trace 집계 범위 밖이다. trace 숫자의 정오는 같은 빌드 안에서 이것과 맞는지로 판정하며, 전역 카운터 자체도 빠뜨리는 경로가 없는지 감사 대상이다.
_Avoid_: 옛 빌드 값, 기대값(빌드 간 차이와 혼동)

**trace 집계 범위 (trace counting scope)**:
trace 숫자에 더해지는 일의 범위로, trace 중인 문장의 실행(그 병렬 워커와, 그 문장이 trace를 켠 채 실행하는 SQL 포함)이 한 일이다. 같은 트랜잭션이어도 클라이언트가 콜백을 처리하며 보내는 요청(실행 권한 전환, 저장 함수 안 SQL의 준비·결과 조회)은 들어가지 않는다(CBRD-27604, 그릴링 2026-10-19).
_Avoid_: 트랜잭션 전체(콜백 요청까지 넣는 옛 범위), 세션 통계 범위(@collect_exec_stats가 세는 범위와 혼동)

**빌드 간 차이 (cross-build difference)**:
11.5 시작 지점과 현재 빌드가 같은 계획으로 낸 trace 숫자의 차이다. 저장소 변경으로도 정당하게 생기므로 결함 판정이 아니라 원인을 좇는 단서로만 쓴다.
_Avoid_: 회귀(판정을 내포)

**병렬 trace 표기 (parallel trace notation)**:
병렬로 실행된 연산의 trace에서 바깥 줄은 모든 워커를 합친 값(횟수는 합계, 시간은 경과 시간)을, 그 아래 `(parallel workers: N, ...)` 괄호 줄은 워커별 값의 `min..max` 범위를 보이는 표기다.
_Avoid_: 워커 평균, 리더 몫

### GROUP BY 정렬 생략의 병렬 실행 (CBRD-27664 그릴링 2026-10-19)

**GROUP BY 정렬 생략 (GROUP BY skip)**:
인덱스 키 순서가 GROUP BY 키 순서를 덮을 때, 정렬 없이 인덱스 순서로 읽힌 행에서 연속한 같은 키를 한 그룹으로 집계하는 실행 방식이다. 플랜에는 `skip GROUP BY`로 표시된다.
_Avoid_: 스킵 스캔·loose index scan(인덱스 스킵 스캔과 혼동), group by nosort(정렬만 빠지는 다른 경로로 오해)

**늦은 합류 overflow 도움 (late-joiner overflow help)**:
병렬 인덱스 스캔에서 leaf 페이지 공급이 끝난 워커가, 다른 워커가 읽고 있는 키 하나의 OID overflow 페이지 체인을 나눠 읽는 단계다. 이 단계에서 읽는 키는 그 워커가 앞서 읽은 키보다 작을 수 있어, 워커 하나의 출력은 키 순서를 보장하지 않는다.
_Avoid_: work stealing(일반 작업 분배와 혼동), leaf 순서 배분(이 단계를 빠뜨린 설명)

**스캔 중 그룹 집계 (in-scan group aggregation)**:
GROUP BY 정렬 생략에서 스캔이 내놓는 행마다 그룹 키가 바뀌었는지만 보고 바로 집계하는 방식이다. 행을 임시 리스트에 썼다가 다시 읽는 단계가 없다.
_Avoid_: 스트리밍 집계(해시 그룹바이의 스캔 중 집계와 혼동), groupby index 후처리(옛 방식)

**부분 집계 런 (partial-aggregate run)**:
병렬 GROUP BY 정렬 생략에서 워커 하나가 내는, 키 오름차순이 보장되는 부분 집계 결과의 연속 구간이다. 키가 직전보다 작아지면 새 런이 시작되며, 리더는 모든 런을 키 순서로 병합해 같은 키의 상태를 합친다.
_Avoid_: 워커 리스트(워커 하나의 출력 전체와 혼동), partial list(해시 그룹바이의 축출 리스트와 혼동)

**인덱스 MIN/MAX 최적화 (index-optimized MIN/MAX)**:
WHERE 없는 단일 테이블 MIN/MAX를 행을 읽지 않고, 그 컬럼이 첫 키인 인덱스의 양 끝 키로 구하는 실행 방식이다. 파티션 테이블은 파티션마다 구한 값을 하나로 합친다.
_Avoid_: MIN/MAX 인덱스 경계 스캔(WHERE가 있을 때 인덱스 스캔의 첫 행에서 멈추는 방식과 혼동), 집계 최적화(COUNT(*) 통계 최적화까지 포함)

**키 레코드 (key record)**:
B-tree에서 키 값 하나와 그 키의 OID 전부(leaf 레코드에 든 것과 overflow 페이지 체인에 든 것)를 묶은 단위다. GROUP BY 정렬 생략에서 그룹 경계는 키 레코드가 바뀔 때만 생길 수 있으므로, 그룹 키 확인은 키 레코드마다 한 번 한다.
_Avoid_: leaf 레코드(overflow OID를 빠뜨림), 키(값 자체와 혼동)

**키 레코드 시작 표시 (key-start marker)**:
B-tree가 OID 버퍼나 covering list 배치를 채우면서 새 키 레코드가 시작되는 위치에 남기는 표시다. 배치 경계에서 잘렸다가 이어지는 키에는 남기지 않는다. scan_manager가 이 표시를 행에 실어 executor의 스캔 중 그룹 집계에 넘긴다.
_Avoid_: 키 변경 플래그(값 비교로 알아낸 변화와 혼동)

**읽는 순서 의존 값 (read-order-dependent value)**:
그룹의 정합성(어떤 행이 어느 그룹에 속하는가)과 무관하게, 그룹 안의 행을 읽는 순서에 따라 달라지는 출력 값이다. 집계하지 않은 비키 컬럼의 값, JSON 집계의 원소 순서, 실수 합의 끝자리가 여기에 든다. 병렬과 직렬에서 달라도 결함이 아니다.
_Avoid_: 비결정적 결과(그룹 키나 그룹 수가 달라지는 결함과 혼동)

### 병렬 인덱스 스캔 판정 (PR 8206 리뷰 그릴링 2026-10-20)

**MRO (다중 범위 최적화, multi-range optimization)**:
`IN` 같은 여러 키 범위에 `ORDER BY ... LIMIT`가 붙은 질의에서, 인덱스가 범위마다 상위 N개만 읽어 정렬된 상위 N을 바로 만드는 실행 방식이다. trace의 스캔 줄에 `mro: true`로 표시된다.
_Avoid_: 다중 범위 스캔(MRO가 아닌 일반 key list 스캔과 혼동), top-N 정렬(정렬 노드의 최적화와 혼동)

**병렬 인덱스 스캔 선택도 게이트 (parallel index scan selectivity gate)**:
옵티마이저가 조건 선택도와 인덱스 페이지 수의 곱을 기준값 `parallel_index_scan_page_threshold`와 비교해, 작으면 그 인덱스 스캔을 병렬 대상에서 빼는 판정이다. `PARALLEL(n)` 힌트는 이 판정을 건너뛰므로, 좁은 범위로 다른 직렬 조건을 확인하는 TC는 힌트를 붙여야 그 조건만 남는다.
_Avoid_: 페이지 임계값(서버가 실행 때 인덱스 전체 크기로 다시 거르는 판정과 혼동)

### 집합 연산·VALUES 의 NULL 열 타입 (CBRD-27668 그릴링 2026-10-20)

**타입 없는 NULL (untyped NULL)**:
`null` 리터럴처럼 자기 타입이 없는 NULL 이다. VALUES 행, 집합 연산 가지, 재귀 CTE 부분의 열 자리에서 열 타입을 정하지 않고, 열 타입은 NULL 이 아닌 쪽이 정한다(ADR 0030).
_Avoid_: NULL 값(타입 있는 NULL 과 구분이 안 됨), NULL 타입 열(모든 행이 NULL 인 열과 혼동)

**타입 있는 NULL (typed NULL)**:
`CAST(NULL AS T)` 처럼 사용자가 타입 T 를 붙인 NULL 이다. 위 열 자리에서는 T 타입 값으로 취급되어 열 타입을 정하는 데 참여한다.
_Avoid_: 캐스트된 NULL(의미 검사가 넣은 캐스트와 혼동), 타입 없는 NULL

### 힙 페이지를 읽는 순서 (CBRD-27723 그릴링 2026-10-21)

**체인 순서 스캔 (chain-order heap scan)**:
heap 페이지를 앞 페이지에 적힌 다음 페이지 링크를 따라 읽는 스캔이다. 직렬 힙 스캔이 이 방식이고, 다음 페이지를 잡을 때까지 지금 페이지를 놓지 않아야 다음 페이지가 해제되지 않는다.
_Avoid_: 순차 스캔(병렬 힙 스캔도 순차 접근이라 구분이 안 됨)

**sector-based heap scan (섹터 기반 힙 스캔)**:
스캔을 열 때 스냅샷을 잡은 뒤 모아 둔 heap 파일의 데이터 페이지 목록(페이지 비트맵)을 파일 순서로 읽는 스캔이다. 질의 실행기가 여는 순방향 힙 스캔은 병렬이든 직렬이든 모두 이 방식이고, 같은 목록의 페이지 수로 병렬 여부를 정한다(CBRD-28043). 통계 샘플링도 이 방식이다. 스냅샷이 없는 클래스, 레코드 정보 스캔, grouped 스캔은 체인 순서 스캔으로 읽는다. 목록에 있던 페이지는 읽기 전에 해제되거나 파일 테이블 페이지로 다시 쓰일 수 있고, 힙 페이지가 아니게 된 그런 페이지는 건너뛴다.
_Avoid_: 비트맵 스캔(인덱스 비트맵 스캔과 혼동), 페이지 목록 순서 스캔(이전 이름)

### 병렬 인덱스 스캔의 리프 배분 (CBRD-27737 그릴링 2026-10-26)

**마지막으로 넘긴 리프 (last dispatched leaf)**:
병렬 인덱스 스캔에서 리프 배분기가 가장 최근에 워커에게 넘긴 리프 페이지다. 그 워커가 페이지를 놓은 뒤에도 배분기는 이 리프의 위치·LSA·마지막 키를 기억하며, 다음 리프로 가는 링크는 이 리프가 바뀌지 않았을 때만 믿는다.
_Avoid_: 현재 리프(`m_current_leaf_vpid`는 다음에 넘길 리프를 가리킴), resume key(직렬 스캔의 `cur_key`와 혼동)

**리프를 놓는 워커 (leaf-releasing worker)**:
병렬 인덱스 스캔에서, 블록이 행마다 다른 스캔이나 문장을 시작할 때(조인의 바깥 스캔, 상관 부질의, 저장 함수 호출) 받은 리프의 남은 키를 한 번에 읽고 리프를 놓은 뒤에 행을 넘기는 워커다(CBRD-28426). 이 스캔의 배분기는 오름차순에서도 마지막으로 넘긴 리프의 LSA 로 다음 링크를 확인한다. 행마다 시작하는 것이 없는 블록의 워커는 리프를 쥔 채 행을 넘긴다.
_Avoid_: 직렬 전환(스캔은 병렬로 남음), yield(리프를 놓았다가 같은 리프로 돌아오지 않음)

**저장한 리프부터 키 찾기 (locate key from saved leaf)**:
스캔이 놓았던 리프와 그 키를 다시 잡을 때, 리프가 그대로면 그 자리에서 잇고, 바뀌었으면 같은 리프에서 키를 찾고, 거기도 없으면 root부터 찾는 순서다. 직렬 스캔 재개와 병렬 리프 배분이 같은 순서를 쓴다.
_Avoid_: relocate(root부터 찾기만 가리키는 것으로 오해), restart from root(첫 두 단계를 빠뜨림)

### 비상관 스칼라 부질의의 실행 횟수 (CBRD-27730 그릴링 2026-10-23)

**부질의 실행 횟수 (subquery execution count)**:
비상관 부질의(스칼라 부질의, 그리고 ALL·SOME·IN의 표 부질의)는 질의당 최대 1회 실행되고 그 결과를 모든 행이 공유한다. 실행되는지(0회 또는 1회)는 보장하지 않는다. 결과를 쓰는 행이 없어도, 그 항이 OR로 건너뛰어져도 실행될 수 있고, 그때 나는 부작용(NEXT_VALUE 소모)과 오류(-459)는 정상 동작이다(스칼라: CBRD-27730, 표 부질의: CBRD-28421 그릴링 2026-11-26).

**부질의 미리 실행 (subquery precompute)**:
비상관 부질의를 바깥 스캔이 시작하기 전에 메인 스레드에서 한 번 실행해 두는 것이다. 스칼라 부질의는 그 값을 병렬 워커에 넘기려고(CBRD-26931), 표 부질의는 key filter가 리프를 쥔 채 부질의를 실행하지 않게 하려고(CBRD-28421) 한다. 부질의 실행 횟수가 0회 또는 1회로 보장되지 않기 때문에 허용된다.
_Avoid_: 지연 실행 위반, 회귀(CBRD-27730의 첫 분류)

### NUMERIC 표현 (CBRD-27819 survey 그릴링 2026-10-29)

**이진 NUMERIC 표현 (binary NUMERIC representation)**:
NUMERIC 값의 절댓값을 하나의 이진 정수로 두고, 부호·precision·scale 을 따로 두는 표현. 현행 CUBRID 의 NUMERIC 이다.
_Avoid_: 256진 NUMERIC, 256-base numeric(바이트 단위 십진수로 읽힌다)

**10000진 NUMERIC 표현 (base-10000 NUMERIC representation)**:
NUMERIC 값을 십진 네 자리씩 묶은 자릿수(0~9999)의 배열로 두는 표현. PostgreSQL numeric(NBASE 10000)의 표현이다.
_Avoid_: PG numeric(PG 의 교차 타입 비교 의미까지 가져오는 것으로 읽힌다)

**DOUBLE→NUMERIC 변환 (DOUBLE to NUMERIC cast)**:
DOUBLE 의 가장 짧은 왕복 십진수를 유효숫자 16자리에서 잘라(반올림이 아니라 절단: `cast(12345678901234568e0 as numeric(38,0))` = 12345678901234560) NUMERIC 으로 만드는 변환. CAST·대입의 의미이고 값이 정확히 보존되지 않는다(2026-10-30 develop 5b1867174 실측으로 '반올림' 을 정정).
_Avoid_: 정확 변환, 16자리 반올림

**ROUND·TRUNC 자리 인자 (place argument of ROUND and TRUNC)**:
NUMERIC 의 ROUND·TRUNC 에서 소수점 뒤에 남길 자리 수(음수면 소수점 앞에서 지울 자리 수). BIGINT 범위를 넘는 DOUBLE 자리는 범위 끝으로 맞춰, 위쪽(`1e19`)은 값 그대로, 아래쪽은 0 이다; 자리 수가 값의 자릿수를 넘는 큰 음수는 모두 0 이다(CBRD-27819 74bfc7b69, 2026-11-04 사용자 결정; develop 은 대략 -1e14 아래 자리에서 포인터 계산이 넘쳐 값 그대로를 냈다). TRUNC 는 DOUBLE 자리를 BIGINT 로 강제 변환해 범위 밖이면 `Invalid format` 이다(develop 과 같음).
_Avoid_: 정밀도 인자(precision 과 섞인다)

**가장 짧은 왕복 십진수 (shortest round-trip decimal)**:
DOUBLE 하나에 대해, 다시 DOUBLE 로 읽으면 같은 값이 되는 십진수 가운데 유효숫자가 가장 적은 것(최대 17자리; `0.1e0` → 0.1, `9007199254740993e0` → 9007199254740992, `0.1e0 + 0.2e0` → 0.30000000000000004). 사용자가 적은 십진 리터럴이 DOUBLE 로 저장됐다가 되돌아오는 값이다.
_Avoid_: Ryu 값, dtoa mode 0 출력(알고리즘 이름으로 값을 부르지 않는다), 정확한 십진값(그것은 2 의 거듭제곱 분수를 전부 펼친 값이다)

**인덱스 탐색 범위 넓히기 (key range widening)**:
손실 키 쌍의 근사 비교에서, 비교는 근사형 그대로 두고 인덱스 스캔·다중 키 정리·여러 열 인덱스·파티션 프루닝이 근사형으로 같아지는 키를 모두 찾게 하는 것. 답은 순차 스캔과 같고 인덱스는 계속 쓴다. 예: `bigint_col = 9007199254740992e0` 의 인덱스 스캔이 `bigint_col BETWEEN 9007199254740992 AND 9007199254740993` 을 찾는다. ADR 0039 가 택했다가 ADR 0040 이 기각했다.
_Avoid_: 경로 정렬, path alignment

**손실 키 쌍 (lossy key pair)**:
키 열의 타입을 비교 공통 타입으로 바꾸면 서로 다른 키가 같은 값이 될 수 있는 타입 쌍. BIGINT × DOUBLE(2^53 이상), NUMERIC(p > 15) × DOUBLE, NUMERIC × FLOAT, INTEGER/BIGINT × FLOAT(2^24 이상)이 해당하고, SHORT × DOUBLE, INTEGER × DOUBLE, NUMERIC(p ≤ 15) × DOUBLE 은 아니다(SHORT × FLOAT 도 수학적으로는 아니지만 엔진 `domain_key_converts_losslessly` 는 보수적으로 손실로 다룬다 — 답은 같다). 이 쌍의 동등 비교값은 키 공간에서 점이 아니라 범위다. CUBRID 는 이 상황을 고치지 않고 매뉴얼에도 적지 않는다(ADR 0040, 2026-11-03 개정): 서로 다른 값이 같다고 판정될 수 있고 인덱스·파티션 경로와 순차 스캔의 결과 행이 다를 수 있다. 우회는 값을 열 타입으로 CAST 하거나 키 구간을 직접 범위로 쓰는 것이다. PostgreSQL 은 이 쌍의 열을 키로 쓰지 않고 필터로만 비교한다.
_Avoid_: SPAN, merges 쌍(B-tree 경계 표시의 이름이지 타입 쌍의 이름이 아니다), 손실 변환(변환 일반을 가리킨다)

**비교 공통 타입 (comparison common type)**:
타입이 다른 두 값을 `=`·`<>`·`<`·BETWEEN·IN 등 비교에서 대소·동등 판정하기 전에 맞추는 타입. BIGINT/NUMERIC × DOUBLE 에서는 DOUBLE, × FLOAT 에서는 FLOAT 이다(develop·PostgreSQL 과 같음, ADR 0039). 순차 스캔·인덱스 범위·파티션 프루닝 등 모든 경로가 이 타입으로 비교한 답과 같아야 한다. 산술 결과 타입과는 다른 결정이다.
_Avoid_: 공통 타입(산술 결과 타입과 섞인다), 공통값 타입(집계·CASE 의 결과 타입을 가리킨다)

**DOUBLE·NUMERIC 정확 비교 (exact DOUBLE-NUMERIC comparison)**:
DOUBLE 이 나타내는 이진 값 그대로와 NUMERIC 값의 대소를 정하는 비교. survey(#471 S1-2)가 측정용으로 구현했으나 `n(0.1) = 0.1e0` 을 거짓으로 만들어 채택하지 않았다 — 채택된 의미는 아래 "DOUBLE 비교값" 이다.
_Avoid_: DOUBLE 을 NUMERIC 으로 바꿔 비교(그것은 DOUBLE→NUMERIC 변환을 거쳐 잘린다), 정확 비교를 (C)안의 이름으로 쓰는 것

**DOUBLE 비교값 (comparison value of a DOUBLE)**:
BIGINT/NUMERIC 과 DOUBLE 의 동등·대소를 판정할 때 DOUBLE 쪽이 대표하는 값이다(ADR 0037, 2026-10-30). |d| < 2^53 이면 그 DOUBLE 의 가장 짧은 왕복 십진수이고, |d| ≥ 2^53 이면 정확한 정수값이다(`144115188075855872e0` → 144115188075855872). FLOAT 은 float32 의 가장 짧은 십진수다. 동등과 대소가 한 값으로 정해지므로 `0.10000000000000001 > 0.1e0` 은 참이다. NUMERIC(38) 밖·inf 도 오류 없이 대소가 정해진다(-inf < 모든 수 < +inf). NaN 과의 비교는 정의하지 않는다(사용자 2026-10-30). **채택하지 않음(2026-10-30, ADR 0039 가 ADR 0037 을 대체)** — 비교는 DOUBLE 로 한다.
_Avoid_: DOUBLE 의 정확값, 16자리 값, 공통 타입 NUMERIC(변환이 아니라 판정 규칙이다)

### cubrid-fastmig 검증 (지도 #472, G3 #483 그릴링 2026-10-29)

**마이그레이션 결함 (migration defect)**:
검증기가 도착 DB 에서 찾은 결함 가운데, 같은 식별자(검사 종류·클래스·인덱스·OID 또는 키·결함 코드)의 결함이 출발 DB 에는 없는 것. 하나라도 있으면 마이그레이션은 불합격이다.
_Avoid_: 검증 실패(도구 오류와 섞인다), 오류

**기존 결함 (pre-existing defect)**:
도착 DB 의 결함 가운데 같은 식별자의 결함이 출발 DB 에도 있는 것. 보고만 하고 합격 판정에 넣지 않는다.
_Avoid_: 원본 오류, 무시된 결함

**재사용 대기 힙 (marked-deleted heap)**:
OID 재사용이 없는 클래스를 DROP 하면 엔진이 지우지 않고 파일 트래커에 `is_marked_deleted` 로 표시해 두는 힙 파일. 다음 힙 생성이 다시 쓴다. 엔진의 정상 상태라 결함이 아니다. 버전 간 재생성 경로는 이 힙을 해제한다. 헤더가 출발 줄 형식이라 develop 이 재사용하면 깨지기 때문이다(T27 #555).
_Avoid_: 고아 힙, 삭제된 힙

### cubrid-fastmig 볼륨 처리 (지도 #472, G1 #481 그릴링 2026-10-29)

**복사 방식 (copy method)**:
출발 볼륨 하나를 도착으로 옮기는 수단. clone(같은 파일시스템의 reflink 공유)과 copy(바이트 복사) 둘 중 하나이고, 볼륨마다 정해진다.
_Avoid_: 모드, 복사 모드(처리 등급과 섞인다)

**페이지 처리 등급 (page treatment grade)**:
도착 페이지 하나에 가하는 변경의 정도. 그대로(바이트 동일), patch(제자리 필드 수정·vacuum 잔여 제거), transform(레코드 재인코딩이나 구조 재작성) 셋 중 하나이고, 복사 방식과 독립이다.
_Avoid_: 모드, 변환 모드

### cubrid-fastmig 볼륨 밖 자산 (지도 #472, G6 #488 그릴링 2026-10-29)

**볼륨 밖 자산 (out-of-volume asset)**:
DB에 속하지만 볼륨 파일 바깥에 있는 파일. LOB 외부 파일(lob-base-path 아래)과 Java SP 클래스·jar(`java`, `java_static` 디렉터리)가 여기에 든다. PL/CSQL 컴파일 결과는 카탈로그 안에 있으므로 여기에 들지 않는다.
_Avoid_: 외부 파일(LOB 파일만 가리키는 것으로 읽힌다), 부속 파일

**참조 LOB 파일 (referenced LOB file)**:
출발 DB의 레코드에 있는 LOB 로케이터가 가리키는 lob-base-path 아래의 파일. 도구가 옮기고, 나중에 지우는 단위다.

**고아 LOB 파일 (orphan LOB file)**:
lob-base-path 아래에 있지만 어느 레코드의 로케이터도 가리키지 않는 파일. 11.4는 DROP TABLE 때 LOB 파일을 지우지 않으므로 정상적으로도 쌓인다. 같은 lob-base-path를 쓰는 다른 DB의 파일도 이것과 구별할 수 없다. 옮기지도 지우지도 않고 보고만 한다.
_Avoid_: 쓰레기 파일, 누수 파일

**빈 TDE 메타데이터 (empty TDE metadata)**:
11.0부터 엔진이 createdb 때 모든 DB에 만드는 TDE 키 자산 세 가지다: `<db>_keys`(마스터 키 1개), keyinfo heap(레코드 1개 156 B), `BOOT_DB_PARM.tde_keyinfo_hfid`. 암호화된 페이지는 없다. 10.2 출발에는 없어서 fastmig가 새 키로 만든다. 없으면 develop CS 서버의 vacuum이 돌지 않는다. keyinfo heap은 volume 0에 있어야 한다([T5 #515](https://github.com/xmilex-git/workspace/issues/515)). TDE 지원이 아니다. 암호화 출발은 plan이 거부한다.
_Avoid_: TDE 지원, 암호화 키 이관

### nix 개발 환경 (그릴링 2026-09-30)

CUBRID CI 환경을 nix로 재현하는 추가 경로의 용어(nix 개발 환경, CI 툴체인 스냅샷, 봉인 입력, 실행 디렉터리, 샤드 등)와 결정은 [xmilex-git/cubrid-nix](https://github.com/xmilex-git/cubrid-nix)의 `CONTEXT.md`와 ADR 0001에 있다. 그 레포의 **샤드**는 컨테이너가 아니라 `unshare` 네임스페이스 하나와 1:1이다.

### 엔진 코드 탐색 (그릴링 2026-10-02)

**작업 워크트리 (task worktree)**:
작업 하나마다 엔진 저장소에서 새로 만드는 git 워크트리로, 스킬과 레시피가 받는 `WORKSPACE`가 가리키는 대상이다. 그 작업의 코드 색인도 이 워크트리에 속한다.
_Avoid_: 체크아웃(메인 클론과 혼동), 작업 디렉토리(cwd인 툴링 레포와 혼동)

**코드 색인 (code index)**:
작업 워크트리 하나의 엔진 소스로 만든 심볼 정의·참조 데이터로, 편집을 따라 갱신된다. 빌드 설정을 해석하지 않으므로 SERVER/SA/CS 모드와 NDEBUG의 어느 분기에 있는 코드든 담는다.
_Avoid_: tags 파일(특정 도구의 파일 이름), LSP 인덱스(컴파일 DB를 따라 한 가지 빌드 설정만 보는 것과 혼동)

### 11.5 JIRA 정리 (그릴링 2026-11-04)

**매뉴얼 필요 (Need Manual)**:
JIRA 이슈의 결과를 사용자가 알아야 해서 매뉴얼 문구가 새로 생기거나 바뀌는 상태다. SQL 구문·힌트, 공개 시스템 파라미터, 유틸리티 옵션, 매뉴얼에 예시가 실린 출력 형식, 매뉴얼에 적힌 동작·제약의 변경이 해당하고, 내부 구조라도 사용자에게 알릴 것이 있으면 포함한다. 히든 파라미터와 no-logging 인덱스 빌드는 포함하지 않는다.
_Avoid_: 문서화 필요(설계 문서 첨부와 혼동)

**뿌리 이슈 (root issue)**:
한 기능의 최종 스펙을 담는 JIRA 이슈다. 부모 이슈가 있으면 부모, 없으면 그 기능을 처음 들인 Development/Improve 이슈이며, 이전 릴리스에 나갔거나 남의 이슈이면 11.5 쪽 대표 이슈가 맡는다. 후속 이슈와 Sub-task는 자기 PR의 작업 범위만 기술하고 최종 스펙은 뿌리 이슈를 가리킨다.
_Avoid_: 대표 이슈(11.5 대체 뿌리만 가리킬 때 외), EPIC

**약한 클래스 락 (weak class lock)**:
서로 전부 호환되는 클래스 락 모드 {IS, IX, SCH_S}로, 그 클래스에 강한 락 보유자·대기자가 없는 동안 공유 락 자원의 보유자 목록에 들어가지 않고 소유 트랜잭션에만 기록되는 락이다. 그렇게 기록되는 경로를 클래스 락 fastpath라 한다.
_Avoid_: IS 락 fastpath(IX·SCH_S 누락), 경량 락

**강한 락 카운터 (strong lock counter)**:
약한 클래스 락과 충돌할 수 있는 클래스 락(S, SIX, X, SCH_M, BU)을 보유하거나 기다리는 요청 수를 클래스별로 세는 값으로, 0이 아니면 그 클래스의 약한 클래스 락은 fastpath를 쓰지 못하고 공유 경로로 간다.
_Avoid_: 강한 락 플래그, 락 잠금 카운터

**검증된 모델 (verified model)**:
설계나 코드 변경을 옮긴 TLA+ spec 디렉터리로, 모든 claim이 출처와 함께 적혀 있고, 각 claim을 깨는 mutant가 실제로 거부되며, 귀납 불변식(IndInv)이 Apalache로 정수 상수 전 범위에서 귀납적임이 확인되고(TLAPS 증명은 사용자가 요청할 때만, ADR 0046), 정해진 검사(`tools/tla/tla-check`)가 `RESULT: OK`를 내는 상태다. 통과는 모델에 대한 사실이며 경계(상수, 다룬 fault, 원자성 가정)와 함께만 말한다. scale 크기는 5분 무작위 시뮬레이션이라 표본일 뿐이다(ADR 0110).
_Avoid_: TLA+ 통과(경계 없이), 정형 검증 완료

**Refinement map (대응표)**:
모델의 각 변수와 액션(한 스텝)을 코드의 함수·심볼에 대응시키고, 그 스텝이 한 스텝으로 묶이는 근거(지키는 래치·락·mutex·atomic)를 적은 표다. 모델과 코드를 잇는 유일한 근거이며, 코드에 놓을 수 없는 행은 모델의 발명이다.
_Avoid_: 매핑 메모, 추상화 설명

**Mutant (TLA+)**:
claim이 기대는 가드·순서·검사 하나를 일부러 빼거나 뒤집은 모델 변형으로, 속성이 그것을 거부해야 한다. 리뷰에서는 수정 전(merge-base) 동작이 mutant다. 아무 속성도 위반하지 않는 mutant(살아남은 mutant)는 빠진 속성이거나 필요 없는 가드다.
_Avoid_: 버그 버전, 음성 테스트

**모델 변형 (model variant)**:
한 TLA+ spec 안에서 cfg 하나가 상수로 고른 설계안이나 코드 상태다. 현재 코드(수정 전 동작), 후보 수정, 대안(기각된 설계안), 채택안의 네 가지가 있으며, 이슈를 진행하며 어떤 안을 왜 버리고 무엇을 골랐는지는 변형끼리의 비교로 말한다. 속성을 시험하려고 일부러 망가뜨린 Mutant와 도달 가능성을 보이는 witness는 변형이 아니다.
_Avoid_: 모델 버전, 후보 모델(spec 디렉터리와 혼동)

**Trace validation**:
계측한 실제 빌드의 실행 기록이 spec이 허용하는 동작인지 TLC로 확인하는 검사로, 정상 기록의 수용과 일부러 망가뜨린 기록의 거부가 한 쌍이다. 거부된 실제 기록은 코드와 모델의 불일치다.
_Avoid_: 로그 검증, 런타임 검증(일반 smoke와 혼동)

**첫 키 전 재시작 (restart before the first key)**:
내림차순 인덱스 스캔이 아직 키를 하나도 읽지 않은 상태에서 왼쪽 리프의 조건부 래치에 실패하면, 그 자리에서 하한을 다시 찾지 않고 왼쪽 리프를 기다렸다 놓은 뒤 루트부터 시작을 다시 하는 것. 다시 찾을 키가 없고 아직 낸 행도 없으므로, 다른 타입 하한(같게 비교되는 키가 여럿)의 시작 위치를 정하는 규칙이 시작 한 곳에만 남는다(CBRD-27848, `docs/tla/CBRD-27848/`).
_Avoid_: 특수 경우(peculiar case — 옛 코드 주석의 이름), 하한 복제 탐색

### 병렬 heap scan의 snapshot (CBRD-27967 그릴링 2026-11-06)

**문장 snapshot (statement snapshot)**:
READ COMMITTED에서 한 문장이 처음 필요할 때 만들고 그 문장이 끝날 때까지 그 문장의 모든 스캔(리더, worker, 다른 병렬 연산자의 worker)이 함께 쓰는 MVCC snapshot이다. 다른 트랜잭션의 커밋 중 어느 것이 보이는지를 정한다. 자기 트랜잭션의 변경은 이것이 아니라 읽는 시점 의미를 따른다. REPEATABLE READ 이상에서는 트랜잭션의 snapshot이 이 역할을 한다(`docs/tla/CBRD-27967/`).
_Avoid_: 문장 시작 스냅샷(만드는 시점은 문장 시작이 아니다), statement-level snapshot(PostgreSQL의 command id 의미)

**페이지 비트맵 (page bitmap)**:
병렬 heap scan이 open에서 heap 파일의 섹터 표로부터 한 번 모아 worker들에게 나눠 주는 데이터 페이지 목록이다. 그 뒤에 할당된 페이지는 들어 있지 않으므로, 비트맵을 모으기 전에 문장 snapshot이 있어야 빠진 페이지의 행이 모두 snapshot에 보이지 않는 행이 된다(CBRD-27967).
_Avoid_: 섹터 목록(섹터 안의 페이지 비트까지 가리키지 못함), page list

### 페이지 latch 대기자 (CBRD-27970·27971 그릴링 2026-11-06)

**R/W 대기자 (reader/writer waiter)**:
BCB 대기열에서 READ 또는 WRITE latch를 기다리는 스레드다. latch를 쥔 스레드가 마지막 unfix에서 깨워 latch를 넘겨준다(넘겨주기). BCB mutex 제거 설계(`docs/tla/bcb-mutex-removal/`)에서는 넘겨주지 않고 깨우기만 한다(깨우고 다시 시도).

**버킷 래치 (hash-bucket latch)**:
해시 버킷 하나에 걸린 BCB들의 상태(fix 수, latch 모드, 대기자, 페이지 정체, flush 상태)를 지키는 읽기·쓰기 래치다. fix는 공유로, victim claim·invalidate·정체 변경은 배타로 잡는다. 페이지 latch(READ/WRITE)와 다르다: 페이지 latch는 페이지 내용을 지키고 오래 쥐며, 버킷 래치는 BCB 상태를 바꾸는 몇 명령어 동안만 쥔다.
_Avoid_: 해시 mutex(지금의 `hash_mutex`는 배타 전용 pthread mutex), BCB 래치

**깨우고 다시 시도 (wake-and-retry)**:
latch를 놓는 스레드가 대기자에게 latch를 넘겨주지 않고 깨우기만 하며, 깨어난 대기자가 해시 체인부터 fix를 처음부터 다시 하는 방식이다. 깨운 뒤 그 BCB가 다른 페이지로 바뀌었을 수도 있으므로 다시 찾는다. 넘겨주기와 달리 timeout과 넘겨주기가 겹치는 경쟁이 없다.
_Avoid_: 핸드오프, grant
_Avoid_: 대기자(FLUSH 대기자와 섞임)

**승격 대기 표시 (promotion-pending mark)**:
READ를 쥔 스레드가 WRITE로 승격하려는데 다른 READ 보유자가 있을 때, 자기 READ를 쥔 채 BCB에 남기는 표시다. 표시가 있는 동안 새 READ 요청은 기다리고(이미 쥔 스레드의 재fix는 예외), 승격자는 자기 fix만 남으면 깨어나 WRITE로 바꾼다. 같은 BCB의 두 번째 승격은 기다리지 않고 바로 실패한다.
_Avoid_: 승격 대기열(대기자 목록에 들어가지 않는다), 첫 번째 대기자(develop은 READ를 놓고 대기열 맨 앞에 섰다)

**해제 방지 등록 (deallocation-prevention registration)**:
`OLD_PAGE_PREVENT_DEALLOC` fix가 기다리기 전에 BCB에 올리는 카운트로, vacuum이 그 페이지를 해제하지 못하게 한다. 깨어나 다시 시도하는 동안에도 유지되고 fix가 끝나거나 실패할 때 내린다. 등록이 있는 BCB는 victim으로도 invalidate로도 떠나지 않는다.
_Avoid_: avoid dealloc 플래그(카운트다), 대기자 표시(대기자 목록과 별개)

**FLUSH 대기자 (flush waiter)**:
페이지가 디스크에 써질 때까지 BCB 대기열에서 기다리는 동기 flush 스레드다(checkpoint, backupdb, `pgbuf_flush_all`). latch를 받지 않으며, 진행 중인 쓰기를 마친 스레드가 깨운다. READ latch는 flush를 막지 않으므로 reader가 들어와도 FLUSH 대기자는 밀리지 않는다.
_Avoid_: flush latch 보유자(FLUSH는 대기 모드일 뿐 latch로 쥐지 않는다)

**대기자 표시 (waiter_exists)**:
latch 상태 word에 든 비트로, R/W 대기자가 있어 lock-free READ fix와 대기 없는 READ 합류를 막아야 함을 뜻한다. FLUSH 대기자는 켜지 않는다(CBRD-27971 결정 D1).
_Avoid_: 대기열 비어 있지 않음(FLUSH 대기자만 있어도 대기열은 비어 있지 않다)

### 페이지 버퍼 victim (PR 8713 리뷰 그릴링 2026-11-25)

**direct victim**:
victim을 기다리는 스레드에게 LRU 리스트를 거치지 않고 바로 넘겨주기로 찍힌 BCB다. 넘겨받기 전에 다른 스레드가 그 페이지를 fix하면 배정은 무효화되고, 기다리던 스레드는 그 BCB를 받지 않고 다시 victim을 찾는다.
_Avoid_: 직접 희생자(코드와 보고서가 영어 그대로 씀)

**VOID zone**:
어느 LRU 리스트에도 없어 victim 후보가 되지 못하는 BCB 상태다. 막 읽어 들였거나 direct victim으로 LRU에서 빠진 BCB가 잠시 머물고, 그 BCB를 마지막으로 놓는 unfix가 LRU로 되돌린다. fix도 배정도 없이 이 상태에 남은 BCB는 다시는 victim으로 뽑히지 않는다(VOID zone 누수, CBRD-28226).
_Avoid_: invalid zone(해제된 BCB가 가는 다른 리스트)

### 성능 서버 (cubrid-perf-server 그릴링 2026-11-06)

**성능 서버 (perf server)**:
wall time·throughput 측정 전용으로 팀이 나눠 쓰는 두 컨테이너 `perf-node0`(192.168.1.248, NUMA 0)·`perf-node1`(192.168.1.249, NUMA 1)이다. 매일 13:00~22:00 KST에만 켜져 있고 디스크는 둘이 공유한다.
_Avoid_: 벤치 서버, 원격 호스트, 개발 호스트(부하가 심한 이 작업 호스트)

**예약 (reservation)**:
성능 서버의 `/home/devuser/schedule.txt`에 적은 `담당자 | 시작 | 완료 예정` 한 줄로, 그 구간 동안 그 노드를 한 사람이 쓴다는 약속이다. 성능 서버에 쓰거나 실행하는 모든 일은 예약이 먼저다.
_Avoid_: 점유, 락

**빈 성능 서버**:
지금부터 내 완료 예정 시각까지 겹치는 예약이 없고 예약 밖의 부하도 없는 성능 서버다.
_Avoid_: 노는 서버, idle 노드

**예약 연장**:
완료 예정 시각이 오기 전에, 그 뒤에 잡힌 다른 사람의 예약이 없을 때 내 예약의 완료 예정 시각을 늦추는 일이다. 연장할 수 없으면 완료 예정 시각에 작업을 무조건 끝낸다.
_Avoid_: 초과 사용, 시간 넘김

**공용 SF10 DB**:
각 성능 서버의 `/home/cubrid/databases/tpch_sf10`에 한 번 적재해 두고 모두가 읽기 전용으로 같이 쓰는 TPC-H SF10 DB다. 예약을 마칠 때 지우는 대상에서 유일하게 빠진다.
_Avoid_: 내 DB, run DB(예약마다 만들고 지우는 DB)

### 미리 읽기와 묶음 조회 (CBRD-28005 그릴링 2026-11-10; 구현 이슈 CBRD-28031 읽기 힌트, CBRD-28032 bitmap heap scan과 배치 조인)

**앞서 읽기 (read-ahead)**:
스캔이 곧 필요로 할 페이지를, 그 페이지를 fix하기 전에 장치가 읽기 시작하게 하는 것이다. 스캔은 그 페이지를 기다리지 않고 다른 일을 계속한다.
_Avoid_: 프리페치(객체 프리페치 `heap_prefetch`와 혼동), 페이지 배치(행 계산 방식), 배치 스캔

**읽기 힌트 (read-ahead hint)**:
앞서 읽기의 수단으로, 곧 읽을 페이지 범위를 OS에 알려 두는 것이다. 버퍼에는 아무 상태도 남기지 않고, 읽기 자체는 평소의 동기 읽기가 한다.
_Avoid_: 비동기 읽기(읽기 자체는 동기다), prefetch

**앞서 읽기 풀 (read-ahead pool)**:
서버 전체가 함께 쓰는 앞서 읽기 전용 스레드 묶음이다. 직렬 힙 스캔은 앞쪽 섹터를 버퍼에 올려 달라는 요청을 넘기고 그 결과를 기다리지 않는다. 비어 있는 스레드가 없으면 요청은 버려지고, 스캔이 그 섹터에 닿았을 때 직접 읽는다. 요청은 섹터의 사본만 가지므로 스캔이 끝나도 기다릴 것이 없다.
_Avoid_: 로더(스캔마다 병렬 질의 워커를 예약하던 시험 구현), 비동기 I/O 풀(읽기 자체는 동기다), 큐(받지 못한 요청은 쌓이지 않는다)

**힙 조회 (heap lookup)**:
인덱스 스캔이 찾은 행 위치(OID)마다 그 행이 있는 힙 페이지를 읽어 행을 가져오는 것이다. 페이지가 버퍼에 없으면 그 자리에서 디스크를 동기로 읽는다.
_Avoid_: 랜덤 읽기(읽는 방식이지 하는 일이 아니다), 테이블 액세스

**앞서 읽기 창 (read-ahead window)**:
인덱스 스캔이 한 번에 버퍼 적중을 확인하고 읽기 힌트를 보내는, 조회 순서상 다음 OID들의 구간이다. 페이지 번호가 아니라 조회할 OID의 개수로 잰다.
_Avoid_: 프리페치 윈도우, 블록 범위

**앞서 읽기 거리 (read-ahead distance)**:
앞서 읽기 창의 크기, 곧 조회 중인 OID보다 몇 개 앞의 OID까지 힌트가 나가 있는지다. 창의 절반만큼 남았을 때 다음 창을 확인한다. 거리는 작게 시작해 창을 다 채울 때마다 두 배가 되고 상한에서 멈춘다. 그래서 몇 행만 조회하고 멈춘 스캔은 조회한 행 수에 비례하는 만큼만 힌트를 보낸다.
_Avoid_: 프리페치 깊이, 큐 깊이(장치의 동시 요청 수와 혼동)

**앞서 읽기 예산 (read-ahead budget)**:
한 질의가 힌트를 보내 두고 아직 조회하지 않은 OID 수의 상한이다. 힌트한 페이지의 읽기는 다른 세션의 읽기와 로그 쓰기가 같이 쓰는 장치 큐에 쌓이므로, 질의 하나가 큐를 채우지 않게 둔다. 직렬 스캔은 예산이 곧 앞서 읽기 거리의 상한이고, 병렬 인덱스 스캔은 워커들이 예산을 나눠 갖는다.
_Avoid_: 창 상한(스캔 스레드 하나의 값은 앞서 읽기 거리의 상한이다)

**버퍼 적중 확인 (buffer residency check)**:
읽기 힌트를 보내기 전에 페이지가 이미 버퍼에 있는지 버퍼 해시에서 보는 것이다. 페이지를 fix하지 않고 잠금도 잡지 않으므로, 다른 스레드가 같은 때 페이지를 올리거나 내리면 답이 틀릴 수 있다. 틀린 답은 힌트 한 번이 빠지거나 더 나갈 뿐 결과를 바꾸지 않는다.
_Avoid_: 캐시 조회, 핀

**완료 처리 (reap)**:
끝난 비동기 I/O의 결과를 받아 그 페이지의 버퍼 상태를 읽기 중에서 유효 또는 실패로 바꾸고 기다리던 스레드를 깨우는 일이다. 채택하지 않은 io_uring 대안에만 있는 개념이다.
_Avoid_: 콜백(실행 주체가 드러나지 않음), 수확

**OID 묶음 조회 (OID batch fetch)**:
인덱스에서 나온 OID를 한 건씩 힙에서 찾지 않고 모아서, 힙 페이지별로 묶어 조회하는 것이다. 묶음이 OID 버퍼 크기인 형태와 키 범위 전체인 형태(전체 범위 묶음)가 있다.
_Avoid_: 배치 스캔, 멀티 페치

**OID 묶음 (OID set)**:
키 순서로 힙을 찾는 인덱스 스캔이 리프에서 한 번에 읽어 OID 버퍼에 담는 OID들이다. 스캔은 묶음을 읽는 동안 리프를 잡지 않고, 묶음을 다 읽으면 리프로 돌아가 다음 묶음을 읽는다. 스캔은 묶음 안에서도 행마다 힙 페이지를 놓는다(CBRD-28689). 묶음은 키 경계와 상관없다: 한 키의 OID 가 두 묶음에 걸칠 수 있고, 한 묶음에 여러 키가 들 수 있다.
_Avoid_: OID 묶음 조회(힙 페이지별로 묶어 찾는 다른 방식), 키 묶음

**bitmap heap scan (전체 범위 묶음, whole-range batch)**:
키 범위의 OID를 먼저 전부 모은 뒤 힙을 파일 순서로 한 번씩만 읽는 OID 묶음 조회다. 결과에 순서가 없다. PostgreSQL의 bitmap heap scan과 같은 방식이고, JIRA와 trace, 플랜 출력에서는 이 이름을 쓴다. 설계 기록(MAP, ADR 0056, ADR 0067)의 "전체 범위 묶음"과 같은 말이다. 쓸지 말지는 옵티마이저가 비용으로 정하고, 켜고 끄는 파라미터는 없다(CBRD-28032). 계획 후보의 하나로서 순차 스캔, 키 순서 인덱스 스캔과 비용으로 겨루고 조인 순서에도 들어간다(ADR 0068).
_Avoid_: 비트맵 스캔, bitmap scan(비트맵 인덱스로 오해), 큰 묶음

**쌍둥이 계획 (bitmap twin plan)**:
인덱스 범위 스캔의 계획 하나에 대해 옵티마이저가 하나 더 만드는, 힙을 bitmap heap scan으로 읽는 계획이다. 인덱스와 키 범위는 같고 순서가 없다. bitmap heap scan이 키 순서 조회보다 쌀 때만 만들어지고, 다른 계획들과 따로 보관된다(ADR 0068).
_Avoid_: bitmap 경로, 사후 판정

**인덱스 단계와 힙 단계 (index step, heap step)**:
bitmap heap scan의 두 단계다. 인덱스 단계는 조건에 맞는 행의 위치를 페이지 엔트리에 표시만 하고 힙을 읽지 않는다. 힙 단계는 모든 워커의 인덱스 단계가 끝난 뒤 표시된 페이지를 파일 순서로 읽는다. trace는 두 단계를 스캔 두 개로 보여 준다.
_Avoid_: 1차 스캔과 2차 스캔, 표시 단계와 조회 단계를 섞어 부르기

**페이지 엔트리 (page entry)**:
bitmap heap scan이 힙 페이지 한 장에 대해 갖는 표시다. 그 페이지에서 인덱스가 찾은 행의 슬롯마다 비트 하나를 갖고, 폭은 640 슬롯이다. 표시가 생긴 페이지에만 엔트리가 생긴다. 언제나 행 단위이고, 페이지만 표시하는 형태는 없다(CBRD-28032).
_Avoid_: 섹터 비트맵(이전 설계의 이름), TID bitmap, lossy page

**표시 테이블 (mark table)**:
인덱스 단계의 워커가 자기 페이지 엔트리를 담아 두는, 크기가 정해진 테이블이다. 워커마다 하나씩 따로 갖고, 다른 워커와 함께 쓰지 않는다. 가득 차면 첫 파티션의 엔트리만 남기고 나머지는 표시 레코드로 내보낸다.
_Avoid_: 공유 비트맵, 해시 비트맵

**표시 레코드 (mark record)**:
표시 테이블에 두지 못한 표시를 임시 파일에 적은 고정 길이 기록이다. 페이지, 그 엔트리의 몇 번째 묶음인지, 슬롯 비트 64개를 담는다. 힙 단계가 파티션을 읽을 때 같은 페이지의 레코드와 엔트리를 하나로 합친다.
_Avoid_: spill 튜플, OID 목록

**힙 파티션 (heap partition, bitmap heap scan)**:
bitmap heap scan이 힙을 파일 순서로 나눈 구간이다. 섹터를 쪼개지 않고, 한 구간의 페이지가 표시 테이블 하나에 들어가게 스캔을 시작할 때 개수를 정한다. 힙 단계의 워커는 파티션을 하나씩 맡아 읽는다. 테이블 파티션(partitioned table)과는 다른 말이다.
_Avoid_: 배치(hash join의 batch와 혼동), 범위 이미지

**넘침 목록 (over-width list)**:
슬롯 번호가 페이지 엔트리의 폭을 넘는 OID를 워커가 따로 모아 둔 목록이다. 힙 단계에서 한 워커가 모든 목록을 합치고 중복을 없앤 뒤 한 행씩 조회한다.
_Avoid_: 예외 목록, overflow list(B-tree overflow page와 혼동)

**섹터 비트맵 (sector bitmap)**:
CBRD-28005 조사에서 구현했던 bitmap heap scan의 이전 표시 형태다(ADR 0056). 스캔 하나가 힙의 모든 섹터에 대한 비트열을 갖고 워커들이 함께 표시했다. 지금 설계에서는 페이지 엔트리와 표시 테이블이 대신한다(ADR 0067).
_Avoid_: 지금 구현을 가리키는 말로 쓰기

**페이지 단위 표시 (whole-page mark)**:
섹터 비트맵이 행이 아니라 페이지만 표시하던 것이다(PostgreSQL의 lossy page). 힙 단계가 그 페이지의 모든 행을 읽고 인덱스 조건을 다시 확인해야 했다. 지금 설계에는 없다(ADR 0067).
_Avoid_: 손실 비트맵, 근사 표시

**select 단계와 force 단계 (select phase, force phase)**:
UPDATE와 DELETE의 두 단계다. select 단계는 고칠 행을 찾아 목록으로 다 만들고, force 단계는 그 목록을 목록의 순서대로 고친다. 행 잠금은 문장에 따라 select 단계에서 잡거나(select 단계 잠금) force 단계에서 잡는다(force 단계 잠금). 어느 쪽이든 행을 잠그는 순서는 select 단계가 행을 내놓은 순서다.
_Avoid_: 조회 단계와 갱신 단계, 1차·2차 pass(참조 PK의 wait pass·write pass와 혼동)

**쓰기 순서 (write order)**:
force 단계가 행을 고치고 잠그는 순서다. bitmap heap scan을 쓰는 문장은 힙 단계의 순서, 키 순서로 읽는 문장은 인덱스의 키 순서다. 결과 값이나 성공 여부가 이 순서에 따라 달라지는 문장(HA 서버에서 UNIQUE 컬럼을 고치는 여러 행 UPDATE, ROWNUM이나 시리얼로 번호를 매기는 대입)은 키 순서를 유지한다(CBRD-28326).
_Avoid_: force 순번, 처리 순서

**배치 조인 (batched nested-loop join)**:
중첩 루프의 바깥 행을 여러 개 쌓아 두고 안쪽 인덱스 조회를 먼저 한 뒤, 찾은 행의 힙 페이지를 한꺼번에 읽게 하는 조인이다. 쌓아 둔 바깥 행을 온 순서대로 조인하므로 결과와 순서가 행 단위 조인과 같다.
_Avoid_: 묶음 조인, 블록 중첩 루프(안쪽을 통째로 훑는 다른 기법)

**걸친 묶음 (spanning batch)**:
배치 조인에서 아래 조인 단계의 묶음이 위 단계의 행 하나에 묶이지 않고 여러 행에 걸쳐 열려 있는 상태다. 걸친 묶음의 행은 그 위 모든 스캔의 현재 행 값을 함께 갖고, 조인이 끝나면 위 스캔들은 묶음을 닫던 때의 행으로 돌아간다.
_Avoid_: 다단계 묶음

**부질의 조회 묶음 (subquery lookup batch)**:
조인 단계에 붙은 상관 부질의가 실행되기 전에 그 단계의 행을 붙잡아, 부질의가 읽을 인덱스를 행마다 먼저 읽어 두는 배치 조인의 한 형태다. 붙잡은 행은 붙잡은 순서대로 부질의를 실행한다.

**미리 읽기의 하한 (read-ahead floor)**:
버퍼는 비어 있고 OS 페이지 캐시에는 필요한 페이지가 다 있는 상태에서 잰 질의 시간이다. 장치 읽기에 시간이 들지 않을 때의 값이므로, 앞서 읽기를 어떻게 하든 콜드 캐시 시간은 이보다 짧아지지 않는다.
_Avoid_: 핫 시간(버퍼에 다 있는 상태와 혼동), OS-warm 시간

### 인덱스 스캔의 되감기와 키 부분 처리 (CBRD-28030 그릴링 2026-11-12)

**부분 처리된 키 (partially processed key)**:
인덱스 범위 스캔이 OID 버퍼가 차서 overflow OID 페이지 체인 중간에서 멈춘 키다. 같은 스캔의 다음 반복은 그 키의 leaf 레코드를 건너뛰고 저장해 둔 위치부터 체인을 이어 읽는다. 그 위치를 저장한 스캔의 다음 반복에만 의미가 있다.
_Avoid_: 중단된 키(인터럽트·취소와 혼동), 키 재개(재개 동작 자체와 혼동)

**인덱스 스캔 재시작 (index scan restart)**:
진행 중이던 인덱스 범위 스캔이 루트에서 첫 키를 다시 찾는 일이다. SEMI/ANTI inner를 바깥 행마다 되감을 때와 인덱스 MIN/MAX 경계 스캔이 방향을 바꿀 때 일어난다. 재시작한 스캔은 모든 키를 leaf 레코드부터 읽는다.
_Avoid_: 리셋(진행 상태를 얼마나 지우는지 불명), 재개(멈춘 자리에서 이어 읽기와 혼동)

**인덱스 MIN/MAX 경계 스캔 (index MIN/MAX boundary scan)**:
WHERE가 있는 MIN/MAX를 인덱스 범위 스캔의 첫 통과 행으로 구하는 실행 방식이다. MIN을 오름차순 첫 행으로 구한 뒤 같은 스캔을 반대 방향으로 재시작해 MAX를 구한다(CBRD-24890).
_Avoid_: 인덱스 MIN/MAX 최적화(WHERE 없이 인덱스 양 끝 키로 구하는 방식)

**병렬 부질의 작업 (parallel subquery job)**:
병렬 부질의 실행이 한 스레드에 맡기는 aptr 블록 하나다(UNION ALL의 한 갈래, 비상관 부질의 하나). 작업 안의 상관 부질의, 경로 블록, scan 블록은 그 작업을 맡은 스레드가 실행하고, 그 실행 상태는 그 스레드의 private heap에 있다. 형제 작업(aptr 목록에서 그 블록의 next)은 다른 스레드가 동시에 실행한다.
_Avoid_: 잡(namespace job과 혼동), 워커 작업(메인 스레드도 작업을 맡는다)

**작업 정리 (job clear)**:
병렬 부질의 작업이 끝난 뒤 그 작업을 실행한 스레드가 자기 작업의 블록과 그 아래 목록 전부의 실행 상태를 해제하는 일이다. 형제 작업은 건드리지 않는다. 질의 끝의 메인 스레드 정리는 작업 정리가 남긴 것만 해제하고, 작업 정리가 다 해제했으면 할 일이 없다.
_Avoid_: aptr 정리(aptr 목록 전체 정리와 혼동)

**섹터 수집기 (sector collector)**:
파일의 데이터 섹터와 섹터별 페이지 비트맵을 담아 호출자에게 넘기는 구조(`FILE_FTAB_COLLECTOR`)다. 채우는 함수가 실패하면 수집기는 언제나 비어 있고, 성공하면 배열은 호출자 것이 되어 호출자가 해제한다.
_Avoid_: ftab 수집기(파일 테이블 페이지 수집과 혼동)

### Oracle 비교 조사 (그릴링 2026-11-13)

**기능 격차 (feature gap)**:
비교 대상 DBMS에는 있고 CUBRID에는 아예 없는 기법이다.
_Avoid_: 누락 기능, 미구현

**구현 격차 (implementation gap)**:
CUBRID에도 같은 기법이 있지만 구현 방식이 달라 같은 워크로드에서 더 느린 경우다. 기능의 유무만으로는 드러나지 않으므로, 기능 격차와 따로 측정해 판정한다.
_Avoid_: 성능 격차(원인이 기능 부재인지 구현 차이인지 가리지 않음)

**병렬 부질의 실행기 (parallel subquery executor)**:
한 문장의 비상관 부질의를 job으로 만들어 문장 하나가 공유하는 큐에 넣고, 워커와 기다리는 스레드가 꺼내 실행하게 하는 실행기다. 부질의가 둘 이상인 노드마다 executor 하나가 붙고, 맨 처음 붙은 것이 root executor다.
_Avoid_: 병렬 서브쿼리 스케줄러, px 실행기(병렬 스캔·해시 조인 실행과 혼동)

**도움 (helping)**:
run_jobs에서 자기 executor의 job이 끝나기를 기다리는 스레드가, 공유 큐에 남은 job(다른 executor의 것이어도)을 꺼내 직접 실행하는 것이다. 워커가 모자라거나 중첩 executor를 기다리는 중일 때 교착을 막는다.
_Avoid_: 작업 훔치기(work stealing — 다른 스레드의 로컬 큐에서 빼앗는 방식과 다르다)

**문장 깨움 이벤트 (statement wake event)**:
root executor가 소유하는 문장당 하나의 대기 지점으로, job의 push, 어떤 executor의 마지막 job 종료, root의 run_jobs 종료가 깨운다. executor의 run_jobs와 부질의 워커가 모두 여기서 기다리고, 큐가 빌 때까지 도운 뒤에만 잔다.
_Avoid_: join cv(executor별 조건 변수와 혼동)

**늦은 실행기 (late executor)**:
root executor의 job 밖에 있는 노드(WHERE 스칼라 부질의 등)에 붙어, root의 run_jobs가 끝난 뒤에 run_jobs가 도는 병렬 부질의 실행기다. root의 큐와 깨움 이벤트를 같이 쓰고, 워커 없이 자기 job을 직접 꺼내 실행한다.
_Avoid_: 자식 실행기(root가 만든 모든 비-root 실행기를 뜻함)

**문장 워커 묶음 (statement worker group)**:
문장이 시작할 때 root에서 서버 워커 풀로부터 한 번에 받는 B개의 워커 단위로, 그 문장의 부질의 워커와 job 안의 모든 병렬 연산자가 이 안에서만 받는다. B는 parallelism과 root 순회로 센 필요량 중 작은 값이다.
_Avoid_: 문장 예산(상한만 두는 안과 혼동), 워커 매니저(연산자별 예약 객체)

**탄력 워커 (elastic subquery worker)**:
job이 push될 때 묶음에 단위가 있으면 시작하고, 큐가 비면 단위를 반납하고 끝나는 부질의 워커다. 끝나기 전에 큐를 다시 보고, 반납 직전에 들어온 job이 있으면 단위를 다시 잡는다.
_Avoid_: 고정 워커(문장 끝까지 단위를 쥐는 안)

### 힙 페이지 단위 가시성 (CBRD-28188, 2026-11-18)

**페이지 판정 (page judgment)**:
힙 묶음 순회가 페이지에 들어갈 때 한 번 하는 비교로, 그 페이지 HEAP_CHAIN의 max_mvccid가 스냅샷의 lowest_active_mvccid보다 작은지 본다. 통과한 페이지의 MVCCID는 모두 스냅샷 전에 끝난 트랜잭션의 것이라 insert된 레코드는 보이고 delete된 레코드는 안 보인다. 힙 헤더 페이지(slot 0이 HEAP_HDR_STATS)와 MVCC 스냅샷이 아닌 스캔은 판정하지 않는다.
_Avoid_: all-visible 페이지(지속 표시를 세우는 안과 혼동), page-skip(CBRD-26928 POC의 snapshot_fnc만 빼는 안)

**첫 워드 답 (word answer)**:
레코드 첫 4바이트(표현 ID와 MVCC 플래그)만 한 번 비교해 헤더를 풀지 않고 정하는 답이다. 판정이 통과한 페이지에서는 delete 플래그와 표현 ID를, 그 밖의 페이지에서는 insert·delete 플래그가 없는지와 표현 ID를 본다. 답하지 못한 레코드는 develop과 같은 헤더 판정으로 간다.
_Avoid_: fast path(무엇을 건너뛰는지 말하지 않음)

### 인덱스 범위 스캔의 리프 상한 판정 (CBRD-28141, 2026-11-18)

**리프 상한 판정 (leaf upper-key decision)**:
인덱스 범위 스캔이 범위를 시작하거나 다시 이어 갈 때 처음 2키는 키마다 상한과 비교하고, 그 뒤로는 리프마다 키를 비교하기 전에 그 리프의 마지막 키(fence key 제외, 내림차순이면 첫 키)를 상한과 한 번 비교해 정하는 판정이다. 마지막 키가 상한 안이면 그 리프의 키는 비교하지 않고, 밖이면 범위가 그 리프에서 끝나므로 그 리프의 키를 키마다 비교한다. 판정은 리프를 놓으면 사라진다(공통 접두 정보와 함께). 게이트 없이 항상 켜진다(ADR 0066).
_Avoid_: 페이지 판정(힙 묶음 순회의 MVCC 판정, CBRD-28188), 정지 슬롯 이진 탐색(CUBRID에서는 측정으로 기각한 안)

**자식 실행기 (child executor)**:
한 문장에서 root executor와 함께 만들어져 root의 큐, 워커, 깨움 이벤트, 인터럽트를 같이 쓰는 비-root 병렬 부질의 실행기다. 늦은 실행기도 자식 실행기다. 자기 것은 job 수와 통계뿐이므로, root가 사라진 뒤에는 쓸 수 없다.
_Avoid_: 하위 실행기, 중첩 실행기(job 안에서 run_jobs가 도는 상황 이름과 혼동)

**실행기 수명 (executor lifetime)**:
문장의 병렬 부질의 실행기가 존재하는 구간으로, 문장의 실행 시작에서 문장 끝 정리까지다. 문장 끝에는 블록이 어느 정리 경로를 탔든 root와 모든 자식 실행기가 사라지고 블록에 남는 실행기가 없으므로, 같은 플랜의 다음 실행은 늘 새 실행기를 만든다(CBRD-28247).
_Avoid_: 실행기 재사용(캐시된 플랜에 실행기를 남겨 다음 실행이 쓰는 것으로 읽힘)

### key filter 부질의와 B-tree 래치 순서 (CBRD-28421 그릴링 2026-11-26)

**B-tree 래치 순서 (B-tree latch order)**:
한 스레드가 같은 B-tree의 페이지를 기다려서(무조건 래치) 잡을 수 있는 순서로, 루트에서 리프 쪽, 같은 레벨에서는 왼쪽에서 오른쪽이다. 이 순서를 거스르는 이동(내림차순 스캔의 왼쪽 리프)은 조건부 래치로만 하고, 실패하면 쥔 페이지를 놓는다.
_Avoid_: ordered fix(힙 페이지의 VPID 순서 규칙과 혼동), 래치 계층

**key filter 부질의 (key-filter subquery)**:
인덱스 스캔의 key filter 항 안에 든 비상관 부질의다. 상관 부질의가 든 항은 key filter가 되지 못한다. 스칼라 부질의와 표 부질의(ALL·SOME·IN) 모두 부질의 미리 실행으로 스캔 전에 결과가 정해진다(표 부질의는 CBRD-28421의 결정이고, 그 수정 전에는 그 항이 처음 평가될 때 실행된다). 비상관인지는 부질의의 XASL이 바깥 블록의 값을 실제로 묶었는지로 정한다: 재작성으로 바깥 참조가 사라진 부질의도 비상관이고, 더 바깥 블록만 읽는 부질의는 비상관이 아니다(ADR 0069, 2026-12-03).
_Avoid_: 인덱스 부질의, 필터 부질의(data filter의 부질의와 혼동)

**중첩 문장 (nested statement)**:
한 행을 평가하는 도중에 시작되어, 그 평가가 끝나기를 기다리는 다른 문장이다. 상관 부질의, 처음 평가될 때 실행되는 비상관 부질의, 저장 함수가 실행하는 SQL(같은 트랜잭션의 다른 스레드에서 돈다)이 여기에 든다. 중첩 문장은 바깥 스캔이 영구 파일(힙, B-tree)의 페이지를 쥐지 않은 상태에서만 시작한다. 질의 자신의 임시 리스트 파일 페이지는 이 규칙의 대상이 아니다.
_Avoid_: 내부 질의(부질의만 가리키는 것으로 읽힌다), 재귀 질의

**이전 리프 링크 (previous-leaf link)**:
리프 헤더가 왼쪽 이웃 리프를 가리키는 링크로, 내림차순 인덱스 스캔만 따라간다. 리프를 나누거나 합치는 작업은 그 오른쪽 다음 리프의 이전 리프 링크를 같은 시스템 연산 안에서 고친다.
_Avoid_: prev 포인터, 역방향 체인

**래치 대기 포기 (latch give-up)**:
R/W 대기자가 래치 타임아웃(`page_latch_timeout_in_msecs`, 기본 300초)이나 인터럽트로 대기열을 떠나 그 fix가 오류로 끝나는 것이다. 포기한 스레드의 트랜잭션은 lock 대기 시간이 무한이면 시스템이 철회한다(-836, -72).
_Avoid_: 래치 교착 탐지(탐지는 없고 시간으로만 푼다), 희생자 선정

### 스트리밍 해시 조인 (CBRD-28345 그릴링 2026-11-30)

**해시 빌드 노드 (HASHBUILD_PROC)**:
빌드 입력의 행을 임시 리스트 파일에 쓰지 않고 바로 인메모리 해시 테이블과 런타임 필터로 적재하는 `aptr` 실행 노드다. 메모리가 `max_hash_list_scan_size`를 넘으면 파티션 0만 메모리에 남기고 나머지 파티션은 순차 스필 파일로 흘린다.
_Avoid_: 해시 조인 노드(구 `HASHJOIN_PROC`과 혼동), 빌드 리스트

**해시 프로브 단계 (hash probe stage)**:
구동 스캔의 `scan_ptr` 체인에서 함수 벡터(`qexec_execute_hash_probe`)로 동작하는 조인 단계다. 프로브 행이 들어오면 파티션 0 해시 테이블을 바로 찾고, 스필된 파티션의 행은 상위 스캔의 현재 `val_list`와 함께 프로브 스필 파일에 모아 구동 스캔 종료 뒤 Phase 2에서 비운다.
_Avoid_: 해시 리스트 스캔(`scan_manager.c`의 이미 물질화된 파생 테이블 스캔과 혼동), 구 `HASHJOIN_PROC`

**하이브리드 해시 스필 (hybrid hash spill)**:
빌드 중 실제 상주 메모리(버킷·엔트리·ADR 0016 튜플 본문·스필 I/O 버퍼)가 노드당 예산을 넘을 때 파티션 0은 메모리에 유지하고 파티션 `1..P-1`만 순차 `QFILE_LIST_ID`로 내보내는 전환 방식이다. 파티션 0 자체가 예산을 넘기는 극단 스큐에서는 파티션 0도 축출하고 Phase 2에서 스큐 다중 패스로 처리한다.
_Avoid_: `HASH_METH_HYBRID`(이미 물질화된 디스크 빌드 리스트로의 랜덤 점프 방식과 혼동)

**2-웨이브 라딕스 병렬 빌드 (two-wave radix parallel build)**:
`HASHBUILD_PROC`이 병렬 워커로 공유 해시 테이블을 lock-free로 채우는 2단계 프로토콜이다. Wave B1에서 각 워커가 자기 전용 라딕스 버퍼와 로컬 런타임 필터를 채우고, 리더 배리어에서 필터 OR 병합과 공유 버킷 배열 1회 할당을 마친 뒤, Wave B2에서 워커별 서로소 라딕스 슬라이스만 공유 해시 테이블에 삽입해 불변으로 공개한다.
_Avoid_: 프로세스 간 셔플 빌드, 워커별 사본 해시 테이블

**블록 블룸 런타임 필터 (blocked Bloom runtime filter)**:
해시 빌드 중 공통 도메인 정규화 키 해시(`qdata_hash_scan_key(..., UINT_MAX)`)로 단일 64비트 워드 안의 2비트를 세팅해 다중 컬럼·전 타입을 하나의 비트셋으로 거르는 런타임 필터다. 보존 측(`LEFT`·`RIGHT`·`ANTI`)에는 붙지 않으며 4096행마다 통과율을 재서 비효율이면 비활성화한다.
_Avoid_: 정수 전용 exact-set RTF(CBRD-27361 이전 구현), 조인 술어 푸시다운

**스큐 다중 패스 (skew chunked multi-pass)**:
Phase 2에서 단일 스필 파티션의 빌드 행이 노드당 메모리 예산에 다 들어가지 않을 때 빌드 파티션을 예산 이하 청크로 나눠 프로브 파티션을 여러 번 훑는 처리 방식이다. `LEFT`·`SEMI`·`ANTI`의 조기 NULL 방출이나 중복을 막기 위해 프로브 행당 1비트 매치 비트맵(`p2Matched`)을 유지한다.
_Avoid_: 재귀 파티셔닝(동일 키 편중에는 해소되지 않음)

**Phase 2 역할 반전 (Phase 2 role reversal)**:
Phase 2에서 스필된 파티션 쌍의 실제 크기를 비교해 프로브 파티션이 빌드 파티션보다 작으면(`LEFT`·`SEMI`·`ANTI`는 엔트리당 4바이트 매치 플래그 포함) 프로브 파티션을 인메모리 해시 테이블로 올리고 빌드 파티션을 스트리밍 프로브하는 실행 전환이다. `INNER`·`LEFT`·`SEMI`·`ANTI` 전 조인 타입에 적용되며, 보존 측(`LEFT`·`ANTI`)은 청크 스캔 뒤 미매치 엔트리를 방출한다(ADR 0072).
_Avoid_: 계획 시점 빌드/프로브 교체(컴파일 시점 결정과 혼동), `RIGHT OUTER` 계획 재작성

**Phase 2 웨이브 장벽 (Phase 2 wave barrier)**:
병렬 Phase 2에서 리더가 모든 워커에게 한 번에 나눠 준 일(웨이브)을 마친 워커가 다음 웨이브나 단계의 끝을 기다리는 자리다. 리더는 모든 워커가 이 자리에 올 때까지 다음 웨이브를 내지 않는다. LIMIT 이나 오류로 일찍 멈춘 워커도 리더가 단계를 끝낼 때까지 여기서 기다리므로, 이 자리의 워커는 안쪽 스캔의 페이지를 쥐지 않는다(CBRD-28689).
_Avoid_: 웨이브 대기(무엇을 기다리는지 드러나지 않음), 배리어(2-웨이브 라딕스 병렬 빌드의 리더 배리어와 혼동)

**직렬→병렬 프로브 교환 큐 (probe exchange queue)**:
구동 스캔이 `parallel_scan_page_threshold` 미만이라 직렬로 실행되는 `scan_ptr` 체인(`A nl B nl C hj D hj E` 등)에서 첫 해시 프로브 단계 직전의 실제 누적 패킹 바이트가 `parallel_hash_join_page_threshold`를 넘을 때 `compute_parallel_degree`로 워커를 예약해 이후 행을 공유 유계 MPMC 버퍼 풀(`free_q` ↔ `work_q`)로 넘겨 병렬 프로브하는 전환 계층이다(ADR 0073).
_Avoid_: 프로세스 간 테이블 큐, 해시 키 셔플 분배

**유계 MPMC 버퍼 풀 큐 (bounded MPMC buffer-pool queue)**:
`parallel_query::thread_safe_queue` 기반의 2-큐(`free_q`, `work_q`) 버퍼 재활용 구조다. 고정 개수 풀 버퍼로 메모리와 역압을 제한하며, 시퀀스 번호 링 버퍼·Dekker 대기자 깨우기·`abort()` 양방향 깨우기로 lost wakeup과 큐 포화 중단을 방지하고, 기본 버퍼보다 큰 행은 풀 토큰에 단일 행 `oversize_data`를 부착해 원자적으로 전송한다.
_Avoid_: 무제한 큐, 락 기반 리스트 큐

### 공유 리스트 파일의 읽기 래치 (CBRD-28243 그릴링 2026-12-03)

**읽기 전용 리스트 스캔 (read-only list scan)**:
리스트 파일의 튜플을 읽기만 하고 그 페이지를 제자리에서 고치지 않는 스캔이다. 리스트 스캔은 따로 밝히지 않으면 읽기 전용이고, 튜플 페이지와 오버플로 튜플의 연속 페이지를 모두 READ 래치로 잡는다. 읽기 전용 리스트 스캔끼리는 같은 리스트를 여러 스레드가 동시에 읽어도 페이지 래치를 기다리지 않는다.
_Avoid_: 공유 스캔, 래치 없는 스캔(`pgbuf_simple_fix`의 fix 수만 올리는 읽기와 혼동)

**제자리 갱신 리스트 스캔 (in-place updating list scan)**:
스캔이 서 있는 페이지의 튜플 값을 그 자리에서 덮어쓰는 리스트 스캔으로, WRITE 래치를 쓴다고 스스로 밝힌 스캔만 해당한다. 한 스레드만 읽는 리스트에서만 열린다.
_Avoid_: 쓰기 스캔(리스트에 튜플을 덧붙이는 것과 혼동)

**공유 리스트 파일 (shared list file)**:
한 질의 안에서 둘 이상의 스레드가 동시에 읽는 리스트 파일이다. 병렬 리스트 스캔이 읽는 리스트, 그 워커들이 조인의 안쪽이나 부질의에서 다시 읽는 같은 CTE·뷰의 리스트가 여기에 든다. 여러 스레드가 읽는 동안에는 어떤 스레드도 이 리스트에 쓰지 않는다.
_Avoid_: 공유 임시 파일, 캐시된 리스트(질의 결과 캐시의 리스트와 혼동)

### 자동 병렬과 parallelism 0·1 (CBRD-28201 그릴링 2026-12-04)

**자동 병렬 (automatic parallel execution)**:
`PARALLEL` 힌트가 없는 문장에서 서버가 `parallelism` 파라미터를 보고 고르는 병렬 실행이다. 스캔, 해시 조인, 머지 조인, 정렬, 부질의 병렬 실행이 모두 같은 규칙을 따라 `parallelism`이 2 이상일 때만 켜지며, 0과 1은 똑같이 자동 병렬을 끈다(CBRD-28201). `PARALLEL(n)` 힌트로 켜는 병렬은 자동 병렬이 아니다.
_Avoid_: 기본 병렬, 파라미터 병렬(`parallelism`이 힌트 병렬의 상한도 정한다고 오해)

**본질의 힌트 (main query hint)**:
최상위 질의 블록에 쓴 `PARALLEL` 힌트다. 부질의 병렬 실행을 할지는 본질의 힌트와 `parallelism`만 정하고, 부질의 블록 안에 쓴 `PARALLEL` 힌트는 그 블록의 스캔과 정렬의 병렬 수준만 정한다(CBRD-28201). 최상위가 UNION 같은 집합 연산이면 힌트를 쓸 자리가 없어 본질의 힌트가 없는 것으로 본다.
_Avoid_: 문장 힌트(어느 블록의 힌트인지 불명), 부질의 힌트(부질의 블록 안의 힌트와 혼동)

### 세션 오케스트레이션 (cubrid-orchestrate 그릴링 2026-12-06, ADR 0080)

**오케스트레이터 세션 (orchestrator session)**:
사용자와 대화하면서 작업 세션을 열고 닫고, 일을 넘기고, 작업 세션의 확인 요청에 답하고, 스킬을 고치는 Claude 세션이다. 빌드, CTP, 스모크 같은 실행은 하지 않는다.
_Avoid_: 메인 세션, 리드(lead, 실행을 직접 하는 쪽), 수퍼바이저

**알림 세션 (notifier session)**:
메일 채널의 `sonnet` 방식에만 있는 세션이다. GitHub 알림 메일과 시작할 때 한 번 읽은 GitHub·JIRA의 변동을 채널로 받아, 볼 것만 가려 오케스트레이터 세션에 알린다. 하루치 문맥을 갖고, 매일 04:00에 비운다. 일은 하지 않는다(ADR 0104).
_Avoid_: 감시 봇, 폴러, 알림 워커

**메일 채널의 방식 (judge mode)**:
무엇이 알림을 가리는지다. `decisions`(기본값)는 hc 터미널 `mail`의 프로그램이 규칙과 Decisions API로 가려 오케스트레이터 세션에 바로 주고, `sonnet`은 알림 세션이 가린다. 두 방식의 규칙은 같고, 받는 쪽은 언제나 하나다(ADR 0104).
_Avoid_: 알림 모드(권한 모드와 혼동), 제미나이 모드

**작업 세션 (work session)**:
JIRA 이슈 하나를 맡아 그 이슈의 구현, 리뷰, 검증을 직접 실행하는 세션으로, 그 이슈의 lead다. 오케스트레이터 세션이 열고, 일이 끝나면 닫는다.
_Avoid_: 워커(병렬 쿼리 워커와 혼동), 서브에이전트, 담당 세션

**첫 리뷰 요청 (initial review request)**:
내가 아직 리뷰하지 않은 PR에 리뷰어로 지정되는 것이다.
_Avoid_: 리뷰 요청(첫 요청과 증분 요청을 가리지 못함)

**증분 리뷰 요청 (incremental review request)**:
이미 리뷰한 PR의 작성자가, 리뷰를 다시 요청하거나 지적에 대한 대응을 마쳤다고 코멘트로 알리는 것이다. 다시 읽을 범위는 직전 리뷰 이후의 변경이다. 내가 승인한 PR에서는 다시 요청하거나 나를 부를 때만 증분 리뷰 요청이다.
_Avoid_: 재리뷰 요청(GitHub의 재요청 버튼만 뜻하는 것으로 읽힘)

**확인이 필요한 댓글 (comment needing my check)**:
나에게 답이나 행동을 요구하는 JIRA 댓글이다. 나에게 하는 질문이나 요청, 실패했거나 판단이 필요한 QA·리뷰 결과가 해당한다. 성공만 알리는 QA 결과와 단순 공유는 해당하지 않는다.
_Avoid_: 새 댓글(전부 알리는 것으로 읽힘)

**머지 준비 완료 (ready to merge)**:
엔진 PR의 required gha-ci 검사가 모두 green이고 APPROVED 리뷰가 하나 이상 있는 상태다. temporary exclusion 아래의 green도 해당한다(ADR 0076). `Check TC PRs`도 required 검사이며, TC PR이 TC develop과 충돌할 때만 막는다(ADR 0093).
_Avoid_: CI 통과(승인 조건이 빠짐), 머지 가능(GitHub의 mergeable 상태와 혼동)

**동시성에 닿는 변경 (concurrency-touching change)**:
둘 이상의 스레드, 프로세스, 트랜잭션이 함께 보는 상태나, 그들이 그 상태에 손대는 순서를 바꾸는 변경이다. latch, lock, mutex와 atomic, MVCC와 vacuum, 병렬 쿼리 워커가 리더와 함께 쓰는 자료, page buffer, WAL·recovery·crash 경로, 스레드 사이의 상태 기계, 공유 캐시가 해당한다. 한 스레드 안의 쿼리 의미, parser와 optimizer, 타입과 도메인 결정, 에러 메시지는 해당하지 않는다. TLA+ 검증은 이런 변경에만 쓴다(ADR 0082).
_Avoid_: 동시성 PR(판정 근거가 diff가 아닌 인상으로 읽힘), stateful 변경

### NATURAL JOIN의 조인 조건 (CBRD-28680 그릴링 2026-12-08, ADR 0086)

**NATURAL JOIN 조인 항 (natural join term)**:
NATURAL JOIN이 두 입력의 같은 이름 컬럼 쌍마다 만드는 `l.c = r.c` 등치 조건이다. 양쪽 컬럼 참조는 ON 절에 직접 쓴 참조와 같은 타입(정밀도, scale, 정렬규칙)을 가진다. 그래서 NATURAL JOIN은 어느 조인 방법에서나 같은 컬럼의 명시 ON 등치 조인과 같은 결과를 내고, 정렬규칙이 맞지 않으면 같은 에러를 낸다.
_Avoid_: 자연 조인 조건(만들어진 항인지 사용자가 쓴 조건인지 가리지 못함)

### 유닛테스트와 선택 실행 (#698 그릴링 2026-12-10, cubrid-unit-test)

**항목 (ctest item)**:
ctest가 하나로 돌리는 테스트(`add_test` 하나). 선택 실행이 고르는 단위이며, 한 바이너리를 `--gtest_filter`로 여러 항목에 나눌 수 있다. 항목 하나는 기능 하나를 덮는다.
_Avoid_: 테스트 케이스(`TEST` 하나를 뜻함), 스위트(항목들의 모음)

**선택 실행 (selective unit-test run)**:
바뀐 함수의 줄을 실행한 적이 있는 항목만 골라 돌리는 일. 무엇을 실행했는지는 커버리지 지도가 알려 주고, 어떤 항목도 실행하지 않은 바뀐 함수는 테스트를 더하라는 신호로 멈춘다. 전체 실행으로 때우지 않는다.
_Avoid_: 영향 받는 테스트(근거 없이 고른 집합), 스모크(구현 루프의 리드 자체 확인)

**커버리지 지도 (coverage map)**:
한 커밋에서 항목마다 실행한 소스 줄을 적은 기록. 전체 실행 때 만들고, 테스트를 더한 커밋에서는 그 항목만 다시 잰 부분 지도를 그 위에 겹친다.
_Avoid_: 소유표(파일 단위로 사람이 적는 표, 선택에 너무 거칠다)

**바뀐 함수 (changed function)**:
`<base>`와 바뀐 코드 사이에서 코드 줄이 다른 함수. 주석과 공백만 바뀐 함수는 바뀐 함수가 아니다.

**경로 테스트 (path test)**:
TLA+ 스펙에서 TLC가 고른 경로대로 엔진 코드를 한 단계씩 움직이고, 단계마다 코드 상태를 모델 상태와 비교하던 항목. trace validation(실제 실행 기록을 스펙이 받아들이는지)의 반대 방향이다. 2026-12-20 사용자 결정으로 은퇴했다: 엔진 PR에 넣지 않고, 검증된 모델은 `docs/tla/<key>/`에 남는다. 옛 MAP.md의 path test 기록은 이력이다.
_Avoid_: 모델 기반 테스트(범위가 넓음)

### 여러 바깥 테이블 값의 키 조건 (CBRD-28841 그릴링 2026-12-11, ADR 0091)

**다중 노드 키 조건 (multi-node key term)**:
세 개 이상의 테이블을 읽는 조건 가운데, 한 테이블 X의 컬럼을 나머지 테이블들의 값과 비교해 X 인덱스의 key range가 될 수 있는 것이다(`u.id = p.owner OR u.id = c.user_id`, `u.id = p.a + c.b`, `u.id IN (p.a, c.b)`). 나머지 테이블이 모두 조인된 뒤 X를 마지막으로 붙일 때에만 X를 읽는 idx-join의 키가 된다. INNER JOIN에서는 나머지 테이블이 한 partition일 때 합치지 않은 구성과 X의 partition을 합친 구성을 모두 계획해 더 싼 쪽을 고른다(ADR 0091). 인덱스를 쓸 수 없는 세 테이블 조건(`p.a + c.b > u.x`)은 여기에 들지 않는다.
_Avoid_: hyper-edge(세 테이블 이상을 읽는 모든 조건을 조인 간선으로 보는 일반화로 읽힘), 3-노드 조인 항(조인 간선으로 분류되는 두 테이블 조건과 혼동)

### 값의 비교와 바인드 타입 (엔진 동작 사실, auto-memory에서 옮김 2026-12-14)

**같게 비교되는 다른 값 (equal-comparing distinct values)**:
비교로는 같지만 바이트가 다른 값의 부류로, DOUBLE·FLOAT의 `-0.0`과 `0.0`, TZ 타입, `allow_index_opt`가 아닌 collation의 문자열이다. 인덱스는 이런 값들을 한 키로 처음 넣은 행의 값으로 저장하므로, 키에서 값을 읽는 경로(covering, key filter)는 모든 행에 그 값을 돌려준다(`(1, -0.0), (1, 0.0)`을 covering하면 `-0` 두 번). `ceil`·`round`·`trunc`가 (-1, 0)의 값에서 `-0`을 만든다. utf8_bin에서 끝 공백만 다른 문자열은 두 키로 남는다.
_Avoid_: 중복 키(실제로 같은 값과 혼동)

**NULL 최하위 전순서 (NULL-lowest total order)**:
`tp_value_compare (a, b, coercion, total_order=true)`가 NULL을 가장 작은 값으로 두는 비교 순서다. 도메인의 `type->cmpval`에는 NULL 처리가 없어 NULL에서 assert하므로, 빈 파티션이 NULL 누적값을 남기는 클래스 계층·파티션 MIN/MAX 병합(`qdata_evaluate_aggregate_hierarchy`)은 이 순서에 기대고 있다. 같은 타입 사이의 변환도 "변환 없음"이 아니다: `tp_value_find_converter`는 CHAR→CHAR, NUMERIC→NUMERIC에 정밀도 변환기를 준다.
_Avoid_: cmpval 비교(NULL을 다루는 것으로 읽힘)

**MIDXKEY 열 도메인 사슬 (MIDXKEY column domain chain)**:
다중 열 인덱스의 키 타입(`key_type->setdomain`, `domain_key_column`)에서 꺼낸 열 도메인으로, `next`가 다음 열의 도메인을 가리킨다. 홀로 쓰면 `tp_value_coerce`가 그 사슬에서 도메인을 고르고(DOUBLE 첫 열에 넣은 INT 값이 INT로 남음), 스트림·도메인 캐시에 사슬이 실려 다른 문장까지 망가뜨린다. 강제 변환·regu·스트림·캐시에 넘길 때는 `domain_copy_one`으로 그 열만 복사한다(CBRD-27583 4.4).
_Avoid_: 열 도메인(독립된 도메인으로 읽힘)

**바인드 위치 도메인 (bind position domain)**:
사용자 바인드 위치 하나에 붙는 기대 도메인(`host_var_expected_domains[index]`)이다. 재작성이 복사한 호스트 변수 노드도 같은 위치를 가리키므로, 복사본을 타입 짓는 일은 원래 쓰임까지 타입 짓는다: MAYBE 호스트 변수를 CAST로 감싸면 타입 검사의 PT_CAST 가지가 `pt_preset_hostvar`로 그 위치를 정한다(CBRD-27583, CI shell itrack_1003147·bug_bts_15228/15229). 호스트 변수 노드는 실행 때 다시 컴파일해도 MAYBE로 남는다.
_Avoid_: 복사본 도메인

**기대 도메인 없는 바인드 (unexpected-domain bind)**:
INT·BIGINT 컬럼과 비교(`=`, `IN`, key range)되는 바인드로, develop 파서가 기대 도메인을 주지 않아 클라이언트가 캐스트하지 않고 값의 타입이 답을 정한다(`id IN (?, ?)`에 1, 2.5 → 1행). VARCHAR·DATE 컬럼과 비교되는 바인드는 컴파일 때 타입이 정해져 클라이언트가 캐스트한다. 자동 파라미터는 리터럴의 타입을 갖지만 한 플랜이 다른 타입의 리터럴도 받는다.

**분석 함수 첫 바인딩 (analytic first binding)**:
develop의 `qdata_evaluate_analytic_func`가 실행마다 처음 만난 NULL 아닌 값으로 함수의 도메인과 피연산자 타입을 정하는 일로, 값은 바꾸지 않는다. 변환은 함수가 값을 읽을 때 한다(SUM·AVG의 문자열은 도메인으로, MEDIAN·PERCENTILE은 모든 값, DISTINCT 리스트). 첫 값을 변환하면 그 변환이 실행당 한 번이라 두 번째 파티션부터 다른 타입으로 더해져, `avg(?) over (partition by i1)`의 NUMERIC 바인드가 파티션마다 DOUBLE·NUMERIC으로 갈린다(PR 8022).
_Avoid_: 첫 값 변환

### 재작성과 부질의 (엔진 동작 사실, 2026-12-14)

**상관 수준 (correlation level)**:
부질의가 읽는 가장 가까운 바깥 블록까지의 거리(`info.query.correlation_level`; 1 = 바로 바깥, 0 = 비상관)로 이름 해석이 정한다. 재작성(`pt_fold_const_expr`의 `TRUE OR x`, `qo_reduce_equality_terms`)이 이름을 지워도 다시 세지 않고, 플래너의 `get_local_subqueries_pre`가 1을 0으로 바꾸는 일은 더 먼 블록을 읽는 부질의에도 일어나므로 0이 비상관을 보장하지 않는다. 2 이상은 이름 해석이 아니라 재작성(`pt_set_correlation_level`, `pt_uncorr_post`)이 제 셈으로 쓰고 aptr 리스트 배치가 그 수를 따른다. 플래너가 "이 블록"으로 읽는 값은 1뿐이다.
_Avoid_: 상관 여부(있다/없다로 읽힘), 심볼 스택 깊이(목록의 앞 질의 프레임이 남아 중첩과 다름)

**문장 전체 거짓 접기 (whole-statement false folding)**:
WHERE가 늘 거짓인 SELECT를 컴파일 때 행 없는 문장으로 접는 일(`pt_false_where`)로, 접힌 문장은 XASL이 없어 `;plan`이 아무것도 찍지 않는다. 집계만 있고 GROUP BY가 없는 SELECT(`count(*)`)는 한 행을 돌려줘야 하므로 접지 않는다(CBRD-28774).

**질의로 남는 자리 (stay-query position)**:
문장이 실행하거나 행·열을 가져오는 질의의 자리다: 맨 바깥 SELECT, INSERT·REPLACE가 행을 가져오는 SELECT(트리거 동작 안의 것 포함), CREATE TABLE ... AS SELECT와 뷰의 질의. 갈래가 모두 상수 거짓인 집합 연산도 이 자리에서는 0행 질의로 남는다(CBRD-28385, CBRD-29057). 부질의와 파생 테이블 안에서는 같은 집합 연산이 빈 집합 값으로 접힌다(CBRD-27957).
_Avoid_: stays_query 표시(이 자리를 컴파일러에 알리는 수단의 이름), 맨 바깥 질의(INSERT의 SELECT는 맨 바깥이 아니어도 이 자리다)

**미리 실행 오류 (precompute error)**:
부질의 미리 실행에서 난 오류로, 스캔이 열리기 전에 문장의 오류가 된다(ISO/IEC 9075-2 6.3.3.3, CBRD-28637 결정 2026-12-05). 왼쪽이 컬럼인 `x >= SOME (subq)`는 `(select distinct min(..))` 파생 테이블과의 조인으로 바뀌어 미리 실행 이전에도 스캔 전에 돌았고, 왼쪽이 NULL로 접힌 형태만 #8782 전에 게으르게 남았다.

**부질의 캐시 종료 묶음 (subquery cache end batching)**:
`/*+ QUERY_CACHE */` 부질의는 각자 한 쿼리로 실행되지만 클라이언트가 그 쿼리의 끝내기 요청을 뒤 요청에 실어 보내는 일이다. csql에서는 처음 다섯 개가 여섯 번째 실행 전에, 나머지는 주 쿼리와 함께 끝나고, JDBC(CAS)·PL/CSQL 커서는 커밋·닫기에서야 끝낸다. 그래서 주 쿼리의 캐시 조회가 "등록된" 경로를 타는 것은 csql에서 이미 끝난 부질의뿐이다(CBRD-28638). select list에서 저장 함수를 부르는 문장은 캐시 없이 돈다.

**저장 함수 안 SELECT의 스냅샷 (stored-function nested snapshot)**:
READ COMMITTED에서 SELECT가 부른 저장 함수 안의 SELECT가 바깥 문장에도 새 스냅샷을 주는 일로, 바깥 인덱스 스캔이 문장 도중 다른 세션이 커밋한 삭제를 본다. 쿼리 안 DML 금지(CBRD-27579, `ER_SP_DML_IN_QUERY`)는 이것을 막지 않으므로 저장 함수를 부르는 블록은 bitmap heap scan을 쓰지 않는다(PR #8627).

### 실행기와 저장 (엔진 동작 사실, 2026-12-14)

**분할 테이블 루트 힙 (partitioned root heap)**:
분할 클래스 자체의 heap으로, 비어 있다고 가정할 수 없다: `ALTER ... PARTITION BY`·`REORGANIZE PARTITION`은 행을 루트에 둔 채 `UPDATE [class] SET key=key`(S_UPDATE 스캔)로 파티션에 옮긴다. 스캔이 루트를 건너뛰고 첫 파티션으로 들어가는 것은 `scan_op_type == S_SELECT`(FOR UPDATE 포함)이고 프루닝된 경우뿐이다(CBRD-25759). 이 규칙을 어긴 CBRD-27548 시도는 CTP sql 75건에서 행을 잃었다.

**리스트 열의 늦은 도메인 (list column late domain)**:
#7866 이후 임시 리스트의 튜플 배치는 열 도메인(`type_list.domp`)에서 오므로, DB_TYPE_VARIABLE 열은 첫 값이 도메인을 정하고(`qfile_tuple_resolve_column`) CONNECT BY 리스트는 그 뒤에 도메인을 복사한다. 리스트를 열거나 domp를 바꾸는 코드는 첫 행 전에 도메인을 정하고, 바꾼 뒤 `qfile_set_layout`을 다시 부르며, `QFILE_TUPLE_RECORD`는 `QFILE_TUPLE_RECORD_INITIALIZER`로만 초기화한다(`{ NULL, 0 }`은 -1이어야 할 필드를 0으로 둔다).

**XASL clone 풀 (XASL clone pool)**:
XASL 캐시 엔트리마다 있는 clone의 LIFO 풀로, 병렬 스캔 워커(`task::clone_xasl`)도 다른 세션의 리더들과 같은 풀에서 꺼내고 돌려준다. `qexec_clear_xasl`이 지우지 않는 상태는 다음 사용자에게 남으므로, 워커가 clone을 바꾸면 `finalize ()`에서 늘 되돌린다(CBRD-27484의 파티션 BTID, accumulator 도메인). 혼자 도는 세션은 제 clone을 다시 받으므로 이런 결함은 동시 세션에서만 보인다. 워커 스캔은 `qexec_clear_xasl`의 proc 타입 분기에서 닫힌다.

**row by row gather (행 단위 모음)**:
병렬 스캔이 결과를 행마다 리더에 넘기는 모음 방식(`RESULT_TYPE::XASL_SNAPSHOT`, `ROWNUM < n` 같은 항)이다. 이때만 메인 스레드가 바깥 행마다 파티션 프루닝(`xasl_unpack_info_ptr` 교체)을 하는 동안 늦은 워커가 아직 clone할 수 있다; buildvalue·mergeable list에서는 워커가 제 clone으로 조인과 프루닝을 다 한다. 태스크는 push 때 세어지고 `wait_workers ()`가 모두 기다린다.
_Avoid_: 스냅샷 모음(XASL 스냅샷과 혼동)

**파티션 이동 때 inner 다시 열기 (inner reopen at partition move)**:
일부만 병렬인 분할 바깥 테이블이 다음 파티션으로 옮겨 갈 때, 바깥 행마다 열리지 않는 TARGET_LIST inner는 블록 순회기가 다시 연다. 그래서 보통 NL 조인은 새지 않고, 바깥 행마다 여는 inner(semi·anti)의 이동 재설정만 끝난(S_ENDED) 스캔을 되감는다(CBRD-28237).

**병렬 실행과 저장 함수 (parallel execution and stored functions)**:
DB 서버를 다시 부르는(테이블 읽기, NEXT_VALUE) 저장 함수는 `PARALLEL_ENABLE`로 만들 수 없다. select list의 PARALLEL_ENABLE 아닌 함수는 병렬을 끄지 않는다: 병렬 스캔이 row by row로 모으고, 워커는 바깥 행만 넘기며 조인 inner와 함수는 리더에서 돈다(`task::row_body`가 `XASL_SNAPSHOT`에서는 `join_rows`를 부르지 않는다; develop a06e9f5af5에서 NL inner의 MEMOIZE miss가 row by row는 직렬과 같은 3, mergeable list는 워커 4개가 3씩 12, cubrid-testcases#5259 리뷰). 단순 projection의 병렬 heap scan은 batch 경로를, 집계 질의(`count ()`, `sum ()`)는 row 경로(`next_qualified_slot_with_peek`)를 탄다(CBRD-28370).

**heap 페이지 보유 규칙 (heap page hold rule)**:
인덱스 조회는 모든 경로(직렬, 워커, 해시 빌드, Phase 2)에서 행마다 heap 페이지를 놓고, 순차 스캔(heap, bitmap heap)은 fixed 또는 cached로 읽는다는 결정이다(CBRD-28689 결정 C, 답글 4780890). 행 사이에 페이지를 쥐면 두 순환(CBRD-28426, wave barrier)과 다른 세션 DML 대기가 생기므로 JOB 19d·10c·3a–c의 퇴보는 받아들였다. UPDATE·DELETE 대상 heap 스캔(COMPOSITE_LOCK 규칙)은 그대로 두고, 가장 안쪽이 아닌 bitmap heap 단계는 CBRD-28805가 맡는다.

**해시 GROUP BY 축출 spill (hash GROUP BY eviction spill)**:
해시 GROUP BY가 LRU로 그룹을 내쫓고, 키마다 다시 만든 그룹이 3번에 이르면 내쫓긴 그룹을 64개 해시 파티션에 쓰는 방식이다(CBRD-28181). PostgreSQL HashAgg식 spill(내쫓지 않고 새 키의 원 행을 쓰고 파티션 수를 한 번 정함)은 사용자 결정(2026-11-23)으로 기각했다: 섞인 키에서 −6..−48%지만 키 순서 입력에서 +93%, 거의 고유한 키에서 +11%이고, 서버에는 그룹 수 추정치가 없다(`xasl->cardinality`는 클라이언트 전용).
_Avoid_: PG식 spill

**temp 페이지 자기 victim (temp page self victim)**:
LRU zone 3에서 unfix된 temp 페이지를 unfix한 스레드가 스스로 direct victim으로 배정하는 일로(`PGBUF_SHOULD_IGNORE_UNFIX`가 temp 볼륨에서 참), 페이지는 제 LRU 리스트에 남는다(PR #8713 리뷰의 TLA+ trace 검증).

**OOS 레코드 플래그 (OOS record flags)**:
OOS 도입 뒤 레코드 헤더 플래그는 `OR_RECORD_FLAG_MASK`(0x1f, `OR_RECORD_FLAG_HAS_OOS` 0x08 포함)이고, MVCC 헤더 크기 표(8칸)는 `& OR_RECORD_MVCC_FLAG_MASK`(0x07)로만 색인한다. 압축되는 값(`repeat ('x', N)`)은 OOS로 가지 않는다.

**섹터 순서 스캔 열기 비용 (sector-order scan open cost)**:
섹터 기반 힙 스캔이 열 때 섹터 표를 모으는 비용으로, perf-node0에서 섹터당 약 85 ns였다(2,393섹터에서 `LIMIT 1` 열기 0.43 → 0.58 ms, 11,913섹터·12 GB에서 1.45 ms, 파티션 다시 열기 +5%, 12 GB에서 열기 옆 INSERT p99 1.25 → 2.2 ms; CBRD-28043, 2026-11-16).

**인덱스 빌드 병렬 차수 (index build degree)**:
`btsort_compute_parallel_degree`가 정하는 정렬 워커 수로, 보통 빌드는 2 + floor(log2(heap 페이지 / 2048))를 `index_build_parallelism`(없으면 `parallelism`)로 자르고, no-logging 빌드는 min(코어, 32, 섹터 수)로 `parallelism`을 보지 않으며(`max_parallel_workers`로만 잘림), ONLINE은 `PARALLEL n`(≤16)이다. 워커 정렬 메모리는 `sort_buffer_size`가 아니라 `index_build_buffer_size`(기본 2M)이고 병합 fan-in이 4(`BTSORT_MAX_HALF_FILES`)라 큰 빌드는 여러 패스로 병합한다(workspace #433).

**loaddb 재시작 줄 (loaddb restart line)**:
`loaddb -i`가 실패한 문장에서 멈추며(종료 코드 3) 찍는 `Restart loaddb with '-i <file>:<line>'` 안내다. 롤백은 마지막 커밋 이후 전부라(기본 주기 10240, unloaddb의 인덱스 파일은 끝에 COMMIT WORK 하나) 대개 파일 전체가 되돌아가 안내가 1줄이고, `-c`로 다시 돌리면 이미 만든 것에서 `already defined`가 난다. no-logging 인덱스 빌드의 -1377(`ER_BT_LOAD_NOTIFY_VACUUM_LIMIT`)은 CBRD-28021부터 쓰이지 않는다.

**스레드 엔트리 free stack (thread entry free stack)**:
`cubthread::manager`가 스레드 엔트리를 내주는 LIFO 스택으로(`claim_entry`는 맨 위를 꺼내고 `retire_entry`는 맨 위에 넣음), `create_context`는 `private_lru_index`·`m_is_private_lru_enabled`를 지우지 않는다(`retire_context`·`recycle_context`만 지움). 그래서 `claim_entry`·`retire_entry`를 직접 부르는 스레드(연결 워커, fold의 세션·채널 스레드)는 엔트리에 묶은 것을 스스로 지운다. 요청 워커 풀은 부팅 때 워커를 띄우고, 태스크를 한 번 돈 워커만 `thread_worker_timeout_seconds` 유휴 뒤 멈추며 깨끗한 엔트리를 맨 위에 넣는다.

### PR 리뷰 판정 (cubrid-pr-review 그릴링 2026-12-16)

**문제 판정 (problem verdict)**:
PR 의 diff 를 읽기 전에, JIRA 이슈가 말하는 것이 실제로 고쳐야 할 문제인지 develop 빌드에서 재현해 정한 판정. 값은 다섯: 실제 문제 / 스펙상 문제 아님(SQL 표준이나 CUBRID 매뉴얼이 약속하지 않는 동작을 기대함, 예: ORDER BY 없는 결과의 행 순서) / 현장에서 안 쓰는 형태(재현되지만 실제 워크로드가 지나지 않는 경로) / 재현 안 됨 / 스펙 밖이지만 다른 엔진은 함(PostgreSQL 이나 Oracle 이 기대대로 동작해 CUBRID 도 그쪽으로 바뀔 여지가 있음).
_Avoid_: 이슈 검증(PR 이 이슈를 해결했는지와 헷갈림), 타당성

**develop 대비 달라지는 것 (develop difference)**:
PR 때문에 develop 과 다르게 동작하게 되는 모든 형태 — 새로 거절되는 문장, 직렬로 바뀌는 실행, 꺼지는 최적화, 바뀌는 오류 코드, 호출처로 닿는 이웃 기능. 문제 판정이 필요로 하지 않는 차이는 리뷰 지적 사항이다.
_Avoid_: 부작용(범위가 흐림), 회귀(develop 에서 되던 것이 안 되는 경우만 가리킴)

### 런타임 메모리 관리 (CBRD-28848 그릴링 2026-12-17)

**런타임 메모리 (runtime memory)**:
서버의 공유 버퍼·공유 캐시(페이지 버퍼, 로그 버퍼, XASL/필터/리스트 캐시 등)를 제외한, 스레드·요청·질의 실행 중에 동적으로 할당하고 수명이 끝나면 회수하는 메모리 영역 전체다. 조정 가능한 작업 메모리, 비조정 런타임 메모리, 스레드 재사용 풀의 합으로 집계한다.
_Avoid_: PGA(타 제품 용어), 작업 메모리(조정 가능 영역만 가리키는 하위 개념과 혼동)

**작업 메모리 (work memory)**:
런타임 메모리 가운데 메모리 압박 시 디스크 스필이나 캐시 중단으로 사용량을 줄일 수 있는 조정 가능(tunable) 영역이다. 외부 정렬, 해시 조인, 해시 GROUP BY, 해시 리스트 스캔, 메모이즈, 부질의 결과 캐시, 분석함수 스트림 버퍼 등이 속한다.
_Avoid_: 런타임 메모리(비조정 영역까지 포함하는 상위 개념과 혼동), private 힙

**비조정 런타임 메모리 (untunable runtime memory)**:
런타임 메모리 가운데 실행 도중 스필로 줄일 수 없는 영역이다. 요청·질의 실행 컨텍스트, 식 평가·컴파일 임시 버퍼, 결과 임시 파일 버퍼, 세션 상태 등이 속하며, 서버 목표치에서 먼저 차감되어 작업 메모리 가용분을 줄이고 하드 상한 초과 시 회수 뒤 중단 순위의 기준이 된다.
_Avoid_: 작업 메모리, 누수 메모리(정상 점유와 혼동)

**스레드 재사용 풀 (thread freeable pool)**:
질의·요청이 끝난 뒤 운영체제에 즉시 반환하지 않고 다음 요청이 시스템 콜 없이 재사용하도록 스레드가 보관하는 빈 메모리 블록 집합이다. 서버 전체 런타임 메모리 총량에 포함되며, 평상시에는 스레드마다 1 MiB까지 남기고, 스레드를 반납하거나 워커가 5초 동안 놀면 64 KiB까지 줄이며, 하드 상한 압박 시 0까지 즉시 비운다.
_Avoid_: 캐시(공유 캐시와 혼동), 누락 버퍼(총량 집계에서 빠진다는 오해)

**질의 수명 컨텍스트 (query-lifetime context)**:
단일 RPC나 단일 스레드 수명을 넘어 한 질의가 끝날 때까지 살아야 하는 런타임 메모리 컨텍스트(`query_ctx`, `QMGR_QUERY_ENTRY`에 부착)다. RPC를 넘는 결과 리스트·임시 파일 버퍼와 병렬 워커↔리더 사이 공유 객체를 품으며, 스레드별 샤드·O(1) 샤드 소유권 이전(`rtmem_qctx_adopt_detached_shards`, 떼어진 샤드를 모두 인수)·스트리밍용 락프리 MPSC `remote_free`와 참조 카운트 기반 지연 파괴로 수명을 제어한다.
_Avoid_: 전역 힙(질의 종료 시 회수되지 않는 `malloc`과 혼동), 요청 힙(단일 RPC 끝에서 비워지는 스레드 전용 런타임 힙과 혼동)

**정렬 버퍼의 틈 (sort buffer gap)**:
정렬 버퍼에서 앞 끝부터 채우는 행과 뒤 끝부터 채우는 포인터 사이에 남은, 아직 아무도 쓰지 않은 가운데 부분이다. 틈은 런타임 메모리로 세지 않으며, 정렬이 틈에 쓰기 직전에 512 KB씩 줄이고 그만큼 센다(CBRD-29477).
_Avoid_: 여유분(받았지만 쓰지 않은 메모리로 읽힘. 틈은 운영체제가 아직 주지 않은 자리다), 조각(버퍼가 여러 덩어리라는 오해)

**증가 늦추기 (growth slowing)**:
런타임 메모리 총량이 `runtime_memory_limit`의 90%를 넘었을 때, 새 블록을 받은 스레드가 받은 양만큼 쉴 시간을 적어 두고 다른 스레드가 자기를 기다릴 수 없는 자리에서 쉬는 것이다. 쉴 시간은 한 번에 최대 1초이고 다음 문장으로 넘어가지 않는다. 질의를 실패시키지 않으며, 한도를 넘은 문장의 중단(`-3`)과는 다른 단계다(CBRD-28848).
_Avoid_: 중단(문장이 오류로 끝나는 다음 단계와 혼동), 멈춤선(채택하지 않은 안)

**안전장치 회수 (safety-net reclaim)**:
주 해제 경로(개별 해제 — 샤드 이전 뒤 로컬 해제, 스트리밍용 `remote_free`, 요청 내 `db_private_free`)에서 누락된 메모리가 있더라도 질의 종료(`query_ctx` 참조 카운트 0)나 요청 종료(`db_clear_private_heap`) 시점에 남은 extent 전체를 무조건 회수해 영구 RSS 누수를 막는 최후 방어선이다. 누수를 숨기지 않도록 `query_ctx` 정상 종료 잔여분은 optdebug에서 즉시 `assert`로 잡고, release와 요청 힙에서는 진단 카운터와 경고 로그로 회수량을 노출한다.
_Avoid_: 일괄 해제 전용(개별 해제를 생략해도 된다는 오해)

### 버퍼 miss와 디스크 읽기 (CBRD-29037 그릴링 2026-12-17)

**버퍼 miss (buffer miss)**:
페이지를 fix하려는 스레드가 그 페이지를 버퍼에서 찾지 못한 것이다. 그 스레드가 페이지를 직접 읽어 들이거나, 다른 스레드가 같은 페이지를 읽어 들이는 동안 기다린다. 배치 조인은 안쪽 힙 조회의 버퍼 miss를 보고 바깥 행을 모으기 시작한다(CBRD-28887). 서버 하나에 스레드가 하나뿐이면 버퍼 miss는 언제나 디스크 읽기다.
_Avoid_: 디스크 읽기(남의 읽기를 기다린 miss는 읽기가 아니다), ioread

**데이터 페이지 디스크 읽기 (data page disk read)**:
버퍼에 없는 데이터 페이지를 한 스레드가 맡아 버퍼로 읽어 들이는 한 번의 읽기다. 같은 페이지를 기다린 다른 스레드의 버퍼 miss는 읽기가 아니다. statdump의 `Num_data_page_ioreads`와 trace의 `ioread`가 이것을 센다.
_Avoid_: 버퍼 miss(기다린 경우를 포함하는 다른 사건), 페이지 miss

### 파일 표의 순서 (PR #9274 리뷰 2026-12-18)

**파일 표 (file table: partial table, full table)**:
파일이 가진 섹터를 적는 두 표로, 첫 구성요소는 파일 헤더 페이지 안에 있고 넘치면 ftab 페이지를 하나씩 이어 붙인다. partial table은 덜 찬 섹터를 VSID와 페이지 비트로, full table은 꽉 찬 섹터를 VSID로 적고, 섹터는 마지막 페이지가 할당될 때 full table로, 한 페이지가 반납될 때 partial table로 옮겨 간다. 새 항목은 빈자리가 있는 첫 구성요소 안에만 VSID 순으로 끼워 넣으므로 표는 구성요소 하나 안에서만 VSID 순이다. 늘기만 한 heap은 full -> partial 순으로 읽으면 VSID 순이고, 첫 구성요소가 찬 뒤 다른 파일이 돌려준 낮은 섹터를 받은 heap은 구성요소마다 한 구간씩 오름차순이다(`cubrid diagdb -d 1`로 보인다, CBRD-28753).
_Avoid_: 섹터 목록(페이지 비트맵과 헷갈림), 섹터 표 전체가 VSID 순(구성요소 하나 안에서만 그렇다)
