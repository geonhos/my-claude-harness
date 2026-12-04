# 아키텍처

이 harness에는 **conductor(지휘 세션)** Claude 세션이 하나 있습니다. worker Claude 세션은 analyst, implementer, reviewer 셋입니다. worker는 detached headless 세션(`claude -p`)으로 돕니다(결정 0011). 진행은 harness-workers band나 `harness status`로 봅니다(결정 0019). conductor에는 PreToolUse 훅 gate가 걸려 있어 리포트 읽기와 `harness` 실행만 할 수 있습니다. 저장소 루트의 `.harness/`는 리포트, 로그, 검증 상태, 진행 요약을 두는 공용 저장소입니다. 설치 방법과 사용법은 [README](../README.md), 함정과 결정은 [`wiki/index.md`](wiki/index.md)에 있습니다.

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
- deny 규칙 23개를 설정에 넣습니다.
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

- `PostToolUse`(Edit/Write): 파일 포맷과 그 파일 lint. 실패하면 출력과 함께 block합니다(편집은 이미 끝난 뒤의 피드백).
- `Stop`:
  - 리포트가 없으면 먼저 막아 쓰게 합니다(ask당 2번까지).
  - git 저장소가 아니거나 state id가 baseline과 같으면 건너뜁니다.
  - 작업 트리와 설정에 맞는 pass 기록이 이미 있으면 아래 분류보다 먼저 `pass`/`reused`로 끝냅니다. 이 기록은 `harness-verify run`이나 앞선 Stop이 남긴 것입니다. 이때 lint와 test 명령은 돌리지 않으며, `docs/`만 바꾼 ask도 기록이 있으면 같습니다.
  - 변경이 `docs/`나 `.harness/`뿐이면 건너뛰고, `docs/wiki`면 `wiki-lint`만 돕니다.
  - 위에 해당하지 않고 `lint`와 `test` 키가 둘 다 없으면 `unconfigured`로 기록합니다. 이때 stop은 허용합니다. `HARNESS_VERIFY_UNCONFIGURED`(기본 `warn`)는 Stop이 아니라 `harness ask`의 exit code를 정합니다.
  - 그 밖에는 리포트를 `.pending`으로 숨기고 바뀐 파일에 lint, test를 돌립니다. 통과하면 리포트를 복원합니다. 실패하면 시도 횟수를 올려 끝 40줄과 함께 block합니다.
  - 상한에 닿으면 리포트를 복원하고 `result: fail`로 stop을 허용합니다.
