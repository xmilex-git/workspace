# PR #8940 게시용 코멘트 (3차)

게시됨 12-09: 엔진 review 6244473346 (inline 4843761403), #5446 review 6244473829. payload: `r3-evidence/review-payload-*-r3.json`.

## 엔진 PR CUBRID/cubrid#8940 (head `0e30e8d826`)

리뷰 이벤트: Request changes

### 상위 코멘트

2차에 남긴 숫자 컬럼 행(BIGINT 40개, `a` 16바이트 축소)은 `0e30e8d826` 에서 develop 775바이트보다 작은 617바이트가 되었고, 1차 `f9` 16바이트 축소도 1,313 -> 1,217바이트입니다(release, 행당). optdebug와 release 빌드에서 flashback, `kill -9` 뒤 복구, develop이 쓴 로그의 복구가 모두 기대한 행으로 나왔고, 이전 바이너리는 새 로그에서 `log_rv_get_unzip_log_data` FATAL로 기동을 거부했습니다. 다만 표본을 찍지 않는 짧은 본문과 길이가 같은 가운데에서 아직 로그가 develop보다 커지는 모양이 있어 인라인으로 남겼습니다. 헤더 길이가 같고 꼬리가 짧은 update는 line 334 코멘트에서 다루고 있어 따로 적지 않았는데, 같은 모양(280자 varchar 하나, 한 트랜잭션에서 `id = id + 1` 뒤 `v` 길이 변경)을 release로 재 보니 두 번째 update가 행당 develop 748 -> 이 PR 772바이트(끝 8자 유지 742 -> 757, 끝 40자 유지 749 -> 733)로 같은 방향이었습니다. 아래 인라인의 수정안은 그 분기를 바꾸지 않습니다.

### 인라인 `src/transaction/log_compress.c` line 340 (RIGHT)

꼬리 앞 본문이 128바이트보다 짧으면 표본을 찍지 않고 앞쪽을 본문 시작끼리 XOR하는데, 먼저 저장된 짧은 컬럼이 헤더가 늘어난 만큼(16바이트) 줄고 그 뒤 컬럼이 바뀌면 사이 바이트는 원래 오프셋에 남아 있어서, PR 본문의 "이 경우는 develop의 0번 바이트 XOR이 맞는 방식이라 그쪽을 따릅니다"가 본문이 짧을 때는 지켜지지 않습니다. `(k int primary key, d, c, b, a varchar(300))` 로 선언해 `a`(20자)가 본문 맨 앞에 오고 `b` 60자, `c` 30자, `d` 200자인 2,000행 테이블을 vacuum한 뒤 `update y1 set a = substr(a, 1, 4), c = <30자 새 값>` 을 하면, 행당 로그가 develop 9506a1b8e2 에서 546바이트, 이 PR 에서 600바이트입니다(release). 계측 빌드에서 레코드 2,000개가 모두 앞과 꼬리로만 나뉘었고(가운데 0), LZ4 길이는 평균 154.0바이트로 `log_diff` 였을 때의 103.5바이트보다 깁니다. `b` 40자, `c` 20자, `d` 250자면 552 -> 585바이트이고, vacuum 전에 같은 행을 다시 update해도 그 사이 백그라운드 vacuum이 헤더를 정리한 행은 같은 모양이 됩니다(2,000행 중 1,899행, 575~582 -> 597~607바이트).
레코드 길이가 같고 undo 헤더가 짧을 때 가운데를 고르면 앞쪽이 비고 꼬리도 같은 오프셋이라, 결과는 `log_diff` 와 같은 0인데 두 길이 8바이트가 더 붙습니다. 위 테이블에서 `d` 없이 `b` 200자로 같은 update를 하면 456 -> 463바이트입니다.
JIRA AC2(길이가 바뀌는 update에서 로그가 늘지 않음)와 맞지 않아서, 표본 최소 길이를 8바이트로 내리고 길이가 같은데 가운데를 고르면 `log_diff` 를 쓰도록 바꾼 빌드로 재 보았습니다. 세 경우가 546, 552, 456바이트로 develop과 같았고, 1·2차에서 잰 모양을 포함한 다른 24개 모양에서 이 PR보다 커진 것은 insert 직후 모양 하나의 8바이트였습니다(그 모양은 이 PR의 optdebug와 release 빌드끼리도 18바이트 다릅니다). flashback과 `kill -9` 뒤 복구도 맞았습니다. 아래처럼 바꾸는 것은 어떨까요?

```c
  if (rest > undo_length || rest - body_start < (LOG_ZIP_SIZE_T) sizeof (UINT64)
      || rest - redo_offset > undo_length - undo_offset)
    {
      return true;
    }
  ...
  *middle_length = rest - body_start;
  if (undo_length == redo_length && undo_offset < redo_offset)
    {
      /* the tail by the ends is the tail by the offsets: log_diff makes the same zeros without the lengths */
      return false;
    }
```

## TC PR CUBRID/cubrid-testcases-private-ex#5446 (head `85d2dcba67`)

리뷰 이벤트: Comment

### 상위 코멘트

`just ctp shell _40_guava/cbrd_28349` 로 develop 9506a1b8e2 optdebug 빌드에서는 판정 1·3이 NOK(행당 2,339, 2,354바이트)이고, 엔진 PR `0e30e8d826` optdebug 빌드에서는 8개 모두 OK였습니다. 엔진 PR에 남긴 짧은 앞 컬럼 모양은 지금 판정으로 가려지지 않는데, 엔진을 고친 뒤 그 모양의 로그 크기 판정을 더하는 것은 어떨까요? 그 테이블(행 약 350바이트)에서 develop 546, 지금 head 600, 고친 빌드 546바이트(release)라 그 사이 값을 문턱으로 쓰면 수정 전후를 가립니다.

## TC PR CUBRID/cubrid-testcases#4716

리뷰 없음: 변경 없는 draft, 머지 때 닫음.

## 기존 스레드

- `log_compress.c:257` 2차 스레드(4840175278)에는 작성자 답글(4841287538)이 있고, 그 모양은 `0e30e8d826` 에서 해결되었습니다. 새 지적은 그 스레드 답글이 아니라 `log_compress.c:340` 인라인으로 답니다.
- `log_compress.c:334` hornetmj 코멘트(4841940807, 같은 헤더 길이·짧은 꼬리)는 답글 없이 두고, 재현 숫자만 상위 코멘트에 한 문장으로 적습니다(별개 분기, 중복 지적 아님).
