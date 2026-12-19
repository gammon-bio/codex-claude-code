#!/bin/bash
# install.sh [--dest DIR] [--force] -- install the codex-review skill and astra-reviewer agent.
set -euo pipefail
DEST="$HOME/.claude"; FORCE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dest) [ $# -ge 2 ] || { echo "--dest needs a value" >&2; exit 2; }; DEST="$2"; shift 2 ;;
    --force) FORCE=1; shift ;;
    -h|--help) echo "Usage: install.sh [--dest DIR] [--force]"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_T="$DEST/skills/codex-review"; AGENT_T="$DEST/agents/astra-reviewer.md"
if [ "$FORCE" -eq 0 ]; then
  for t in "$SKILL_T" "$AGENT_T"; do
    # -L catches a dangling symlink, which -e alone misses
    if [ -e "$t" ] || [ -L "$t" ]; then
      echo "install.sh: $t already exists; re-run with --force to overwrite" >&2; exit 1
    fi
  done
else
  for t in "$SKILL_T" "$AGENT_T"; do
    if [ -L "$t" ]; then rm -f "$t"; fi   # replace a symlink itself, never write through it
  done
fi
mkdir -p "$SKILL_T" "$DEST/agents"
cp -R "$HERE/skill/codex-review/." "$SKILL_T/"
rm -rf "$SKILL_T/scripts/__pycache__"
cp "$HERE/agents/astra-reviewer.md" "$AGENT_T"
chmod +x "$SKILL_T/scripts/codex_review.py"
echo "wrote $SKILL_T"
echo "wrote $AGENT_T"
