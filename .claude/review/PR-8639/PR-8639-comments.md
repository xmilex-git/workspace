# PR #8639 게시용 리뷰 코멘트

## 1. CUBRID/cubrid#8639 (엔진)

- 이벤트: APPROVE
- commit_id: `81fa96bf1da0bca287197c785730625769f52818`

### Top-level

`81fa96bf1` 기준 승인합니다. `cbrd_28211` 이 PR CI 에서 통과하고, merge-base `9ca709eef` debug 빌드에서는 같은 TC 가 `qexec_gby_skip_merge_runs ()` 에서 버퍼를 기다리다 `pgbuf_claim_bcb_for_fix` assert 로 서버가 멈춥니다. PR 빌드에서는 병렬 GROUP BY skip 의 run 이 워커 수(4)만큼만 생기는 것도 확인했습니다.

### Inline

없음

## 2. CUBRID/cubrid-testcases#4337

- 이벤트: APPROVE
- commit_id: `bf0ab66341de489bacdba19f9544606818fa9d89`

### Top-level

(본문 없음)

## 3. CUBRID/cubrid-testcases-private-ex#5025

- 이벤트: APPROVE
- commit_id: `3e262da43c80184395c7e99beb44669bc1840799`

### Top-level

(본문 없음)
