#!/bin/bash
# Acceptance tests for codex-reviewer. Uses tests/fake_codex; no network, nothing written to ~/.claude.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/skill/codex-review/scripts/codex_review.py"
T="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/cr-tests.XXXXXX")" && pwd -P)"
cleanup() { pkill -f "$T/" >/dev/null 2>&1; rm -rf "$T"; }
trap cleanup EXIT
export TMPDIR="$T/tmp"; mkdir -p "$TMPDIR"
# never read the real ~/.config: refused roots come only from what each test sets
export CODEX_REVIEW_CONFIG_DIR="$T/config"; mkdir -p "$CODEX_REVIEW_CONFIG_DIR"
unset CODEX_REVIEW_REFUSED_ROOTS XDG_CONFIG_HOME
PASS=0; FAIL=0
export FAKE_CODEX_LOG="$T/calls.log" FAKE_CODEX_STDIN="$T/stdin.txt"
export CODEX_BIN="$ROOT/tests/fake_codex"
unset CODEX_REVIEW_MODEL CODEX_REVIEW_EFFORT CODEX_REVIEW_TIMEOUT CODEX_REVIEW_MAX_BYTES \
      CODEX_REVIEW_MAX_FILE_BYTES CODEX_REVIEW_MAX_SNAPSHOT_BYTES

ok()   { echo "PASS $1: $2"; PASS=$((PASS+1)); }
bad()  { echo "FAIL $1: $2"; FAIL=$((FAIL+1)); }
check() { if eval "$3"; then ok "$1" "$2"; else bad "$1" "$2"; echo "  stderr: $(tail -n 5 "$T/stderr" 2>/dev/null)"; fi; }
J() { /usr/bin/python3 -I -c "import json,sys; m=json.load(open(sys.argv[1])); print($2)" "$1"; }

mkrepo() {  # dir
  mkdir -p "$1"; cd "$1" || exit 1
  git init -q; git config user.email t@example.com; git config user.name t
  printf 'x = 1\n' > a.py; echo "KEY=old" > .env; echo "pem-old" > x.pem
  git add -A; git commit -q -m init
}
mkrepo "$T/repo"
cd "$T/repo" || exit 1
# tracked files for the snapshot tests
mkdir -p private results
printf 'def f():\n    return 1\n' > lib.py
printf 'PRIVATEMARKER\n' > private/notes.md
printf 'docx-ish text\n' > paper.docx
printf 'abc\000def\n' > bin.dat
/usr/bin/python3 -I -c 'print("y" * 5000)' > big.txt
ln -s a.py link.py
mkdir -p src docs
printf 'def m():\n    return 0\n' > src/m.py; printf 'GEN = 1\n' > src/gen.py; printf 'PEMINSRC\n' > src/s.pem
printf 'private\n# comment\n' > .codexreviewignore
git add -A; git commit -q -m snapshot-fixtures
# working-tree changes for diff mode
printf 'x = 2\n' > a.py; echo "KEY=SUPERSECRETVALUE" > .env; echo "PEMSECRETVALUE" > x.pem
printf 'UNTRACKEDMARKER\n' > untracked.txt
printf 'gene\tlfc\nA\t2.1\n' > results/de.tsv
printf 'def m():\n    return 42\n' > src/m.py
printf '# Spec\nAll paths relative.\n' > docs/spec.md
cd "$ROOT" || exit 1

run() { # out-dir args... ; sets RC
  local o="$1"; shift
  : > "$FAKE_CODEX_LOG"; rm -f "$FAKE_CODEX_STDIN"
  /usr/bin/python3 "$SCRIPT" --repo "$T/repo" --out "$o" "$@" >"$T/stdout" 2>"$T/stderr"; RC=$?
}
reviewline() { grep -F '[exec]' "$FAKE_CODEX_LOG" | head -n1; }

# 1
run "$T/o1" --mode diff --dry-run --files a.py
check 1 "diff --dry-run writes payload, stub never called" \
  '[ $RC -eq 0 ] && [ -s "$T/o1/payload.md" ] && [ ! -s "$FAKE_CODEX_LOG" ] && [ "$(tail -n1 "$T/stdout")" = "$T/o1" ]'
