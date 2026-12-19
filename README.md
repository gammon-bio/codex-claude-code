# codex-reviewer

A Claude Code skill (`codex-review`) and subagent (`astra-reviewer`) that ask OpenAI's GPT-6.3 Astra, through the Codex CLI in its read-only sandbox, for a final-pass second opinion on work that Claude agents have already built and reviewed. It has three uses: a headline-claim check on an analysis, a review of a major architectural change, and a review of a repo's current architecture. It also does plain diff review. The output is an unverified second opinion, not a verdict: check every finding before acting on it.

## What it sends and what it does not confine

- Content goes to OpenAI under your own Codex login.
- `diff` mode sends one payload file (prompt + diff + named files); Codex runs in an empty temp dir.
- `claims` and `arch` modes also give Codex a filtered, read-only copy (snapshot) of the repo's tracked files to read.
- Guards: secret-looking files, binaries, oversize files, symlinks, `.docx`/`.pptx`, `.codexreviewignore` / `--exclude` matches and paths under your refused roots are never sent; `--only` narrows the snapshot to what you name.
- The read-only sandbox blocks writes but does NOT restrict reads: Codex can read files outside the snapshot if it chooses to. The prompts tell it not to, and the audit in `meta.json` (`commands`, `outside_paths`) records what it ran, but that audit is best effort.
- Always run with `--dry-run` first on private work and read what would be sent.

## Requirements

- Claude Code.
- Codex CLI, signed in (`codex login`). Tested with codex-cli 0.177.4.
- A Codex account that serves the model. Default `gpt-6.3-astra`; override with `--model` or `CODEX_REVIEW_MODEL`.
- Python 3.9+ at `/usr/bin/python3` (standard library only).
- git.
- Developed and tested on macOS only. Linux is untested.

## Install (manual)

```
git clone https://github.com/gammon-bio/codex-claude-code.git && cd codex-claude-code
bash tests/run_tests.sh        # offline; uses a stub instead of codex
./install.sh                   # or: ./install.sh --dest DIR
```
Then start a new Claude Code session so the agent and skill are loaded.

`install.sh` writes two things: `~/.claude/skills/codex-review/` (the skill, script and prompts) and `~/.claude/agents/astra-reviewer.md` (the agent). It refuses to overwrite either one (including a dangling symlink) unless you pass `--force`. Uninstall by deleting those two targets.

## Set up with Claude Code

(a) Open Claude Code in the cloned repo and paste:

> Read the README section 'Instructions for Claude Code' and set this up for me.

(b) Instructions for Claude Code

Follow these steps in order. Do not make a live review call on any real repo during setup.

1. Run `codex --version`. If `codex` is missing, stop and point the user to the official Codex CLI install docs. Do not install it yourself.
2. Never run `codex login` or `codex logout`, and never read `~/.codex/auth.json` or any token. Ask the user to run `codex login` in their own terminal and to confirm when done.
3. Run `bash tests/run_tests.sh` (offline, uses a stub) and report the pass/fail tally.
4. Run `./install.sh`. If it reports that a target exists, show the user what would be overwritten and ask before re-running with `--force`.
5. Check the model with ONE one-line probe from an empty temp dir:
   `codex exec -m gpt-6.3-astra -s read-only --skip-git-repo-check --ephemeral "Reply with exactly: OK"`
   If it is rejected, report the exact message and ask the user which model their account lists to set as `CODEX_REVIEW_MODEL`. Never substitute a model silently.
6. Run a dry run on THIS repo (no model call):
   `~/.claude/skills/codex-review/scripts/codex_review.py --repo . --mode arch --dry-run`
   Show the user the stderr summary and `manifest.txt` from the printed output dir, so they see what a run would send.
7. Ask (do not assume) whether to:
   (i) add the snippet in `docs/CLAUDE_MD_PROPOSED.md` to their CLAUDE.md, adapting the agent names to their own;
   (ii) create the refused-roots file (see "Scoping and guards") listing directories that must never be reviewed;
   (iii) add the permission allow rule from `docs/CLAUDE_MD_PROPOSED.md`.
8. Tell the user to start a new Claude Code session so the agent is loaded. Finish with a short report of what was done and what was not done.

## Usage

```
S=~/.claude/skills/codex-review/scripts/codex_review.py
# diff: payload only, codex runs in an empty temp dir
$S --repo DIR --mode diff --base main --files src/x.py --spec PLAN.md
# claims: filtered read-only snapshot. Scope it with --only to the files the claims rest on;
# --include adds untracked result tables; --exclude drops patterns.
$S --repo DIR --mode claims --claims claims.md --only R/05_de.R R/io.R --include results/de --dry-run
#   read the stderr summary (files, bytes, skipped, home_path_hits), manifest.txt and payload.md first
$S --repo DIR --mode claims --claims claims.md --only R/05_de.R R/io.R --include results/de --detach   # prints OUT
$S --wait OUT                     # exit 8 = still running, call again
# arch: current architecture, or a proposed change
$S --repo DIR --mode arch --plan docs/change-plan.md --base main --exclude "data/*" --detach
```

