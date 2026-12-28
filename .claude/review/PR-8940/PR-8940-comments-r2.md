# PR #8940 게시용 코멘트 (2차)

## 엔진 PR CUBRID/cubrid#8940 (head `bd0b9feeb2`)

리뷰 이벤트: Request changes

### 상위 코멘트

1차에 남긴 `f9` 16바이트 축소는 `bd0b9feeb2` 에서 develop과 같은 크기가 되었습니다(release, 행당 1,313바이트). optdebug와 release 빌드에서 flashback, `kill -9` 뒤 복구, develop이 쓴 로그의 복구가 모두 기대한 행으로 나왔고, 이전 바이너리는 새 로그에서 `log_rv_get_unzip_log_data` FATAL로 기동을 거부했습니다. 다만 두 방식 중 하나를 고르는 기준에서 아직 로그가 develop보다 커지는 모양이 있어 인라인으로 남겼습니다.

### 인라인 `src/transaction/log_compress.c` line 257 (RIGHT)

이 함수는 8바이트 단위가 한 바이트라도 다르면 1로 세는데, LZ4는 끝 바이트 하나만 다른 단위를 4바이트 남짓에 담고 8바이트가 다 다른 단위는 8바이트 넘게 남겨서, 단위 수가 적은 쪽이 더 큰 로그가 되는 경우가 있습니다. BIGINT 40개(`b_i = k*1000 + 7*i`), `z varchar(400)` 250자, `a varchar(40)` 20자 순서로 선언한 2,000행 테이블을 vacuum한 뒤 `update w1 set a = substr(a, 1, 4)` 를 하면, 레코드 2,000개가 모두 본문끼리 맞춘 쪽으로 골라집니다(남는 단위 38개 대 47개). 그런데 레코드의 0이 아닌 바이트는 평균 254 대 95, LZ4 길이는 평균 293 대 210바이트입니다(계측 빌드).
행당 로그는 develop 9506a1b8e2 에서 772바이트, 이 PR 에서 865바이트입니다(release). BIGINT 30개와 `z` 200자는 642 -> 713, 20개와 120자는 490 -> 514바이트입니다. 디스크에서 앞에 놓인 `a`가 헤더가 늘어난 만큼 줄어 `log_diff` 쪽은 `z`가 제자리에 남고 그 앞의 BIGINT 영역이 16바이트 어긋나는 모양이라, JIRA AC2와 PR 본문의 "모든 경우에서 develop 이하"와 맞지 않습니다.
다른 단위 수 대신 0이 아닌 바이트 수를 8바이트씩 세고 XOR하지 않는 바이트도 바이트로 세면(`redo_length - size`) 같은 update가 775, 642, 490바이트(develop 772, 642, 490)가 되고, `f9` 16바이트 축소 1,313, 100자 -> 100자 1,316바이트는 지금과 같습니다. vacuum 뒤 20만 행 update의 cub_server `instructions:u`는 이 PR 23.37 / 23.28, 바꾼 빌드 22.45 / 22.69(10억, release, 2회)로 늘지 않았습니다. 아래처럼 바꾸는 것은 어떨까요?

```c
      x ^= y;
      /* bit 0 of each byte: the byte is not zero; the multiplication adds the bytes into the highest byte */
      x = ((((x & 0x7f7f7f7f7f7f7f7fULL) + 0x7f7f7f7f7f7f7f7fULL) | x) >> 7) & 0x0101010101010101ULL;
      count += (LOG_ZIP_SIZE_T) ((x * 0x0101010101010101ULL) >> 56);
```

## TC PR CUBRID/cubrid-testcases-private-ex#5446 (head `de7f27b726`)

리뷰 이벤트: Comment

### 상위 코멘트

`just ctp shell _40_guava/cbrd_28349` 로 develop 9506a1b8e2 optdebug 빌드에서는 1번만 NOK(행당 2,274바이트)이고, 엔진 PR `bd0b9feeb2` optdebug 빌드에서는 6개 모두 OK(1,316바이트, 16바이트 축소 1,329바이트)였습니다. 엔진 PR에 남긴 숫자 컬럼이 많은 행의 16바이트 축소도 로그 크기 판정으로 넣는 것은 어떨까요? 그 모양은 지금 엔진 head 에서 865바이트, 바이트로 세도록 바꾼 빌드에서 775바이트(develop 772바이트, release)라 엔진 수정 전후를 가릅니다.

## TC PR CUBRID/cubrid-testcases#4716

리뷰 없음: 변경 없는 draft, 머지 때 닫음.

## 기존 스레드

- `log_append.cpp:807` 1차 스레드에는 작성자 답글(4839128344)이 있고, 그 모양은 `bd0b9feeb2` 에서 해결되었습니다. 새 지적은 그 스레드 답글이 아니라 `log_compress.c:257` 인라인으로 답니다.