# 2
run "$T/o2" --mode diff --files a.py
check 2 "diff happy path: exit 0, review.md = stub text, last line its path, stdin == payload" \
  '[ $RC -eq 0 ] && grep -q "FAKE REVIEW" "$T/o2/review.md" && [ "$(tail -n1 "$T/stdout")" = "$T/o2/review.md" ] \
   && cmp -s "$FAKE_CODEX_STDIN" "$T/o2/payload.md" && grep -q "^done 0$" "$T/o2/status"'
# 3
L="$(reviewline)"
CWD3="$(echo "$L" | sed -n 's/^cwd=\([^ ]*\) .*/\1/p')"
check 3 "diff cwd empty, not repo; argv has model/effort/read-only/ephemeral/json; no forbidden flags" \
  '[ -n "$L" ] && [ "$CWD3" != "$T/repo" ] && case "$CWD3" in "$T/repo"/*) false;; *) true;; esac \
   && echo "$L" | grep -q "entries=0 " \
   && echo "$L" | grep -qF "[-m] [gpt-6.3-astra]" && echo "$L" | grep -qF "[-c] [model_reasoning_effort=\"high\"]" \
   && echo "$L" | grep -qF "[-s] [read-only]" && echo "$L" | grep -qF "[--ephemeral]" && echo "$L" | grep -qF "[--json]" \
   && ! grep -qE "dangerously|\[--trust\]|\[--add-dir\]|workspace-write|danger-full-access" "$FAKE_CODEX_LOG" \
   && [ ! -d "$CWD3" ]'
# 4
CODEX_BIN=/nonexistent/codex run "$T/o4" --mode diff --files a.py
check 4 "CODEX_BIN missing -> 4" '[ $RC -eq 4 ]'
# 5
FAKE_CODEX_EXIT=1 run "$T/o5" --mode diff --files a.py
check 5 "stub exit 1 -> 5, mentions codex login" '[ $RC -eq 5 ] && grep -q "codex login" "$T/stderr" && grep -q "401" "$T/stderr"'
# 6
FAKE_CODEX_MODEL_ERROR=1 run "$T/o6" --mode diff --files a.py
check 6 "model-not-supported -> 7" '[ $RC -eq 7 ] && grep -q -- "--model" "$T/stderr"'
# 7
S0=$(date +%s)
FAKE_CODEX_SLEEP=37 FAKE_CODEX_PIDFILE="$T/stub.pid" run "$T/o7" --mode diff --files a.py --timeout 2
S1=$(date +%s)
sleep 1
SPID="$(cat "$T/stub.pid" 2>/dev/null)"
check 7 "timeout -> 6 within ~6 s, no stub or child left" \
  '[ $RC -eq 6 ] && [ $((S1-S0)) -le 6 ] && [ -n "$SPID" ] && ! kill -0 "$SPID" 2>/dev/null && ! pgrep -f "sleep 37" >/dev/null'
# 8
run "$T/o8" --mode diff --dry-run --files .env x.pem a.py
check 8 "secrets absent from payload, listed in skipped.txt" \
  '! grep -q "SUPERSECRETVALUE\|PEMSECRETVALUE" "$T/o8/payload.md" && grep -q "^\.env	.*secret" "$T/o8/skipped.txt" \
   && grep -q "^x\.pem	.*secret" "$T/o8/skipped.txt" && grep -q "x = 2" "$T/o8/payload.md" \
   && [ "$(grep -c "^\.env	" "$T/o8/skipped.txt")" -eq 2 ]'
# 9
run "$T/o9a" --mode diff --files a.py --max-bytes 100
R9A=$RC
mkdir -p "$T/clean"; ( cd "$T/clean" && git init -q && git config user.email t@e && git config user.name t \
  && echo hi > h.txt && git add -A && git commit -q -m i )
