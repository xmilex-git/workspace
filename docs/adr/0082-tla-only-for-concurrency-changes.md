---
status: accepted
date: 2026-12-06
---

# TLA+ 검증은 동시성에 닿는 변경에만 쓴다 — ADR 0044의 번복

ADR 0044는 실행 문장을 바꾸는 모든 엔진 PR의 리뷰에 TLA+ 검증을 필수로 두었고, "동시성 PR에만 적용"하는 안은 어떤 PR이 동시성에 닿는지가 리뷰어 판단이 된다는 이유로 기각했다. 이를 번복한다(사용자 결정 2026-12-06). TLA+ 단계(모델, TLC, Apalache, trace validation)가 리뷰와 설계 한 건의 시간 대부분을 차지했기 때문이다. 이제 `cubrid-pr-review`는 동시성에 닿는 PR에만 TLA+ 단계를 돌린다. 버그든 설계든 새 이슈는 grilling 계열 스킬로 시작하는데, 동시성에 닿을 때만 `grill-with-tla`를 쓰고 그 밖에는 `grill-with-docs`를 쓴다.

0044가 걱정한 것은 "무엇이 동시성인가"가 리뷰어 재량이 되는 것이었다. 그래서 경계를 diff에서 확인할 수 있는 사실로 둔다(GLOSSARY "동시성에 닿는 변경"). diff가 둘 이상의 스레드·프로세스·트랜잭션이 함께 보는 상태나 그들의 순서를 바꾸면 TLA+ 단계를 돌린다. 대상은 latch, lock, mutex/atomic, MVCC/vacuum, 병렬 워커와 리더의 공유 자료, page buffer, WAL/recovery/crash, 스레드 사이 상태 기계, 공유 캐시다. 그 밖의 변경은 보고서의 TLA+ 절에 `해당 없음`과 그 diff 근거를 적는다. 작업 세션은 첫 보고에 판정과 근거 위치를 적고, 오케스트레이터 세션이 확인한다.
