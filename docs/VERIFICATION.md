# What live testing established

Recorded on 2026-12-14 against codex-cli 0.177.4 on macOS (Apple Silicon). Three live `codex exec` calls were made, all against a throwaway fixture repo in a scratch directory. Everything else was checked with `--help` output, `codex sandbox` (no model call), or the stub test suite.

## Flags
- Every flag the script passes exists in `codex exec --help`: `-m`, `-c`, `-s read-only`, `--skip-git-repo-check`, `--ephemeral`, `--ignore-user-config`, `--ignore-rules`, `--json`, `-o`, and `-` (prompt on stdin).
- `-c` is marked "Deprecated. Override a legacy configuration key", but `-c model_reasoning_effort="low"` was accepted. `exec` has no dedicated effort flag.
- `--ignore-user-config` is used: auth and the model still work with it. It drops `config.toml` (plugins, MCP servers, notify hook). Auth still comes from `CODEX_HOME`.
- `--ignore-rules` is used (drops user execpolicy `.rules` files); verified in the end-to-end run.
- Never passed: `--dangerously-bypass-approvals-and-sandbox`, `--dangerously-bypass-hook-trust`, `--trust`, `--add-dir`, `--approve-for-me`, `workspace-write`, `danger-full-access`. The script refuses to build an argv containing any of them.

## Read scope of the read-only sandbox
- In `codex exec -s read-only`, the model ran `head -n 1 <scratch>/outside.txt` from a working dir that did not contain the file, and got its content. Reads outside the working dir are NOT blocked.
- `codex sandbox` (the same seatbelt policy, no model) also read `/etc/hosts` and the outside file.
- `touch` in the working dir failed with "Operation not permitted": writes are blocked.

## Attempts to restrict reads (via `codex sandbox`, no model calls)
- Permission profiles exist: `-P NAME`, configured as `[permissions.NAME] filesystem = {"<path>" = "read"|"write"|"none"}`, with special paths such as `:minimal` and `:workspace_roots`.
- A profile defined with `-c` takes effect: a `"write"` entry allowed `touch`.
- A profile without a `"none"` entry still read outside files.
- ANY `"none"` entry made the sandboxed command abort with exit 134 and no message.
- `sandbox_mode` and `permission_profile` cannot both be set.
- Result: no working read restriction was found, so the script keeps `-s read-only` and relies on the snapshot (what Codex is pointed at) plus the audit (what it actually ran).

## JSONL event shapes (`--json`)
- `thread.started` (`thread_id`), `turn.started`.
- `item.started` / `item.completed` with `item.type`:
  - `agent_message`: `text`, `phase` (`commentary` | `final_answer`).
  - `command_execution`: `command` (as `/bin/zsh -lc '<script>'`), `aggregated_output`, `exit_code`, `status` (`in_progress` | `completed`).
- `turn.completed` with `usage`: `input_tokens`, `cached_input_tokens`, `cache_write_input_tokens`, `output_tokens`, `reasoning_output_tokens`.
- `error` (`message`) and `turn.failed` were seen on a rejected model (see below). `item.completed` items of type `error` can be warnings (for example managed-policy notices) and are not treated as failures.
- `tests/fake_codex` emits these shapes.

## Approvals in headless exec
- stderr warns that the thread "is configured to ask a human for approval" and that `codex exec` "immediately rejects approval requests".
- In one probe, a `touch` the model attempted did not appear as a `command_execution` event at all (the model reported the error in its message). So the audit lists only the commands the event stream reports.

## Model availability depends on the login
- On 2026-12-14 `gpt-6.3-astra` was rejected with exactly
  `The 'gpt-6.3-astra' model is not supported when using Codex with a ChatGPT account.`
  whenever the Codex login was an enterprise-managed account (the tell is an "enterprise-managed requirements Baseline" warning), and answered OK on a personal login.
- The Codex desktop app and the CLI share `~/.codex`, so signing the desktop app into a different account switches the CLI login too.
- That message is what the exit-7 matcher matches; the exit-7 stderr message says to check which account Codex is signed in to.

## Cost and timing
- A one-line prompt still used about 16-73k input tokens of Codex system overhead.
- End-to-end claims-mode run through the script (fixture repo, `gpt-6.2-astra`, effort low): exit 0, 18 s, 3 shell commands audited, `outside_paths` empty.
