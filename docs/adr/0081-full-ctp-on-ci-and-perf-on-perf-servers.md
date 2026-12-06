---
status: accepted
date: 2026-12-06
---

# PR이 있으면 전체 CTP는 CI `/run all`에 맡기고, 성능은 성능 서버의 wall time으로 잰다

여러 작업 세션이 이 호스트 하나에서 동시에 돌게 되면서(ADR 0080), 호스트 자원을 가장 많이 먹는 두 가지를 밖으로 뺀다(사용자 결정 2026-12-06). 첫째, PR이 있는 작업은 전체 범위 CTP(한 suite 전체)를 이 호스트에서 돌리지 않고 그 PR의 CI `/run all`에 맡긴다. 이 호스트에서는 빌드, 스모크, 바뀐 디렉터리의 부분 CTP만 돌린다. PR이 아직 없는 작업은 지금처럼 이 호스트에서 전체 CTP를 돌린다. 둘째, 성능 판단은 성능 서버(`cubrid-perf-server`)의 wall time을 기본으로 한다. 이 호스트의 `perf stat` `instructions:u`는 성능 서버를 쓸 수 없는 불가피한 경우에만 쓴다. 지금까지는 반대로, 이 공유 호스트에서는 `instructions:u`를 기본으로 쓰고 wall time은 성능 서버에서만 결정에 썼다.

- PR이 있는 작업의 이 호스트 관문은 release·optdebug 빌드, 스모크와 메모리 체크, 바뀐 디렉터리의 부분 CTP다. 전체 suite의 관문 증거는 그 PR의 CI run이다.
- TPC-H SF10도 성능 서버에서 잰다. 버퍼 크기와 parallelism은 노드(16 GiB, 8코어)에 맞게 줄인다. 이 호스트에서는 성능 서버에서 돌릴 수 없는 측정만 하고, 그때는 그 시점의 부하(`uptime`, `vmstat`)를 기록한 wall time을 두 번 잰다. `instructions:u`는 직렬 실행일 때만 지표로 쓴다.
