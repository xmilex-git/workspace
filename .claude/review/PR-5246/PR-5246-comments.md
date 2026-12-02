# PR-5246 post-ready comments

## CUBRID/cubrid-testcases-private-ex#5246

- review event: APPROVE
- commit_id: 5767eb428f217a6ddb2a9ed74f609495e3a5eca9

### top-level

최신 develop(`b57d4f7bfc`) `optdebug`와 `release` 빌드로 `shell_perf/_40_guava/cbrd_26722`를 컨테이너 CTP에서 한 번씩 돌렸습니다. `optdebug`는 자가 스킵(1 OK, 1s, 코어 0개)으로 통과했고, `release`는 14줄 판정이 모두 나왔으며 `lookup` 정확성(case 9)이 `index` 워커 8, `other=0`, `serpar=0`, 5회 값 일치로 OK를 냈습니다(공유 호스트라 case 6 비율 2.43x와 case 12·13 heap 기준값은 이 장비에서 NOK, 코어 0개). `lookup` trace로 기존 `check_correct`가 `other=1`로 실패하고, 새 코드에서도 `index` 병렬 누락이나 `temp` 추가, `index` 형태에 `heap` 출현 시 그대로 NOK로 걸러짐을 확인했습니다.

`per_ratio_index` 완화 자체는 타당해 보이며, 아래 224-233행 주석의 원인 설명과 문구만 다듬으면 좋겠습니다.

### inline: shell_perf/_40_guava/cbrd_26722/cases/cbrd_26722.sh:233 (RIGHT)

`per_ratio_index`를 `0.65`(2.86x)로 내리는 방향 자체는 타당합니다. 그런데 `index` 비율이 `11.5.0.2834-e98bdd8`(5.81x)에서 `11.5.0.3116-509ca2c`(4.24x)로 떨어진 건 장비 차이보다 그사이 직렬 커버링 인덱스 스캔이 빨라진 영향이 큽니다. 같은 호스트에서 100만 행(`col1 <= 500000`) 5회 `perf stat -e instructions:u`(release)로 재면 `CBRD-28031`(`6a1bb273ff`, `qexec_covered_visit`, `use_desc_index` 제외)이 직렬 `idx_ser`를 `8,214M -> 5,829M`(-29.0%)으로, `CBRD-28141`(`a617e19b79`, 리프 단위 상한 키 비교, 병렬 스캔 미변경)이 `5,829M -> 5,302M`(-9.0%)으로 줄여 `e98bdd8` 대비 직렬만 -35.9%(`8,267M -> 5,302M`) 줄었습니다. 병렬 `idx_par`는 -7.6%(`7,672M -> 7,087M`), `desc_ser`는 `7,713M -> 7,729M`으로 거의 그대로라 `5.81x`가 약 0.69배(`~4.03x`)로 내려옵니다.

위 `heap` 문단(211-216행)이 `CBRD-27361`을 적은 것처럼 이 문단과 201-209행도 두 이슈의 직렬 가속 사유로 맞추는 건 어떨까요? 그리고 227-228행의 `the old 4.00x bar sat 1.8 per cent above the slowest ratio`는 최솟값 `4.07x`보다 아래(`below`, 1.7%)가 맞고, 209행의 `see "The index threshold" below`도 아래에 대응 소제목이 없어 같이 다듬으면 읽기 편하겠습니다.
