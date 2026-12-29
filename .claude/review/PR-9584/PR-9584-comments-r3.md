# PR 9584 comments, round 3

## CUBRID/cubrid#9584 — event: APPROVE, commit b3f4c16362

### top-level

요청드린 두 가지가 모두 고쳐진 것을 확인했습니다. 이 head 를 develop a9ef05ae13 에 합쳐 debug, release 로 빌드했고, 큐에 job 이 남는 질의도 5회 모두 형변환 에러를 냅니다.
케이스 10, 11 의 질의도 debug, release 각 5회 형변환 에러만 나고 서버가 살아 있습니다. 케이스 11 모양에서 오래 도는 서브쿼리를 `KILL QUERY` 로 끊으면 develop 은 debug 4회 중 4회, release 4회 중 2회 서버가 죽는데, 이 PR 은 모두 약 1초 안에 끝나고 다음 문장도 정상입니다.

## CUBRID/cubrid-testcases#5501 — event: APPROVE, commit 1ab3f725d6

### top-level

이 PR 의 debug, release 빌드에서 모두 통과하는 것을 확인했습니다. 추가해 주신 Case 12 는 이전 head (bc09e705cc) 에서 `Has been interrupted.` 가 나오던 질의라 이번 수정을 바로 검증합니다.
