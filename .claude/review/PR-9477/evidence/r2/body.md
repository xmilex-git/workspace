반영해 주셔서 감사합니다. develop `8f58b3a` 와 이 PR 을 거기에 합친 CI 빌드로 다시 확인했습니다.

바빠서 못 재셨다고 하신 명령어 수를 재 보았습니다. 외래 키가 있는 21열 50,000행에서 상관없는 열을 고칠 때 한 행에 28,600 -> 27,514 로 줄었습니다. 외래 키 열을 고칠 때는 84,103 -> 84,388 입니다 (release, SA 모드, 3회 중앙값).

여러 열 키의 일부만 고치는 경우, NULL 키, 자기 참조, 파티션 이동, 트리거, `MERGE`, `ON DUPLICATE KEY UPDATE`, JDBC 반복 실행의 결과는 debug 와 release 모두 develop 과 같습니다.

hornetmj 님이 짚으신 경로는 `heap_attrinfo_start_with_index ()` 의 메모리 할당을 실패시켜 보았습니다. develop 은 `INSERT` 와 `UPDATE` 모두 부모가 없는 값을 커밋하고, 이 PR 은 둘 다 메모리 부족 오류로 끝나고 행이 그대로입니다.
