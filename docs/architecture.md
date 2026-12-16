# 아키텍처

이 harness에는 **conductor(지휘 세션)** Claude 세션이 하나 있습니다. worker Claude 세션은 analyst, implementer, reviewer입니다. worker는 detached headless 세션(`claude -p`)으로 돕니다(결정 0011). 진행은 harness-workers band나 `harness status`로 봅니다(결정 0019). conductor에는 PreToolUse 훅 gate가 걸려 있어 리포트 읽기와 `harness` 실행만 할 수 있습니다. 저장소 루트의 `.harness/`는 리포트, 로그, 검증 상태, 진행 요약을 두는 공용 저장소입니다. 설치 방법과 사용법은 [README](../README.md), 함정과 결정은 [`wiki/index.md`](wiki/index.md)에 있습니다.

## 1. 런타임 데이터 흐름

```mermaid
flowchart LR
  user([User]) <-- "요청 ⇄ 요약, 질문" --> cond["Conductor<br/>claude, agent = conductor"]
  cond -- "harness ask / wait / report (Bash)" --> hcli["bin/harness"]
  hcli -- "detached 시작" --> run["bin/harness-run"]
  run -- "claude -p stream-json" --> workers["analyst · implementer · reviewer"]
  workers -- "리포트 작성" --> rep[("reports/&lt;role&gt;.md")]
  run -- "종료 시 쓴다" --> exj[("asks/&lt;role&gt;.exit.json")]
  exj -- "수집 (exit 0-6)" --> hcli
  rep --> hcli
  hcli -- "log, progress.jsonl, progress.md" --> log[("log/ · progress.*")]
  workers -- "Stop 훅 / run all" --> hv["bin/harness-verify"]
  hv --> vst[("verify/&lt;role&gt;.json")]
  log -- "SessionStart 훅이 progress.md 주입" --> cond
```

설정은 `install.sh`의 두 작업이 전부입니다. `~/.claude/settings.json`에 훅을 쓰고, `agents/`, `skills/`, `bin/`을 `~/.claude`와 `~/.local/bin`에 심볼릭 링크합니다. 저장소마다 `harness init`이 다음을 합니다.

- `.harness/asks/`와 `agent = conductor`를 만듭니다.
- deny 규칙을 설정에 넣습니다.
- `AGENTS.md`에 harness 규칙 블록을 만들거나 덧붙입니다.
- `.harness/` 등을 `.git/info/exclude`에 넣습니다.
- 주 폴더면 GitHub 저장소에 `follow-up`, `needs-user`, `wiki` 라벨 중 없는 것을 만듭니다.

훅은 `lib/harness-root.sh`의 `harness_root`로 체크아웃 루트를 찾습니다. 루트가 없으면 아무것도 하지 않습니다.

`mods/harness-workers/`는 프롬프트 위에 worker 줄을 그리는 mod입니다. `harness status --json --all`을 3초(실행 중) 또는 30초 간격으로 읽습니다. 파일을 쓰지 않고 대화에 글을 넣지 않으며, 설치는 사용자가 `/plugin`으로 합니다(결정 0019).

`harness lane <이슈 번호> [slug]`, `harness lane ls`, `harness lane rm <이슈 번호>`는 이슈마다 작업 폴더를 만들고, 보여 주고, 지웁니다. 작업 폴더는 저장소 옆 `../<repo>-<이슈 번호>`에 만드는 git worktree입니다. 만들 때 그 폴더에서 `harness init`이 돕니다. `.claude/harness.json`에 `lane_setup`이 있으면 그 명령도 돕니다(`lib/harness-lane.sh`).

## 2. harness ask 수명

`harness ask`는 지시 파일과 `.current`, `.run`을 쓰고 `harness-run`을 `perl setsid + nohup`으로 띄웁니다. 그 뒤 `asks/<role>.exit.json`을 기다려 리포트와 검증 상태를 수집합니다(그림 1의 흐름). `harness-run`은 reviewer와 implementer를 `--effort high`로 띄우고, analyst에는 effort를 지정하지 않습니다. worker 환경에서는 `CLAUDE_CODE_EFFORT_LEVEL`을 제거합니다. 이 변수가 `--effort`보다 우선하기 때문입니다.

