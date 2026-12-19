---
name: codex-review
description: "Final-pass cross-family review by GPT-6.3 Astra via Codex CLI: headline-claim check after Claude agents finish a consequential analysis, review of a major architectural change, or review of a repo's current architecture. Also plain diff correctness review. Sends code to OpenAI. Unverified second opinion; spawn the astra-reviewer agent."
argument-hint: "--repo DIR --mode diff|claims|arch [--only PATH...] [--exclude PATTERN...] [--base REF|--staged|--working] [--claims PATH|--claim TEXT] [--plan PATH] [--include PATH...] [--focus TEXT] [--dry-run] [--detach | --wait OUT]"
---
# codex-review

Runs OpenAI GPT-6.3 Astra (`gpt-6.3-astra`, effort `high` by default) through `codex exec` in its read-only sandbox, as the LAST review gate on consequential work. It is a second opinion, never a verdict: the orchestrator checks every finding before anything is changed.

## Modes
- `diff` -- correctness review of a diff plus line-numbered `--files`. Payload only: Codex runs in an EMPTY temp dir.
  `${CLAUDE_SKILL_DIR}/scripts/codex_review.py --repo DIR --mode diff --base main --files src/x.py --spec PLAN.md`
- `claims` -- headline-claim check (DE/GSEA/scoring/stats). Codex runs read-only in a FILTERED SNAPSHOT of the repo and may recompute from tables in it. Verdict per claim: robust | overstated | unsupported | inverted | cannot tell.
  `${CLAUDE_SKILL_DIR}/scripts/codex_review.py --repo DIR --mode claims --claims claims.md --include results/de_tables --detach`
- `arch` -- architecture review of the snapshot, plus a proposed change if `--plan` and/or a diff source is given.
  `${CLAUDE_SKILL_DIR}/scripts/codex_review.py --repo DIR --mode arch --plan .claude/plans/x.md --base main --detach`

Scoping: `--only PATH...` (repo-relative files/dirs) is an allowlist: the snapshot holds only tracked files under those paths (a named file is included even if untracked); in diff mode it also restricts the diff (not `--files`). A path that escapes the repo or matches nothing -> exit 2. Files left out by `--only` are not listed one by one: `skipped.txt` gets one summary line and `meta.json` records `only` and `only_excluded_count` (`only_excluded_diff_count` for the diff). `--include` still adds on top. `--exclude PATTERN...` uses `.codexreviewignore` matching and applies to the snapshot, the diff and `--files` (reason `--exclude`). All guards below apply on top of both.

Other flags: `--focus TEXT`, `--model M`, `--effort E`, `--timeout SEC`, `--max-bytes N` (payload), `--max-file-bytes N`, `--max-snapshot-bytes N`, `--out DIR` (must be new or empty), `--dry-run`, `--keep-snapshot`, `--detach`, then `--wait OUT [--max-wait SEC]` (default 540 s; exit 8 = still running, call again). Env defaults: `CODEX_REVIEW_MODEL=gpt-6.3-astra`, `CODEX_REVIEW_EFFORT=high`, `CODEX_REVIEW_TIMEOUT=1800`, `CODEX_REVIEW_MAX_BYTES=400000`, `CODEX_REVIEW_MAX_FILE_BYTES=300000`, `CODEX_REVIEW_MAX_SNAPSHOT_BYTES=20000000`, `CODEX_BIN=codex`.

Codex call: `codex exec -m MODEL -c model_reasoning_effort="EFFORT" -s read-only --skip-git-repo-check --ephemeral --ignore-user-config --ignore-rules --json -o OUT/review.md -` with the payload on stdin, in its own process group (killed whole on timeout).

## Outputs (`$OUT`, default `${TMPDIR:-/tmp}/codex-review/<UTC>-<pid>`)
`payload.md` (exactly what went on stdin), `manifest.txt` (snapshot relpath + bytes), `skipped.txt` (relpath + reason), `events.jsonl`, `stderr.log`, `review.md`, `meta.json` (mode, model, effort, sizes, duration, codex version, every shell command Codex ran, `outside_paths`, token usage, sandbox flags), `status` (`running` or `done <exit>`). The snapshot is deleted after the run unless `--keep-snapshot` (kept on `--dry-run`). Last stdout line: `review.md` path (or `$OUT` for `--dry-run`/`--detach`). `--dry-run` also prints a one-line summary on stderr: mode, snapshot file count and bytes, skipped count, `home_path_hits`, OUT.