: > "$FAKE_CODEX_LOG"
/usr/bin/python3 "$SCRIPT" --repo "$T/clean" --mode diff --out "$T/o9b" >/dev/null 2>"$T/stderr"; R9B=$?
check 9 "oversize payload -> 3; clean repo diff no files -> 3" '[ $R9A -eq 3 ] && [ $R9B -eq 3 ] && [ ! -s "$FAKE_CODEX_LOG" ]'
# 10
run "$T/o10" --mode arch --max-file-bytes 1000
L="$(reviewline)"
CWD10="$(echo "$L" | sed -n 's/^cwd=\([^ ]*\) .*/\1/p')"
K="$T/o10k"
run "$K" --mode arch --max-file-bytes 1000 --keep-snapshot
MF="$(cut -f1 "$K/manifest.txt" | tr '\n' ' ')"
SNAPF="$(cd "$K/snapshot" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ')"
MSZ="$(/usr/bin/python3 -I -c '
import os,sys
k=sys.argv[1]; bad=0
for line in open(os.path.join(k,"manifest.txt")):
    p,s=line.rstrip("\n").split("\t")
    if os.path.getsize(os.path.join(k,"snapshot",p))!=int(s): bad+=1
print(bad)' "$K")"
SK="$K/skipped.txt"
check 10 "arch: cwd=OUT/snapshot, tracked files in, guarded files out with reasons, manifest==snapshot, removed unless kept" \
  '[ "$CWD10" = "$T/o10/snapshot" ] && [ ! -e "$T/o10/snapshot" ] && [ -d "$K/snapshot" ] \
   && [ -f "$K/snapshot/a.py" ] && [ -f "$K/snapshot/lib.py" ] && grep -q "x = 2" "$K/snapshot/a.py" \
   && [ ! -e "$K/snapshot/.env" ] && [ ! -e "$K/snapshot/x.pem" ] && [ ! -e "$K/snapshot/bin.dat" ] && [ ! -e "$K/snapshot/big.txt" ] \
   && [ ! -e "$K/snapshot/link.py" ] && [ ! -e "$K/snapshot/untracked.txt" ] && [ ! -e "$K/snapshot/private/notes.md" ] \
   && [ ! -e "$K/snapshot/paper.docx" ] && [ ! -e "$K/snapshot/.git" ] \
   && grep -q "^\.env	secret" "$SK" && grep -q "^bin\.dat	binary" "$SK" && grep -q "^big\.txt	over max-file-bytes" "$SK" \
   && grep -q "^link\.py	symlink" "$SK" && grep -q "^private/notes\.md	ignored" "$SK" && grep -q "^paper\.docx	manuscript" "$SK" \
   && ! grep -q "untracked" "$SK" && [ "$MF" = "$SNAPF" ] && [ "$MSZ" = 0 ]'
# 11
run "$T/o11" --mode arch --dry-run --include results/de.tsv
R11A=$RC; G11="$(grep -c "^results/de\.tsv	" "$T/o11/manifest.txt")"
run "$T/o11b" --mode arch --dry-run --include ../x
check 11 "--include adds an untracked file; --include ../x -> 2" \
  '[ $R11A -eq 0 ] && [ "$G11" = 1 ] && [ -f "$T/o11/snapshot/results/de.tsv" ] && [ $RC -eq 2 ]'
# 12
run "$T/o12a" --mode claims --dry-run
R12A=$RC
run "$T/o12b" --mode claims --dry-run --claim "Gene A is up 4-fold in tumor (padj 0.01)"
check 12 "claims without claims -> 2; --claim text in payload" \
  '[ $R12A -eq 2 ] && [ $RC -eq 0 ] && grep -q "Gene A is up 4-fold in tumor" "$T/o12b/payload.md" && grep -q "Claim 1:" "$T/o12b/payload.md"'