마감 시간이 지나도 실행을 죽이지 않습니다(`--timeout`은 대기 시간입니다). 대기가 끝났는데 실행이 살아 있으면 exit 4입니다. 이때는 `harness wait <role>`로 끝을 기다립니다. 그 뒤 `harness report <role>`로 수집합니다. conductor가 재시작되면 `harness wait <role>`이 이어서 기다립니다. 원본 스트림 `.harness/log/*.jsonl`은 gate가 conductor의 읽기를 막습니다.

## 3. conductor 게이트 판정 흐름 (conductor-gate.sh)

conductor 세션의 PreToolUse 호출만 판정합니다.

- 통과: `.harness/asks/`가 없는 저장소, worker(`agent_type`이 conductor가 아님, 또는 `HARNESS_ROLE=worker`)
- 거부(fail closed): jq가 없거나 입력을 파싱하지 못하는 경우

나머지는 도구별 허용 범위에 맞지 않으면 고정 안내 문구와 함께 거부합니다. 허용 범위는 다음과 같습니다.

- 쓰기: `docs/**/*.md`와 `.harness/`
- 읽기: `docs/`, `.harness/`, `*.md`(`log/*.jsonl`은 제외)
- Bash: 허용 목록의 단순 명령 1개

경로는 심볼릭 링크를 푼 뒤에도 같은 규칙을 통과해야 합니다. Bash는 `scan_command`가 `; & | < > #` 백틱, `$(`를 거부하고, 남은 단일 명령을 허용 목록에 맞춰 봅니다. 허용 목록은 다음과 같습니다.

- `harness`
- `gh pr ...`(`close` 포함, `-d` 없이)
- 읽기 전용 `git`
- 읽기 전용 `date`
- `gh issue …` 하위 명령
- `ls`/`stat`는 어디서나
- `cat`/`head`/`tail`은 `.harness/`와 `docs/` 아래에서만

결정은 0005, 0010, 0012입니다.

## 4. 검증 루프

implementer의 frontmatter 훅이 `harness-verify`를 루프 안에서 돌립니다. 설정은 키마다 먼저 맞는 쪽(`.harness/verify.local.json` → `.claude/harness.json`)입니다. 감지는 없으며 null이거나 없는 키는 건너뜁니다(`maxAttempts` 기본 3).

- `PostToolUse`(Edit/Write): `format` 명령을 돌립니다. `lint`에 `{files}`가 있을 때만 편집한 파일을 lint합니다. lint가 실패하면 출력과 함께 block합니다(편집은 이미 끝난 뒤의 피드백). format의 실패는 무시합니다.
- `Stop`:
  - 리포트가 없으면 먼저 막아 쓰게 합니다(ask당 2번까지).
  - git 저장소가 아니거나 state id가 baseline과 같으면 건너뜁니다.
  - 작업 트리와 설정에 맞는 pass 기록이 이미 있으면 아래 분류보다 먼저 `pass`/`reused`로 끝냅니다. 이 기록은 `harness-verify run`이나 앞선 Stop이 남긴 것입니다. 이때 lint와 test 명령은 돌리지 않으며, `docs/`만 바꾼 ask도 기록이 있으면 같습니다.
  - 변경이 `docs/`나 `.harness/`뿐이면 건너뛰고, `docs/wiki`면 `wiki-lint`만 돕니다.
  - 위에 해당하지 않고 `lint`와 `test` 키가 둘 다 없으면 `unconfigured`로 기록합니다. 이때 stop은 허용합니다. `HARNESS_VERIFY_UNCONFIGURED`(기본 `warn`)는 Stop이 아니라 `harness ask`의 exit code를 정합니다.
  - 그 밖에는 리포트를 `.pending`으로 숨기고 lint, test를 돌립니다. 바뀐 파일 목록은 `{files}`가 있는 명령에만 넘깁니다. 그런 명령은 바뀐 파일이 없으면 돌리지 않습니다. 통과하면 리포트를 복원합니다. 실패하면 시도 횟수를 올려 끝 40줄과 함께 block합니다.
  - 상한에 닿으면 리포트를 복원하고 `result: fail`로 stop을 허용합니다.
