# CUBRID/cubrid#9497 (event: APPROVE)

코드를 읽고 CI 빌드(develop `4dbae440b` 와 이 PR 을 합친 빌드)로 비교했습니다. 막을 문제는 없습니다.

- 바깥 1행에 안쪽 2개를 기본 키로 조인하는 문장은 서버 명령어가 4.2% 줄었습니다(release, 4,000번씩 번갈아 3회의 중앙값). 키가 300~10,000개인 조인은 차이가 0.02% 이내입니다.
- 키 300, 2,500, 6,000개와 병렬 스캔(워커 4개)에서 결과와 hit, miss 가 develop 과 같습니다.
- 새로 할당한 메모리를 0이 아닌 값으로 채우는 설정(`MALLOC_PERTURB_`)으로 debug 빌드를 돌려도 결과가 같고 assert 가 없습니다.

NIT: 본문의 TC 경로가 옛 위치(`sql/_13_issues/_26_2h`)입니다. 지금 파일은 `sql/_36_guava/cbrd_29364` 에 있습니다.

# CUBRID/cubrid-testcases#5404 (event: APPROVE)

지금 찾는 키도 한 칸을 쓰므로 키 7, 8, 9개가 첫 블록의 경계를, 255, 256, 257개가 256칸 경계를 앞뒤로 지납니다. Case 6 의 트레이스에서 네 조인이 모두 memoize 저장소를 쓰는 것도 확인했습니다.
케이스를 develop `4dbae440b` 와 엔진 PR 을 합친 빌드에서 csql 로 돌렸고, debug 와 release 모두 출력이 같았습니다.
