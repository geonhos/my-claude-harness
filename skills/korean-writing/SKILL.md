---
name: korean-writing
description: Korean writing guide for text people read. Load before writing an issue, a PR body or a Korean document (README.md); not needed for code or English text.
---

# Korean writing guide

Use this before you write an issue, a PR body or a Korean document.
If the repository's own instructions set a different rule, follow them.
Sources: NIKL public-language guides, Kakao Developers documentation guideline, Microsoft Korean style guide, MOLEG 「알기 쉬운 법령 정비기준」.

## Register
- 합니다체 everywhere: chat, issues, PR bodies, documents. No 해요체, no 한다체.
- Questions: "~합니까?", "~할까요?". Requests: "~해 주십시오". Instructions: "~해야 합니다", not "~하세요".
- Fragments without a verb ending are fine in tables and lists.
- Keep code, commands, file names and fixed tokens as they are (`## Summary`, `## Test plan`, `Fixes #N`).
- Do not rewrite existing text only to change the register.

## Sentences
- One point per sentence. Split above 60 characters, unless a path or a command makes it long.
- When you split or shorten, keep every fact, number and conditional. "걸렀을 것입니다" does not become "걸렀습니다". Add no inference.
- The subject is whoever acts in the source. Never swap in an actor the source does not name.
- Do not drop the subject, the object or particles.
- Passive only when the subject cannot act ("파일이 저장됩니다") or the actor does not matter. No double passive: "보여지다" → "보이다", "쓰여진" → "쓰인".
- Subject and predicate agree: "이유는 … 비슷하다" → "이유는 … 비슷하기 때문이다".
- Double negation becomes positive: "포함이 안 되지는 않습니다" → "포함됩니다".
- State what is certain plainly: "~할 수 있을 것으로 보입니다" → "~합니다".
- End an action with a verb: "실행할 예정입니다" → "실행합니다", "수정이 필요합니다" → "수정해야 합니다". "입니다" is for definitions, values and states.
- Joined items share one structure: "평화 수호와 인권을 보장하는 것" → "평화를 수호하고 인권을 보장하는 것".
- A chain of three or more nouns may stay only with a proper name, a code, a command, a file name or a tool name.
- The first sentence of a paragraph is its conclusion. One topic per paragraph, at most five sentences.

## Translationese
Do not write "~에 대한", "~에 의해", "~을 통해", "~을 진행/수행하다".

- 버튼이 클릭되어야 → 버튼을 클릭해야
- 호환성 제고를 위하여 → 호환성을 높이기 위하여
- 이 앱에 대한 사용 권한 설정 → 이 앱의 사용 권한 설정
- 이성계에 의해 건국되었다 → 이성계가 건국했다
- 품질에 있어서 → 품질 면에서
- 구체화시켜 → 구체화해
- 새로 고침 수행에 실패했습니다 → 새로 고치지 못했습니다
- 현장에서 필요로 하는 → 현장에서 필요한
- 권한을 가지고 있지 않습니다 → 권한이 없습니다
- 현장 방문을 통한 → 현장 방문으로
- 진행 중에 있습니다 → 진행하고 있습니다
- 충족하는지 여부 → 충족하는지
- 계속하기를 원하십니까? → 계속하시겠습니까?

## Words
- Plain words: 제고 → 높이기, 향후 → 앞으로, 금년 → 올해, 실시하다 → 하다.
- Product, language and tool names stay in English (Git, GitHub, Java). Do not respell them in Hangul.
- Other English terms: Korean with the original at first mention, "메서드(Method)", then Korean only.
- Loanwords: 애플리케이션, 콘텐츠, 디렉터리, 메시지, 메서드, 릴리스, 라이선스.
- "최신", "기존", "새로운" need a version or a date. "많은", "곧", "잠시" become numbers.
- Do not close a list with "등" or "기타". Name every item.
- No filler ("좋은 질문입니다", "살펴보겠습니다"), no metaphors, no closing pleasantries.

## Checklist
- Count each sentence. Split every one over 60 characters.
- Do subject and predicate agree? Is any phrase translated or passive for no reason?
- Is each thing named by one term, and is every fact, number and conditional kept?