- pass 기록: `--base` 없는 `run all`이나 `stop`이 통과하면 `<git-common-dir>/harness/verify.passes`에 `<tree> <cfg> <epoch> <ask-id>` 한 줄이 남습니다. worktree는 이 파일 하나를 함께 쓰고, 이 파일은 커밋하지 않습니다.
- reviewer는 먼저 `harness-verify has-pass <head sha>`를 실행하고, exit 0이면 suite를 돌리지 않습니다. exit 1이나 2이거나 리뷰 대상에 commit하지 않은 변경이 있으면 "no recorded pass"라고 적고 전체 suite를 돌리지 않습니다. 위험한 변경이면 영향받는 suite 1-2개만 하나씩 돌립니다. 리포트에는 `reviewed: <전체 sha>` 줄을 적고, 마지막 줄에 `VERDICT: PASS|FAIL`을 적습니다.
- CI: GitHub Actions `ci` workflow의 `suite` job이 macOS runner에서 `./install.sh --test`를 돌립니다. PR마다, 그리고 `main`에 push할 때마다 돕니다(결정 0024).
- `harness ask` 매핑:
  - `verify/implementer.json`이 fail이거나 `VERDICT: FAIL`이면 exit 5
  - reviewer 리포트에 VERDICT 줄이 없으면 exit 3
  - implementer 검증이 `unconfigured`(lint/test 키 없음)이고 `HARNESS_VERIFY_UNCONFIGURED=fail`이면 exit 6
  - 그 밖은 0. 기본 `warn`에서 검증이 `unconfigured`면 harness가 stderr에 두 줄을 냅니다. `verify: UNCONFIGURED` 줄과 `next:` 줄입니다.
  - exit 2-6에는 stdout에 `next:` 줄을 더합니다. 다음 행동을 적은 줄입니다([reference.md](reference.md)).

`harness ask implementer`는 먼저 `harness-verify baseline`을 호출합니다. state id는 HEAD + 작업 트리 변경분의 해시입니다. 실패한 뒤에도 base는 유지합니다. Stop 훅은 검사하는 동안 리포트를 숨깁니다. 그래서 `harness`가 검증 전 리포트를 볼 일은 없습니다. 시도 횟수 상한에 닿으면 리포트를 그대로 두고 `harness ask`가 exit 5로 끝납니다. Stop 훅 검증 중에 마감되면 exit 4 "still verifying"입니다(결정 0009).

## 5. 진행 로그

`harness ask`는 인자 오류를 빼면 exit code와 관계없이 `.harness/log/<ts>-<agent>.md`와 `progress.jsonl` 한 줄을 씁니다. 그리고 `progress.md`를 다시 만듭니다. `progress.md`는 60줄 이하이고 goal, 최근 ask, 미해결 질문, worker 상태를 담습니다. 작업 폴더의 ask는 같은 줄을 `lane` 필드와 함께 원래 저장소의 `progress.jsonl`에도 씁니다. 이때 `progress.md`에는 `[#N]`이 붙습니다. 로그 작업이 실패해도 stderr 경고만 찍고 ask 결과는 바꾸지 않습니다.

`SessionStart` 훅(`claude/hooks/conductor-resume.sh`, matcher `startup|clear|compact`)이 `progress.md`를 conductor 컨텍스트에 넣습니다. worker 세션에서는 아무것도 출력하지 않습니다. 로그 정리 기준은 [reference.md](reference.md)의 설정에 있습니다.