# 13
run "$T/o13" --mode arch --max-snapshot-bytes 10
check 13 "snapshot over max-snapshot-bytes -> 3" '[ $RC -eq 3 ] && [ ! -s "$FAKE_CODEX_LOG" ] && grep -q "max-snapshot-bytes" "$T/stderr"'
# 14
: > "$FAKE_CODEX_LOG"
CODEX_REVIEW_REFUSED_ROOTS="/Volumes/SharedLab" /usr/bin/python3 "$SCRIPT" --repo "/Volumes/SharedLab/some project" --mode diff --out "$T/o14" >/dev/null 2>"$T/stderr"; R14A=$?
grep -q "refused root /Volumes/SharedLab" "$T/stderr"; G14A=$?
CODEX_REVIEW_REFUSED_ROOTS="/Volumes/SharedLab" run "$T/o14b" --mode arch --dry-run --include "/Volumes/SharedLab/x.tsv"
R14B=$RC
printf '# refused roots\n/Volumes/OtherShare\n' > "$CODEX_REVIEW_CONFIG_DIR/refused_roots"
run "$T/o14c" --mode arch --dry-run --only "/Volumes/OtherShare/data"
R14C=$RC; grep -q "refused root /Volumes/OtherShare" "$T/stderr"; G14C=$?
rm -f "$CODEX_REVIEW_CONFIG_DIR/refused_roots"
run "$T/o14d" --mode arch --dry-run --include "/Volumes/SharedLab/x.tsv"
R14D=$RC; grep -q "refused root" "$T/stderr"; G14D=$?; grep -q "inside the repo" "$T/stderr"; G14D2=$?
CODEX_REVIEW_REFUSED_ROOTS="$T/repo" run "$T/o14e" --mode diff --dry-run --files a.py
R14E=$RC
run "$T/o14f" --mode diff --dry-run --files a.py
RR="$(J "$T/o14f/meta.json" 'len(m["refused_roots"])')"
check 14 "refused roots from env and config file -> 2 naming the root; with neither, no refusal for that reason" \
  '[ $R14A -eq 2 ] && [ $G14A -eq 0 ] && [ ! -e "$T/o14" ] && [ $R14B -eq 2 ] && [ $R14C -eq 2 ] && [ $G14C -eq 0 ] \
   && [ $R14D -eq 2 ] && [ $G14D -ne 0 ] && [ $G14D2 -eq 0 ] && [ $R14E -eq 2 ] && [ "$RR" = 0 ]'
# 15
FAKE_CODEX_COMMAND="/bin/zsh -lc 'cat /etc/hosts && head -n 2 lib.py'" run "$T/o15" --mode arch
OP="$(J "$T/o15/meta.json" '"|".join(m["outside_paths"])')"
NC="$(J "$T/o15/meta.json" 'len(m["commands"])')"
US="$(J "$T/o15/meta.json" 'm["usage"]["output_tokens"]')"
OK2="$(J "$T/o2/meta.json" 'len(m["outside_paths"])')"
check 15 "audit: /etc/hosts in outside_paths, command + usage recorded, clean run lists none" \
  '[ $RC -eq 0 ] && [ "$OP" = "/etc/hosts" ] && [ "$NC" = 1 ] && [ "$US" = 149 ] && [ "$OK2" = 0 ] && grep -q "AUDIT" "$T/stderr"'
# 16
run "$T/o16" --mode diff --files a.py --detach
R16A=$RC; D16="$(tail -n1 "$T/stdout")"
/usr/bin/python3 "$SCRIPT" --wait "$T/o16" --max-wait 30 >"$T/stdout" 2>"$T/stderr"; R16B=$?
W16="$(tail -n1 "$T/stdout")"
FAKE_CODEX_SLEEP=30 run "$T/o16s" --mode diff --files a.py --detach --timeout 4
R16C=$RC
/usr/bin/python3 "$SCRIPT" --wait "$T/o16s" --max-wait 1 >/dev/null 2>"$T/stderr"; R16D=$?
/usr/bin/python3 "$SCRIPT" --wait "$T/o16s" --max-wait 30 >/dev/null 2>&1; R16E=$?
check 16 "--detach + --wait -> review path, exit 0; sleeping run with --max-wait 1 -> 8 (then 6 on timeout)" \
  '[ $R16A -eq 0 ] && [ "$D16" = "$T/o16" ] && [ $R16B -eq 0 ] && [ "$W16" = "$T/o16/review.md" ] \
   && grep -q "FAKE REVIEW" "$W16" && [ $R16C -eq 0 ] && [ $R16D -eq 8 ] && [ $R16E -eq 6 ]'
