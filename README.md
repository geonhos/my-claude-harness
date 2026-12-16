# harness

`harness`는 요청의 난이도에 맞는 모델로 일을 맡기는 Claude Code 플러그인입니다.
메인 세션이 난이도를 판단하고, 그 난이도에 맞는 모델의 서브에이전트에 일을 맡깁니다.
이 저장소는 플러그인과 마켓플레이스 `my-claude-harness`를 함께 담습니다.

## 동작

세션을 시작할 때 SessionStart 훅이 `routing.md`를 컨텍스트에 넣습니다.
메인 세션은 질문과 대화를 직접 처리합니다.
코드 변경과 코드 검색은 아래 세 에이전트에 맡깁니다.

| 에이전트 | 모델 | 언제 쓰는가 |
| --- | --- | --- |
| `harness:light` | Haiku | 할 일의 단계를 이미 아는 작업입니다. 오타 수정, 검색, 호출처 찾기, 이름 바꾸기, 포맷팅, 작은 문서 수정이 해당합니다. |
| `harness:standard` | Sonnet | 범위가 분명한 일반 개발입니다. 기능 추가, 재현되는 버그 수정, 테스트가 해당합니다. 판단이 서지 않으면 이 에이전트를 씁니다. |
| `harness:heavy` | Opus | 원인을 모르거나, 설계 결정이 필요하거나, 연결된 파일이 많거나, 실수 비용이 큰 작업입니다. 인증, 결제, 데이터, 배포가 해당합니다. |

세 에이전트는 프롬프트에 적힌 일만 합니다.
결과는 프롬프트가 정한 방법으로 확인하고, 한 일과 확인한 것과 하지 않은 것을 보고합니다.

## 규칙

`routing.md`의 주요 규칙은 다음과 같습니다.

- 코드 변경과 코드 검색은 작아도 서브에이전트에 맡깁니다.
- 프롬프트에 목표, 파일, 제한, 결과를 확인하는 방법을 넣습니다. 에이전트는 프롬프트 밖의 내용을 보지 못합니다.
- 큰 요청은 나누고, 부분마다 난이도를 따로 판단합니다.
- 서로 독립한 부분은 병렬로 실행합니다. 파일을 고치는 부분에는 `isolation: worktree`를 지정합니다.
- 결과가 모자라면 한 단계 위 에이전트에 맡기고, 무엇이 실패했는지 알려 줍니다.
- 리뷰는 사용자가 요청할 때만 `/code-review`로 합니다.
- 이슈와 풀 리퀘스트는 사용자가 요청할 때만 만듭니다.

## 설치

```
claude plugin marketplace add geonhos/my-claude-harness --scope local
claude plugin install harness@my-claude-harness --scope local
```

`--scope local`은 현재 저장소에만 적용됩니다. 새 세션부터 효과가 나타납니다.

## 업데이트와 제거

```
claude plugin update harness@my-claude-harness
claude plugin uninstall harness@my-claude-harness --scope local
```

## 모델 바꾸기

저장소를 포크하고 `agents/light.md`, `agents/standard.md`, `agents/heavy.md`의 `model:` 값을 바꿉니다.
그 뒤에 포크를 마켓플레이스로 추가해 다시 설치합니다.