From Claude Code: ask for the `astra-reviewer` agent with the repo path, mode, and claims/plan/spec paths (it runs `--detach` then `--wait`, checks every `path:line` citation, and relays the findings verbatim), or use `/codex-review`.

Outputs, in the printed `$OUT` dir: `payload.md`, `manifest.txt`, `skipped.txt`, `events.jsonl`, `stderr.log`, `review.md`, `meta.json`, `status`. Full flag list: `skill/codex-review/SKILL.md`.

| Exit | Meaning |
|------|---------|
| 0 | ok (last stdout line is the `review.md` path; `$OUT` for `--dry-run`/`--detach`) |
| 2 | usage error or refusal (refused root, path escaping the repo, non-git repo, non-empty `--out`) |
| 3 | nothing to review, or over a size cap (never truncated) |
| 4 | codex not found |
| 5 | codex failed (if it is auth, run `codex login` in your own terminal) |
| 6 | timeout (whole process group killed) |
| 7 | model not available to the account Codex is signed in to |
| 8 | `--wait` only: still running |

## Scoping and guards

- `--only PATH...`: allowlist. The snapshot holds only tracked files under these repo-relative paths (a named file is included even if untracked); in diff mode it also restricts the diff. A path that escapes the repo or matches nothing exits 2.
- `--include PATH...`: adds untracked files or dirs (for example result tables) on top.
- `--exclude PATTERN...`: drops matches from the snapshot, the diff and `--files`.
- `.codexreviewignore` at the repo root: one pattern per line, `#` comments. A path is dropped if the pattern fnmatches the whole relative path, any leading directory of it (`private` drops `private/**`), or, for a pattern without `/`, its basename. `*` also matches `/`; no `!` negation. `--exclude` uses the same matching.
- Refused roots: any `--repo`, `--include`, `--only`, `--files`, `--spec`, `--claims` or `--plan` under one exits 2. They come from `CODEX_REVIEW_REFUSED_ROOTS` (absolute paths separated by `:`) and from the file `${CODEX_REVIEW_CONFIG_DIR:-${XDG_CONFIG_HOME:-~/.config}/codex-review}/refused_roots` (one absolute path per line, `#` comments). With neither, nothing is refused for this reason. The active list is recorded in `meta.json`.
- Always skipped and listed in `skipped.txt`: `.env*`, `*.pem`, `*.key`, `id_rsa*`, `*credentials*`, `*secret*`, `*.p12`, `auth.json`, binaries (NUL byte in the first 8000 bytes), files over `--max-file-bytes`, symlinks (never followed), `*.docx`, `*.pptx`.
- Home-path warning: script-generated payload text never contains absolute paths. Your own content (spec, claims, diff, files) is not rewritten; lines containing your home directory or the absolute repo path are reported as `home_path_hits` in `meta.json` and on stderr, including on `--dry-run`.

## Where it fits

Astra is meant to run once, at the end: a builder agent builds, a Claude reviewer agent reviews, the builder repairs (at most 2 rounds), then `astra-reviewer` gives one cross-family pass, the orchestrating session checks each finding, and the builder fixes only the confirmed ones. A second Astra pass only if the first found blockers and the user agrees. It is not for routine diffs or lookups. Details: `docs/PIPELINE.md`. The names `opus-builder`, `opus-reviewer` and "Fable" there and in `examples/` are the author's own agent names, used as examples; only `astra-reviewer` ships with this repo.

## Limitations and unverified points

Details of what was verified live: `docs/VERIFICATION.md`.

- The read-only sandbox does not restrict reads; the audit (`outside_paths`) is parsed from command text and misses paths built at run time.
- The login decides which models you get: an enterprise-managed login may reject a model that a personal login serves. The Codex desktop app and the CLI share `~/.codex`, so signing the app into another account switches the CLI too.
- macOS only; Linux is untested.
- A one-line prompt still costs tens of thousands of input tokens of Codex overhead.
- The default effort `high` has not been exercised on a large repo.
- The `turn.failed` event shape is parsed defensively (`error.message` or `error`).
- Whether network access is blocked for commands in `-s read-only` was not probed (the prompts forbid it).
- Whether web search or other non-shell tools are available with `--ignore-user-config` is unknown (`meta.json` `item_types` counts every item type, so one would show up).
- Process-group kill on timeout is verified only with the stub and its child, not with the real codex.

## Tests

`bash tests/run_tests.sh` runs the acceptance suite against `tests/fake_codex` (selected via `CODEX_BIN`). It makes no network calls, writes only to a temp dir, and points `CODEX_REVIEW_CONFIG_DIR` at that temp dir so your real config is not read.

## License

MIT. See LICENSE.