# 17
mkdir -p "$T/o17"; echo keep > "$T/o17/old.txt"
run "$T/o17" --mode diff --files a.py
check 17 "existing non-empty --out -> 2, untouched" '[ $RC -eq 2 ] && [ "$(ls "$T/o17")" = "old.txt" ]'
# 18
"$ROOT/install.sh" --dest "$T/dest" >/dev/null 2>&1; R1=$?
"$ROOT/install.sh" --dest "$T/dest" >/dev/null 2>&1; R2=$?
mkdir -p "$T/dest2/agents"; ln -s "$T/nowhere" "$T/dest2/agents/astra-reviewer.md"
"$ROOT/install.sh" --dest "$T/dest2" >/dev/null 2>&1; R3=$?
check 18 "install works; second run refuses; dangling symlink target refused" \
  '[ $R1 -eq 0 ] && [ -x "$T/dest/skills/codex-review/scripts/codex_review.py" ] && [ -f "$T/dest/skills/codex-review/prompts/claims_prompt.md" ] \
   && [ -f "$T/dest/agents/astra-reviewer.md" ] && [ $R2 -ne 0 ] && [ $R3 -ne 0 ]'

# 19
run "$T/o19" --mode arch --dry-run --only src
NTR="$(git -C "$T/repo" ls-files | wc -l | tr -d ' ')"; NSRC="$(git -C "$T/repo" ls-files src | wc -l | tr -d ' ')"
MF19="$(cut -f1 "$T/o19/manifest.txt" | tr '\n' ' ')"
OX19="$(J "$T/o19/meta.json" 'm["only_excluded_count"]')"; ON19="$(J "$T/o19/meta.json" '"|".join(m["only"])')"
check 19 "--only dir limits snapshot + manifest; one summary line, count in meta" \
  '[ $RC -eq 0 ] && [ "$MF19" = "src/gen.py src/m.py " ] && [ ! -e "$T/o19/snapshot/a.py" ] && [ -f "$T/o19/snapshot/src/m.py" ] \
   && [ "$OX19" = "$((NTR - NSRC))" ] && [ "$ON19" = "src" ] && grep -q "excluded by --only: $((NTR - NSRC)) tracked files" "$T/o19/skipped.txt" \
   && ! grep -q "^a\.py	" "$T/o19/skipped.txt" && grep -q "only_excluded=" "$T/stderr"'
# 20
check 20 "--only with a guarded file inside still skips it" \
  '[ ! -e "$T/o19/snapshot/src/s.pem" ] && grep -q "^src/s\.pem	secret" "$T/o19/skipped.txt"'
# 21
run "$T/o21" --mode arch --dry-run --only nosuchdir
R21A=$RC; grep -q "nosuchdir" "$T/stderr"; G21=$?
run "$T/o21b" --mode diff --dry-run --only nosuchdir
check 21 "--only nonexistent -> 2 naming it (arch and diff)" '[ $R21A -eq 2 ] && [ $G21 -eq 0 ] && [ $RC -eq 2 ] && grep -q nosuchdir "$T/stderr"'
# 22
run "$T/o22" --mode arch --dry-run --only ../x
check 22 "--only ../x -> 2" '[ $RC -eq 2 ] && grep -q "inside the repo" "$T/stderr"'
# 23
run "$T/o23" --mode arch --dry-run --only src/m.py --include results/de.tsv
MF23="$(cut -f1 "$T/o23/manifest.txt" | tr '\n' ' ')"
check 23 "--only + --include" '[ $RC -eq 0 ] && [ "$MF23" = "results/de.tsv src/m.py " ]'
# 24
run "$T/o24" --mode arch --dry-run --exclude lib.py "src/gen*"
R24A=$RC
run "$T/o24b" --mode diff --dry-run --exclude a.py --files lib.py src/gen.py --exclude "src/gen*"
R24B=$RC
run "$T/o24c" --mode diff --dry-run --only src
check 24 "--exclude in snapshot, diff and --files; --only restricts the diff" \
  '[ $R24A -eq 0 ] && [ ! -e "$T/o24/snapshot/lib.py" ] && [ ! -e "$T/o24/snapshot/src/gen.py" ] && [ -f "$T/o24/snapshot/src/m.py" ] \
   && grep -q "^lib\.py	--exclude$" "$T/o24/skipped.txt" && grep -q "^src/gen\.py	--exclude$" "$T/o24/skipped.txt" \
   && [ $R24B -eq 0 ] && ! grep -q "x = 2" "$T/o24b/payload.md" && grep -q "^a\.py	--exclude (diff)" "$T/o24b/skipped.txt" \
   && grep -q "File: lib.py" "$T/o24b/payload.md" && ! grep -q "GEN = 1" "$T/o24b/payload.md" && grep -q "^src/gen\.py	--exclude (--files)" "$T/o24b/skipped.txt" \
   && [ $RC -eq 0 ] && grep -q "return 42" "$T/o24c/payload.md" && ! grep -q "x = 2" "$T/o24c/payload.md" \
   && [ "$(J "$T/o24c/meta.json" "m[\"only_excluded_diff_count\"]")" -ge 1 ]'
