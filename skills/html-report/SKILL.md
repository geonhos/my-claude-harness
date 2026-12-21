---
name: html-report
description: Report finished work, and show what the user must decide, approve or check, as an interactive HTML page. Load before you write the page. Not for a plain answer or a progress update.
---

# HTML report

Use this for every report of finished work, and when the user must decide, approve or check something. Answer plain questions and give progress updates in chat.

## File
- Make one self-contained HTML file: inline CSS and JS, no network requests, no external fonts.
- Write it to the session scratchpad directory, or to a new temporary directory when there is none. Never write it into the repository.
- Run `open <path>` on macOS. In chat, give the full path and a one-line conclusion.

## Content
- Keep text to a minimum. Show it visually first; write only what a visual cannot say.
- Put the conclusion in one line at the top.
- Show state with a diagram, cards, a table, colour plus a label, or a before/after toggle. Avoid paragraphs. No sentence in a card over 40 characters.
- Put detail behind a click (`<details>`, tabs).
- Always show a failure, a skipped step or an unverified item. Never hide it behind a click.

## Choices
Leave this part out when the user has nothing to decide.

- One card per decision, at most 4 options each. Put the recommended option first, mark it "(권장)" and preselect it. Give each option its consequence in a few words.
- A button copies the answer as short text, for example `1A 2B`. The page also shows that text, so the user can copy it by hand.
- Tell the user to paste the text into the chat. The page cannot send it.
- Never treat the preselected options as an answer. Wait for the user's reply.

## Page
- Write the page text in Korean. Make it readable in light and dark mode and in a narrow window.
- Use real buttons and radio inputs, so the keyboard works.
- Escape any text that comes from files or command output. Never include secrets.
