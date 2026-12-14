---
status: accepted
date: 2026-11-05
issue: CBRD-27430 항목 "약한 클래스 락 fastpath"의 develop 단독 이식 (PoC workspace#246)
---

# 클래스 락 fastpath는 게이트 없이 항상 켜진다 — "새 엔진 경로는 default OFF" 규칙의 예외

저장소 규칙("A new engine path is env-gated default OFF unless a ticket records a feature-specific exception")의 예외를 이 ADR 이 기록한다. 약한 클래스 락의 fastpath(PoC `poc/u1-class-lock-fastpath` `b086f17ae`의 develop 이식)는 env 변수·시스템 파라미터 스위치 없이 항상 동작한다(사용자 결정 2026-11-05).

이유:

1. **락 관리자는 켜도 맞고 꺼도 맞아야 하는 경로다.** 스위치가 있으면 fastpath ON/OFF 두 락 관리자가 공존하고, 강한 락 이전·non2pl·2PC 재획득 같은 정확성 항목을 두 조합에서 모두 증명해야 한다.
2. **기본 OFF면 검증이 새 경로를 지나지 않는다.** CTP sql/medium/shell 은 기본 설정으로 돌기 때문에 꺼 둔 fastpath 는 게이트에서 한 번도 실행되지 않는다.
3. **되돌리기 수단은 PR 이다.** 사양이 바뀌는 것이 아니라 같은 락 의미론의 다른 구현이므로 단계적 도입이 줄 것이 없다.

## Considered Options

- **env 게이트 default OFF**(저장소 기본): 기각. 위 1·2.
- **hidden 시스템 파라미터**: 기각. 위 1 — 두 구현이 남는다.

## Consequences

- 정확성 증명(PoC 결과 문서 §5의 10항목)과 CTP 는 항상 fastpath 가 켜진 빌드 하나로 한다.
- develop 단독 이식은 2026-11-05 측정에서 이득이 없어 멈췄다(develop be0a9ab1f release, 300k행, 512M 버퍼): 서버+CAS 4 CPU·16스레드에서 YCSB C 비율 중앙값 1.011(MAD 0.0036, 동시 base/fp 6쌍, CPU 집합을 쌍마다 바꿈), A 퇴보 없음, 12 CPU·48스레드에서 −0.2%로 NUMA 노드 차이(7–10%)보다 작았다. PoC의 +32%는 CAS 홉이 없는 cas-merge에서 나왔다. 다시 시도하면 이 결정(항상 켬, 게이트 없음)과 "성능을 먼저 재고 이득이 없으면 멈춘다"에서 시작하고, 이 호스트의 순차 실행은 하이퍼스레드 형제를 쓰는 다른 테넌트 때문에 ±20% 흔들리므로 동시 쌍으로 잰다. 측정되지 않은 것: YCSB 클라이언트(4 CPU)가 병목인지, base의 락 경로 비중. fold 위 이식은 workspace #684.