# 25
printf 'Claim: A is up.\n' > "$T/claims_outside.md"
run "$T/o25" --mode claims --dry-run --spec "$T/repo/docs/spec.md" --claims "$T/claims_outside.md" --files "$T/repo/lib.py" "$T/claims_outside.md"
R25A=$RC
run "$T/o25b" --mode diff --dry-run --spec "$T/repo/docs/spec.md" --files "$T/repo/lib.py"
check 25 "payload has no absolute repo/out/home path from script-generated text; names are relative/basename" \
  '[ $R25A -eq 0 ] && [ $RC -eq 0 ] && ! grep -qF "$T" "$T/o25/payload.md" "$T/o25b/payload.md" \
   && ! grep -qF "$HOME" "$T/o25/payload.md" "$T/o25b/payload.md" \
   && grep -q "## Spec (docs/spec.md)" "$T/o25/payload.md" && grep -q "(from claims_outside.md)" "$T/o25/payload.md" \
   && grep -q "## File: lib.py" "$T/o25/payload.md" && grep -q "## File: claims_outside.md" "$T/o25/payload.md" \
   && [ "$(J "$T/o25/meta.json" "m[\"home_path_hits\"][\"count\"]")" = 0 ]'
# 26
printf '# Spec\nData live in %s/projects/secret-analysis\n' "$HOME" > "$T/spec_home.md"
run "$T/o26" --mode claims --dry-run --claim "x" --spec "$T/spec_home.md"
HC="$(J "$T/o26/meta.json" 'm["home_path_hits"]["count"]')"; HL="$(J "$T/o26/meta.json" '"|".join(m["home_path_hits"]["locations"])')"
check 26 "spec with home path -> home_path_hits in meta, stderr warning + summary on --dry-run, not rewritten" \
  '[ $RC -eq 0 ] && [ "$HC" = 1 ] && [ "$HL" = "spec_home.md:2" ] && grep -q "WARNING: payload contains your home directory" "$T/stderr" \
   && grep -q "dry-run summary: mode=claims .*home_path_hits=1 .*out=$T/o26" "$T/stderr" && grep -qF "$HOME/projects" "$T/o26/payload.md"'

# syntax / lint
if /usr/bin/python3 -m py_compile "$SCRIPT"; then ok py_compile "codex_review.py"; else bad py_compile "codex_review.py"; fi
rm -rf "$ROOT/skill/codex-review/scripts/__pycache__"
for f in "$ROOT/install.sh" "$ROOT/tests/fake_codex" "$ROOT/tests/run_tests.sh"; do
  if /bin/bash -n "$f"; then ok bash-n "$(basename "$f")"; else bad bash-n "$(basename "$f")"; fi
done
if command -v shellcheck >/dev/null 2>&1; then
  if shellcheck "$ROOT/install.sh" "$ROOT/tests/fake_codex" "$ROOT/tests/run_tests.sh"; then ok shellcheck "clean"; else bad shellcheck "findings"; fi
else echo "SKIP shellcheck: not installed"; fi
EM="$(/usr/bin/python3 -I -c '
import os,sys
hits=[]
for dp,dns,fns in os.walk(sys.argv[1]):
    dns[:]=[d for d in dns if d!=".git"]
    for f in fns:
        p=os.path.join(dp,f)
        try:
            if "\u2014".encode() in open(p,"rb").read(): hits.append(p)
        except OSError: pass
print(" ".join(hits))' "$ROOT")"
if [ -z "$EM" ]; then ok ascii "no em-dashes"; else bad ascii "em-dash in: $EM"; fi

echo "passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
