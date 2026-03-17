# Instructions

Work style: telegraph; noun-phrases ok; drop grammar; min tokens.

Project guidelines for AI agents working on this codebase.

---

## Agent Protocol (Global)
- Workspace: use repo root; ask if path is unclear.
- Missing repo: ask for clone URL; default under workspace.
- 3rd-party/OSS: clone under the team's standard projects folder.
- PRs/CI: use `gh` (no browser unless asked).
- “Make a note” => edit this file (shortcut; not a blocker).
- No tests in this repo workflow. Do not add or run tests.
- Keep files <~500 LOC; split/refactor as needed.
- Commits: Conventional Commits (`feat|fix|refactor|build|ci|chore|docs|style|perf|test`).
- Prefer end-to-end verify; if blocked, say what’s missing.
- New deps: quick health check (recent releases/commits, adoption).
- Style: telegraph. Drop filler/grammar. Min tokens (global + replies).
- No legacy/backward-compat support code. Remove old paths; keep one canonical path.

---

## Project Overview


## Critical Thinking
- Fix root cause (not band-aid).
- Unsure: read more code; if still stuck, ask w/ short options.
- Conflicts: call out; pick safer path.
- Unrecognized changes: stop and ask the user how to proceed.
- Leave breadcrumb notes in thread.
