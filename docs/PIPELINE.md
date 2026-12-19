# Review pipeline with an Astra final pass

Astra (GPT-6.3 Astra via `astra-reviewer`) is the last gate on consequential work. It runs after the Anthropic build/review loop has converged, once, and its findings are checked by the orchestrating session before anything is changed.

**About the agent names.** `opus-builder`, `opus-reviewer` and "Fable" below are the author's own names, used as examples: read them as "your builder agent", "your Claude reviewer agent" and "the orchestrating session" (the main Claude Code session that plans and checks). Only `astra-reviewer` ships with this repo. The stage logic does not depend on the names.

## Stages

| # | Stage | Who (named agent) | Gets | Returns | Stop condition |
|---|-------|-------------------|------|---------|----------------|
| 1 | Plan | Fable (orchestrating session) | The user's request, repo state | Spec in `<repo>/.claude/plans/` with acceptance criteria | Spec written |
| 2 | Build | `opus-builder` | Spec slice, boundaries, output paths | Paths + one-paragraph summary, its own check results | Acceptance check passes |
| 3 | Review | `opus-reviewer` | Spec, code/output paths, what to check | Numbered defects with `file:line` | Nothing found, or defects listed |
| 4 | Repair | `opus-builder` (same agent via SendMessage) | Reviewer defects checked by the orchestrator | Fixes + re-run check | Max 2 repair rounds per reviewer, then climb the effort ladder or ask the user |
| 5 | Astra | `astra-reviewer` | Repo path, mode (`claims`/`arch`/`diff`), claims/plan/spec paths, diff base, include paths, focus | Astra findings verbatim with `[cite ok/BAD]` tags, paths of `review.md`/`payload.md`/`manifest.txt`, skipped list, `outside_paths` | Runs ONCE, only after stage 3-4 converged |
| 6 | Verify | Fable (orchestrating session) | Astra's findings | Each finding marked confirmed / rejected with evidence | Every finding has a verdict |
| 7 | Final repair | `opus-builder` | Confirmed Astra findings only | Fixes + re-run check | Max 2 rounds. A second Astra pass only if the first had blockers AND the user agrees |

The orchestrator never forwards an Astra finding to the builder unchecked: it is an unverified second opinion from another model family.

## When Astra is warranted
- **claims**: a consequential analysis (DE, GSEA, scoring, stats) is about to report headline numbers. Pass the claims file and `--include` the result tables they come from.
- **arch + change**: a major architectural change to a repo (`--plan` and/or `--base`).
- **arch**: the user asks for a review of a repo's current architecture.
- **diff**: a correctness-critical diff where a cross-family pass is wanted (a cheaper reviewer is the better choice for routine ones).

## When it is not
- Routine diffs, lookups, docs-only changes.
- Anything unpublished, unless `--dry-run` was run first and `manifest.txt`/`payload.md` were read: content goes to OpenAI.
- Anything under your refused roots (see README; the script refuses) or manuscripts.
- A second pass "to be sure": at most one Astra pass per task unless the user asks.

## Long runs
High effort can outlast one Bash tool call (10 min). The relay runs `--detach`, then `--wait OUT` (540 s per call, exit 8 = still running, call again). The script's own `--timeout` (default 1800 s) bounds the whole run.