- `PreToolUse`(Bash): `harness-verify pushguard`는 명령 원문에 `push`와 `--no-veri`가 함께 있으면 deny합니다. 명령을 해석하지 않는 문자열 검사입니다. 그래서 `git commit --no-verify -m x && git push`도 deny합니다.
- push 검사(git `pre-push` 훅): `harness-run`은 implementer에게만 환경 변수를 내보냅니다. `GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_n`, `GIT_CONFIG_VALUE_n`으로 `core.hooksPath=<harness 저장소>/git-hooks`를 더하고, ask root를 `HARNESS_VERIFY_ROOT`에 담습니다. 저장소의 파일과 설정은 바꾸지 않습니다.
  - 다음 중 하나면 `harness-run`은 implementer를 시작하지 않습니다. `harness ask`는 `implementer's claude did not start` 아래에 사유 한 줄을 내고 exit 1로 끝납니다.
    - `GIT_CONFIG_COUNT`가 숫자가 아닙니다.
    - `git-hooks/pre-push`가 없거나 실행할 수 없습니다.
    - `git-hooks/`가 harness 체크아웃의 HEAD와 다릅니다. 수정, 삭제, untracked 파일, ignore된 파일도 다른 것으로 봅니다. 이 비교에서 `harness-run`은 `git-hooks/` 바로 아래의 dotfile을 뺍니다. dotfile은 이름이 `.`으로 시작하는 파일입니다. git은 이름이 `.`으로 시작하는 훅을 실행하지 않으므로 빼도 놓치는 훅이 없습니다. Finder는 연 폴더에 `.DS_Store`를 만드는데, 빼지 않으면 이 파일이 implementer 시작을 막습니다. harness 디렉터리에 `.git`이 없으면 `harness-run`은 이 비교를 건너뜁니다.
    - HEAD와 비교하는 git 명령이 실패합니다.
  - git은 push할 때 `git-hooks/pre-push`를 실행합니다. `harness-verify prepush`는 git이 stdin으로 준 ref마다 `<sha>^{tree}`에 현재 설정의 pass 기록이 있는지 봅니다. tag, `--all`, `--tags`도 기록이 있어야 합니다.
  - 기록은 `--base` 없는 `run all`이나 `stop`이 통과할 때 `<git-common-dir>/harness/verify.passes`에 `<tree> <cfg> <epoch> <ask-id>` 한 줄로 남습니다. worktree는 이 파일 하나를 함께 쓰고, 이 파일은 커밋하지 않습니다.
  - ref 삭제, 보낼 ref가 없는 push, `test`를 끈 설정, lint/test 키가 없는 설정은 허용합니다.
  - 거부 사유는 셋입니다. ref가 체크아웃한 트리가 아닙니다. 작업 트리가 HEAD와 다릅니다. `harness-verify run`을 아직 돌리지 않았습니다. 기록을 읽지 못하는 것 같은 내부 오류도 거부합니다(fail closed).
  - 설정은 push하는 폴더의 것을 씁니다. ask root가 같은 저장소이면 두 경우에 ask root의 설정을 대신 씁니다. 같은 작업 트리 안일 때(하위 디렉터리의 `.harness`)와 push하는 폴더에 설정이 없을 때입니다.
  - `git-hooks/`의 다른 훅 이름은 `_delegate`의 심볼릭 링크입니다. 저장소의 훅 디렉터리(`.git/hooks`, 또는 `.husky` 같은 `core.hooksPath`)에 같은 이름의 실행 파일이 있으면 `_delegate`가 실행합니다. `pre-push`는 harness 검사를 통과한 뒤 같은 stdin을 저장소의 훅에 넘깁니다.
- push 검사의 한계: 테스트하지 않은 작업을 push하는 실수를 막는 장치이고, 보안 경계는 아닙니다.
  - 다음은 훅을 거치지 않습니다. `git -c core.hooksPath=…`, `GIT_CONFIG_COUNT=0`, `env -u`나 `env -i`, `GIT_CONFIG_PARAMETERS`, `git send-pack`, GitHub API 쓰기, git이 아닌 push 도구, git 2.31 미만.
  - 스크립트나 alias 파일에 적은 `--no-verify`는 `pushguard`가 보지 못합니다.
  - Bash 명령 하나 안에서 조립한 `--no-verify`(`f=--no; git push $f-verify`, `"--no-""verify"`)는 `pushguard`가 거부하지 않습니다.
  - verify 설정이 gitignore된 `.harness/verify.local.json`에만 있는 저장소를 clone하면, clone에는 설정이 없습니다. `harness-verify prepush`는 clone을 미설정 저장소로 보고 push를 허용합니다.
  - `git-hooks/`에 링크가 없는 훅 이름은 implementer 환경에서 저장소의 훅으로 넘어가지 않습니다. git이 나중에 추가하는 이름과 git-p4의 `p4-*` 훅이 여기에 듭니다.
  - `jq`가 없으면 두 검사 모두 허용합니다.
  - implementer 환경에서 `git rev-parse --git-path hooks`는 harness의 `git-hooks`를 가리킵니다. 이 경로에 훅을 설치하는 도구는 저장소가 아니라 harness 체크아웃의 파일을 덮어쓸 수 있습니다. 이미 도는 실행은 이 변경을 알아채지 못하고, `harness-run`이 다음 implementer 시작을 거부합니다.
- reviewer는 먼저 `harness-verify has-pass <head sha>`를 실행하고, exit 0이면 suite를 돌리지 않습니다. exit 1이나 2이거나 리뷰 대상에 commit하지 않은 변경이 있으면 `harness-verify run all`을 실행합니다. 리포트에는 `reviewed: <전체 sha>` 줄을 적고, 마지막 줄에 `VERDICT: PASS|FAIL`을 적습니다.
  - 두 줄이 모두 있으면 `finish_report`가 `review.verdicts`에 한 줄을 붙입니다. 파일은 `<git-common-dir>/harness/review.verdicts`이고 커밋하지 않습니다.
  - 줄의 형식은 `<sha의 tree> PASS|FAIL <epoch> <ask-id>`입니다.
  - `reviewed:` 줄이 없거나 sha를 풀 수 없으면 기록하지 않습니다. 이때 stderr에 한 줄만 냅니다(exit 코드는 그대로).
