# Changelog

## 2026-12-14
- Initial build from the design spec: `codex_review.py` (modes diff | claims | arch, payload-only diff mode, filtered read-only snapshot for claims/arch, guards, `.codexreviewignore`, size caps, detach/wait, audit of Codex commands and outside paths, token usage), three prompts, `astra-reviewer` relay agent, `SKILL.md`, `install.sh`, stub test suite (18 groups), `docs/PIPELINE.md`, `docs/CLAUDE_MD_PROPOSED.md`, workflow example.
- Investigated against codex-cli 0.177.4 (3 live calls, throwaway fixture only): read-only sandbox reads outside the working dir; no working read restriction found (permission-profile `"none"` entries abort the sandbox); real JSONL shapes for command and usage events recorded (now in `docs/VERIFICATION.md`) and copied into the stub; `--ignore-user-config` and `--ignore-rules` adopted; `gpt-6.3-astra` answered a probe on a personal login.
- First commit (72920ad); installed locally with `install.sh`; the CLAUDE.md snippet was applied by the author, the allow rule left optional.

## 2026-12-14 (later) -- snapshot scoping and payload path scrubbing
- `--only PATH...`: allowlist for the claims/arch snapshot (tracked files under the paths; a named untracked file is included); also restricts the diff. Escape or no match -> exit 2. One summary line in `skipped.txt`; `only`, `only_excluded_count`, `only_excluded_diff_count` in `meta.json`.
- `--exclude PATTERN...`: `.codexreviewignore` matching, applied to snapshot, diff and `--files` (reason `--exclude`).
- Payload: spec/claims/plan/files named repo-relative or by basename, snapshot root ".", no absolute path in script-generated text. User content scanned for the home dir and absolute repo path -> `home_path_hits` in `meta.json` + stderr warning (also on `--dry-run`); not rewritten.
- `--dry-run` prints a one-line stderr summary (mode, snapshot files/bytes, skipped, home_path_hits, OUT).
- Exit 7 message now says to check which account Codex is signed in to; the docs record the enterprise vs personal login finding and drop the exit-7 item from "Still unverified".
- Why: a first real use would have snapshotted every tracked file of a private repo, and a spec file carried a home-directory path into the payload.
- Tests: 8 new groups (19-26); suite 26/26. Not reinstalled, not committed.

## 2026-12-19 -- public-release prep
- Refused roots are now configurable instead of a hardcoded path: union of `CODEX_REVIEW_REFUSED_ROOTS` (`:`-separated absolute paths) and `${CODEX_REVIEW_CONFIG_DIR:-${XDG_CONFIG_HOME:-~/.config}/codex-review}/refused_roots`; none by default. Same exit-2 refusal for every path argument, the message names the matching root, and `meta.json` records `refused_roots`.
- Removed owner-specific content from every tracked file. `opus-builder`, `opus-reviewer` and "Fable" are now labelled as example agent names; the workflow snippet takes agent types from constants at the top.
- README rewritten for new users, including a set-up section Claude Code can follow; the live-test notes moved to `docs/VERIFICATION.md`.
- `.gitignore` now covers `HANDOFF.md`, `OPEN_QUESTIONS.md` and `.claude/`.
- Tests: group 14 rewritten for env and config-file refused roots; the suite points `CODEX_REVIEW_CONFIG_DIR` at a temp dir.
