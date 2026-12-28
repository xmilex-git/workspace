<!-- CUBRID/cubrid-testcases#5507 @ 64c74f7079, event: APPROVE, inline: 없음 -->

Case 17~30 의 결과 22개를 엔진 없이 테이블 데이터만으로 따로 계산해 보았고, 정답과 모두 같습니다. memoize 를 켠 결과와 끈 결과도 22쌍이 모두 같고, `MEMOIZE` 줄은 켠 쪽 trace 에만 있습니다.

develop 6626f31b3b 에서는 debug, release, CCI(release) 모두 OK 입니다. 수정 직전 커밋(823c5113d1) release 빌드에서는 NOK 이고, PR 표와 같이 Case 20, 21 만 결과가 같고 나머지 새 Case 12개는 결과가 다릅니다.

CBRD-29464 에 해당하는 조건(바깥 블록의 ROWNUM)은 새 Case 에 없어서, 그 이슈의 틀린 값이 정답에 들어가지 않은 것도 확인했습니다.
