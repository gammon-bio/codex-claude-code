# Proposed CLAUDE.md addition (optional)

A snippet you can add to your own `CLAUDE.md` (for example under a section that lists which agent does what). Nothing is edited for you.

The names `opus-builder` and `opus-reviewer` and "the orchestrating session" are examples for "your builder agent", "your Claude reviewer agent" and the main Claude Code session that plans and checks. Replace them with your own; only `astra-reviewer` ships with this repo.

- **GPT-6.3 Astra via `astra-reviewer` (Haiku 5.5 relay, effort low), final-pass cross-family review.** Runs the `codex-review` skill (`codex exec`, read-only, default `gpt-6.3-astra` effort high) ONCE, after the opus-builder/opus-reviewer loop has converged, on: consequential headline claims (`--mode claims`), a major architectural change or an on-demand architecture review (`--mode arch`). Never the only reviewer and never a verdict: the orchestrating session checks each finding before opus-builder acts on it. A second pass only if the first had blockers and the user agrees. It sends repo content to OpenAI: for unpublished work scope it with `--only`, run `--dry-run` and read `manifest.txt`/`payload.md` first. Its read-only sandbox does not restrict reads; check `outside_paths` in the relay's report.

Optional permission allow rule, to add yourself to your settings:

    Bash(~/.claude/skills/codex-review/scripts/codex_review.py *)