- `gh pr create` 검사(conductor gate의 `pr_create_check`, `pr create`에만 적용): gate는 `gh pr create --head <branch> ...`만 받습니다. `create` 바로 뒤 두 단어가 `--head`와 `<branch>`여야 합니다. gate는 셸이 gh에 넘기는 단어, 곧 따옴표를 푼 단어를 읽습니다. gh의 플래그 문법은 흉내 내지 않습니다.
  - `<branch>`는 셸 따옴표를 푼 뒤 평범한 ref 이름이어야 합니다(`--head 'rec'`는 허용). 이름은 `refs/remotes/origin/<branch>`, 없으면 `refs/heads/<branch>`로 풉니다. 따옴표를 푼 값이 다음 중 하나면 deny합니다.
    - 비어 있습니다.
    - `-`로 시작합니다.
    - `owner:` 접두사, 따옴표, 공백, 메타문자가 있습니다.
  - 뒤쪽 단어가 다음 중 하나면 deny합니다.
    - 정확히 `--head`입니다.
    - `--head=`로 시작합니다.
    - `-H`로 시작합니다.
    - `H`가 든 짧은 플래그 묶음(`-dH`)입니다.

    값 단어도 같은 규칙으로 판정합니다. 따옴표로 묶은 제목(`--title 'fix -H parsing'`)은 한 단어이므로 허용합니다.
  - 명령은 `gh pr create --head <branch>`로 시작해야 합니다. `pr` 앞에 전역 플래그가 있으면 deny합니다.
  - 뒤쪽 단어가 다음 중 하나여도 deny합니다.
    - 정확히 `--repo`입니다.
    - `--repo=`로 시작합니다.
    - `--hostname`으로 시작합니다.
    - `R`이 든 짧은 플래그 단어(`-R`, `-dR`)입니다.
  - gate는 이 저장소의 `origin/<branch>` 트리(없으면 로컬 브랜치)를 검사하고 저장소 지정을 거부합니다.
  - 알려진 한계가 있습니다. gate는 다음 설정이 PR 대상을 바꾸는 것을 볼 수 없습니다.
    - gh 자체의 base 저장소 설정(`gh repo set-default`, `upstream` remote)
    - conductor 자신의 환경에 export된 `GH_REPO`나 `GH_HOST`

    다만 명령 앞에 붙인 대입은 gate가 deny합니다.
  - 알려진 한계가 하나 더 있습니다. gate는 `origin/<branch>`를 마지막으로 fetch한 값으로 풉니다. conductor는 `git fetch`를 실행할 수 없습니다. 원격 브랜치만 바뀌면(GitHub의 "Update branch", 다른 clone의 push) gate는 이전 트리를 검사합니다.
  - 그 밖의 모양은 사유 하나로 deny합니다. 그 모양은 다음과 같습니다.
    - `--head`가 없습니다.
    - `--head`가 첫 단어가 아닙니다.
    - `--head=X`입니다.
    - `-H X`입니다.
  - `harness-verify has-pass <head>`는 읽기 전용이고 테스트를 돌리지 않습니다. 이 명령이 head 트리에서 현재 설정의 pass 기록을 찾지 못하면 gate가 deny합니다. `test`를 끈 설정과 lint/test 키가 없는 설정은 허용합니다.
  - 이어서 `review.verdicts`에서 그 트리의 마지막 판정이 FAIL이면 deny합니다. 판정이 없으면 허용합니다. 같은 트리의 뒤쪽 PASS도 허용합니다.
  - 다음 중 하나면 gate가 `pr create`만 사유와 함께 deny합니다.
    - git이 실패합니다.
    - 기록을 읽을 수 없습니다.
    - `harness-verify`가 PATH에 없습니다.

    우회 수단은 없고 사용자가 자기 터미널에서 PR을 엽니다.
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