Paths in the payload: script-generated text never contains an absolute path. Spec/claims/plan/files are named repo-relative when inside the repo, else by basename; the snapshot root is ".". User-supplied content (spec, claims, focus, diff, files) is NOT rewritten: it is scanned for your home directory and the absolute repo path, and hits are reported as `home_path_hits` (count + up to 10 `source:line`) in `meta.json` with a stderr warning, also on `--dry-run`.

## Guards
Skipped and reported, in the diff, `--files` and the snapshot: `.env*`, `*.pem`, `*.key`, `id_rsa*`, `*credentials*`, `*secret*`, `*.p12`, `auth.json`, binaries (NUL byte in the first 8000 bytes), files over max-file-bytes, symlinks (never followed), `*.docx`/`*.pptx`, and `.codexreviewignore` matches. `.codexreviewignore` at the repo root: one pattern per line, `#` comments; a path is dropped if the pattern fnmatches the whole relative path, any leading directory of it (`private` drops `private/**`), or, for a pattern without `/`, its basename. `*` also matches `/`; no `!` negation. The snapshot is `git ls-files` (working-tree content) plus `--include` paths, which must stay inside the repo. Refused (exit 2): any path argument under a refused root, a non-git `--repo`, an existing non-empty `--out`. Refused roots are the union of `CODEX_REVIEW_REFUSED_ROOTS` (absolute paths, `:`-separated) and the file `${CODEX_REVIEW_CONFIG_DIR:-${XDG_CONFIG_HOME:-~/.config}/codex-review}/refused_roots` (one absolute path per line, `#` comments); with neither there are none. The active list is in `meta.json` `refused_roots`, and the refusal message names the matching root.

## Exit codes
0 ok; 2 usage/refusal; 3 nothing to review or over a size cap (never truncated); 4 codex not found; 5 codex failed (run `codex login` from your own terminal if it is auth); 6 timeout; 7 model not available to this account (pass `--model` explicitly; never substitute silently); 8 `--wait` only: still running.

## Spawning
Agent tool: `subagent_type: "astra-reviewer"` with repo path, mode, claims/plan/spec paths, diff base, include paths, focus. Workflow: `agent(prompt, {agentType: 'astra-reviewer'})`. The agent runs `--detach` then `--wait`, tags citations, and relays findings verbatim.

## Where it sits
The orchestrating session plans -> your builder agent builds -> your Claude reviewer agent reviews -> the builder repairs (max 2 rounds) -> astra-reviewer runs ONCE after that loop converges -> the orchestrating session verifies each Astra finding -> the builder repairs. A second Astra pass only if the first had blockers and the user agrees. (The project docs use the author's names `opus-builder`, `opus-reviewer` and "Fable" for these roles; only `astra-reviewer` ships with this skill.) Warranted for: consequential headline claims before they are reported, a major architectural change, an on-demand architecture review. Not for routine diffs or lookups.

## Rules
- Unverified second opinion; check every finding before acting.
- Content goes to OpenAI. For unpublished work, scope claims/arch reviews with `--only` to the files the task concerns (plus `--include` for result tables), then run `--dry-run` and read `manifest.txt` (and `payload.md`) before the real run. Fix any `home_path_hits` in your spec/claims first. Use `--exclude` or `.codexreviewignore` for anything else that must not leave the machine.
- Never on paths under your refused roots (see the project README) or on manuscripts.
- At most one Astra pass per task unless the user asks.
- What the sandbox does and does not confine: `-s read-only` blocks writes (verified live: `touch` failed with "Operation not permitted"), but it does NOT restrict reads. Verified live 2026-12-14 (codex-cli 0.177.4): a command in the read-only sandbox read a file outside its working dir. The snapshot limits what Codex is pointed at, not what it can read. The audit (`meta.json` `commands` and `outside_paths`) is the check; `outside_paths` is best effort (paths parsed from the command text).
