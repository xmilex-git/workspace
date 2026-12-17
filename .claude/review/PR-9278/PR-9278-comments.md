# PR #9278 Post-Ready Review Comments

## Engine PR: CUBRID/cubrid#9278

- **Event:** `COMMENT`
- **Commit:** `17712173793cfd56e0d6fb31a2c3e542a58a44ae`

### Top-level body

develop(`b05ad28650`)에서 40세션 복합 SQL 버스트 뒤 유휴 상태에서도 서버 RSS가 내려오지 않고 `malloc_trim (0)`으로 바로 반환되는 점을 재현했고, 장시간 운영 서버에서 아레나 빈 페이지가 계속 쌓이는 것은 실제 개선할 문제로 보입니다.

`perf-node0`에서 YCSB Workload C(읽기 100%, 32스레드, 65초, 2회 교대)와 Workload A(읽기/갱신 50:50, 32스레드, 65초, 2회 교대), 40세션 SQL 버스트 직후 Workload C(32스레드, 65초, 2회 교대), `malloc_arena_max` 스윕(Workload C 64스레드, 25초, 2회 교대)을 develop(`b05ad28650`), PR(`1771217379`), checkpoint 결합 대안으로 비교해 보았습니다.

| 실험 (perf-node0, 2회 교대 r1 / r2) | 설정 | TPS (ops/s) | Read p99 (us) | RSS 변화 (KB) |
|---|---|---|---|---|
| YCSB Workload C 정상 (32t, 65s) | develop / PR 15s / chkpt+RSS 64M | 38.1K·37.6K / 38.1K·38.0K / 37.9K·37.7K | 2,221·2,241 / 2,177·2,251 / 2,269·2,249 | +0·+0 / -60·+164 / -12·-40 |
| YCSB Workload A 정상 (32t, 65s) | develop / PR 15s / chkpt+RSS 64M | 41.9K·41.5K / 41.9K·42.3K / 41.8K·42.1K | 2,797·2,827 / 2,939·2,749 / 2,861·2,833 | +0·+0 / -92·+136 / -20·+220 |
| 40세션 버스트 후 WLC (32t, 65s) | develop / PR 15s / chkpt+RSS 64M | 37.9K·37.9K / 37.9K·38.1K / 38.4K·37.9K | 2,203·2,283 / 2,187·2,141 / 2,099·2,101 | +0·-864 / -7,620·-11,176 / -11,712·-8,584 |
| `malloc_arena_max` WLC (64t, 25s) | 0 / 2 / 4 / 8 / 16 | 33.5K / 33.4K / 33.7K / 33.6K / 33.7K | 13.0 / 12.1 / 12.5 / 12.4 / 13.0 ms | +0~+1,300 |

정상 OLTP에서는 스레드별 `lea` private heap 재사용 덕분에 15초 주기 `malloc_trim (0)`과 `malloc_arena_max` 제한 모두 p99 회귀가 보이지 않았습니다. 다만 `malloc_arena_max`는 직접 `malloc`/`free`가 몰리는 16스레드 프로브에서 `arena_max=2/4/8`일 때 처리량이 97%/91%/67% 떨어지므로 지금처럼 숨김 파라미터(기본 0)로 두는 방향이 맞습니다.

반면 단편화가 실제로 쌓인 뒤에는 glibc 2.28이 이미 반환한 청크에도 매 주기 `madvise`를 반복하므로, 아래 인라인 코멘트처럼 새 데몬 대신 기존 `log_checkpoint_execute`에 RSS 증가 임계값 조건으로 얹는 방향과 온라인 파라미터 변경 지원을 검토해 주시면 좋겠습니다.

### Inline comments

1. **`src/transaction/boot_sr.c:2005`** (`side: RIGHT`)
   glibc 2.28의 `malloc_trim (0)`은 아레나 뮤텍스를 쥔 채 4 KB 이상 빈 청크마다 `madvise (MADV_DONTNEED)`를 부르고, 이미 반환한 청크를 표시하지 않습니다. 16스레드 단편화 프로브(~192 MB 빈 청크)에서 1회차 `111.5 ms` 뒤 2~5회차도 RSS 반환은 0 KB인데 매회 `89.8~111.8 ms`(`16,000`회 `madvise`) 걸리며 워커 `p99.9`가 2.4배(`1.2 -> 2.9 us`), `max`가 `8.1 -> 14.1 ms`로 늘었습니다.
   새 `memory-trim` 데몬을 두기보다 `log_checkpoint_execute ()`에서 `logpb_checkpoint ()` 직후(락·래치 보유 없음)에 최소 간격 + `/proc/self/statm` RSS 증가 임계값(예: 64 MB, 아레나 락 없이 ~3 us)을 넘을 때만 `malloc_trim (0)`을 부르는 방향은 어떨까요? 읽기 전용 부하에서도 `checkpoint_interval`(기본 360초)마다 `log_checkpoint_execute ()`는 깨어나고(`checkpoint_interval=0` + 읽기 전용 조합만 예외), `vacuum-master`는 `PGBUF_LATCH_WRITE`를 상시 쥐고 있어 피하는 편이 맞습니다.

2. **`src/transaction/boot_sr.c:2052`** (`side: RIGHT`)
   별도 데몬 구조를 유지하신다면 `boot_memory_trim_execute`가 `thread_ref`를 쓰지 않으므로 `REGISTER_DAEMON` + `create_daemon` 대신 `cubthread::manager::create_daemon_without_entry ()`를 쓰는 것은 어떨까요? 현재 방식은 `malloc_trim_interval_in_secs=0`일 때도 `cubthread::entry` 슬롯을 1개 점유합니다.

3. **`src/base/system_parameter.c:5987`** (`side: RIGHT`)
   `malloc_trim_interval_in_secs`의 기본값이 60초(켜짐)인데 `PRM_USER_CHANGE`가 빠져 있어 운영 중 지연 스파이크가 날 때 서버 재기동 없이 0으로 끄거나 주기를 늘릴 수 없습니다(`optdebug`에서 `SET SYSTEM PARAMETERS` 거절 확인). `PRM_USER_CHANGE`를 넣고 매 라운드마다 값을 읽도록(`log_get_checkpoint_interval`식 `period_function` 또는 `log_checkpoint_execute` 내부 조회) 바꾸는 것은 어떨까요?

4. **`src/transaction/boot_sr.c:111`** (`side: RIGHT`)
   `NIT:` `<malloc.h>`는 시스템 헤더이므로 `"domain_rules.h"` 뒤가 아니라 상단 시스템 헤더 구간(`<assert.h>` 주변)으로 올리는 편이 기존 include 순서와 맞습니다.
