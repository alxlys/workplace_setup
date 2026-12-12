#!/usr/bin/env bash
# Tests for late-ticket behaviour (jt, tasks, prompt hook). Usage: bash tests/test-workitem.sh
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/wi-test.XXXXXX")"
mkdir "$T/pt"; ln -s "$T/pt" "$T/pl" 2>/dev/null; if [ -L "$T/pl" ]; then SYM=1; else SYM=0; echo "NOTE: symlinks unavailable here; alias checks skipped"; fi; rm -rf "$T/pl" "$T/pt"
trap '[ -n "${KEEP:-}" ] || rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME" "$T/bin"
export XDG_STATE_HOME="$HOME/.local/state" WORKENV_CONFIG="$HOME/none.env"
export WORKITEM_TASKS_ROOT="$HOME/Documents/tasks" WORKITEM_BUGS_ROOT="$HOME/Documents/bugs"
export TICKET_PREFIX=ABC
unset WORKITEM_DIR
export CMUX_LOG="$T/cmux.log"
cat >"$T/bin/cmux" <<'EOF'
#!/bin/sh
echo "$*" >>"$CMUX_LOG"
EOF
chmod +x "$T/bin/cmux"
export PATH="$T/bin:$PATH"
JT="$ROOT/bin/jt"; TASKS="$ROOT/bin/tasks"
. "$ROOT/lib/workitem.sh"

fails=0
ok()   { echo "PASS: $1"; }
bad()  { echo "FAIL: $1"; fails=$((fails + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
newws() { export CMUX_WORKSPACE_ID="ws-$1"; : >"$CMUX_LOG"; }

# 1. jt new -> jt ABC-123 keeps folder, tags manifest, aliases, renames card
newws 1
slug_dir="$("$JT" new fix login crash | tail -n1)"
out="$("$JT" ABC-123 2>/dev/null | tail -n1)"
check "1 folder unchanged" '[ "$out" = "$slug_dir" ] && [ -d "$slug_dir" ]'
check "1 manifest ticket" 'grep -q "^ticket: ABC-123$" "$slug_dir/manifest.md"'
[ "$SYM" = 1 ] && check "1 alias symlink" '[ -L "$WORKITEM_BUGS_ROOT/ABC-123" ] && [ "$(cd -P "$WORKITEM_BUGS_ROOT/ABC-123" && pwd)" = "$(cd -P "$slug_dir" && pwd)" ]'
check "1 card renamed" 'grep -q "ABC-123 fix login crash" "$CMUX_LOG"'
check "1 no second folder" '[ "$(ls "$WORKITEM_TASKS_ROOT" | wc -l | tr -d " ")" = 1 ]'
check "1 binding kept" '[ "$(head -n1 "$XDG_STATE_HOME/workenv/workspaces/ws-1")" = "$slug_dir" ]'

# 2. non-prefixed id alias lands under tasks/, prefixed under bugs/ (covered above)
newws 2
d2="$("$JT" new other work | tail -n1)"
"$JT" XYZ-9 "Custom title" >/dev/null 2>&1
[ "$SYM" = 1 ] && check "2 task alias under tasks/" '[ -L "$WORKITEM_TASKS_ROOT/XYZ-9" ]'
check "2 explicit title used" 'grep -q "XYZ-9 Custom title" "$CMUX_LOG"'

# 3. alias path already a real dir: warn, no clobber, binding unchanged
newws 3
d3="$("$JT" new third thing | tail -n1)"
mkdir -p "$WORKITEM_BUGS_ROOT/ABC-777"; echo keep >"$WORKITEM_BUGS_ROOT/ABC-777/f"
err="$("$JT" ABC-777 2>&1 >/dev/null)"
check "3 warning printed" 'printf "%s" "$err" | grep -q "already exists"'
check "3 no clobber" '[ ! -L "$WORKITEM_BUGS_ROOT/ABC-777" ] && [ -f "$WORKITEM_BUGS_ROOT/ABC-777/f" ]'
check "3 binding unchanged" '[ "$(head -n1 "$XDG_STATE_HOME/workenv/workspaces/ws-3")" = "$d3" ]'

# 4. prompt hook: unbound workspace, no ticket -> folder created and bound
if command -v jq >/dev/null 2>&1; then
  newws 4
  printf '{"session_id":"s1","cwd":"%s","prompt":"investigate the thing"}' "$T" | "$ROOT/hooks/prompt-submit.sh" --agent codex >/dev/null
  sf="$XDG_STATE_HOME/workenv/workspaces/ws-4"
  check "4 hook binds slug folder" '[ -f "$sf" ] && [ -d "$(head -n1 "$sf")" ]'
  # D: later ticket tags once; a second ticket does not re-tag
  printf '{"session_id":"s1","cwd":"%s","prompt":"see ABC-500 for context"}' "$T" | "$ROOT/hooks/prompt-submit.sh" --agent claude >/dev/null
  check "4 bare mention does not tag" '! grep -q "^ticket:" "$(head -n1 "$sf")/manifest.md"'
  printf '{"session_id":"s1","cwd":"%s","prompt":"jt ABC-500"}' "$T" | "$ROOT/hooks/prompt-submit.sh" --agent claude >/dev/null
  check "4 marker tags" 'grep -q "^ticket: ABC-500$" "$(head -n1 "$sf")/manifest.md"'
  printf '{"session_id":"s1","cwd":"%s","prompt":"bug: ABC-501"}' "$T" | "$ROOT/hooks/prompt-submit.sh" --agent claude >/dev/null
  check "4 marker retags" 'grep -q "^ticket: ABC-501$" "$(head -n1 "$sf")/manifest.md"'
else
  echo "SKIP: 4 prompt hook (jq not installed)"
fi

# 5. tasks <ticket> resolves to the slug folder; listing does not double-list alias
out="$("$TASKS" ABC-123 | head -n1)"
[ "$SYM" = 1 ] && check "5 tasks ABC-123 -> slug folder" '[ "$(cd -P "$out" && pwd)" = "$(cd -P "$slug_dir" && pwd)" ]'
rm -rf "$WORKITEM_BUGS_ROOT/ABC-123"
out="$("$TASKS" ABC-123 | head -n1)"
check "5 manifest fallback without alias" '[ "$out" = "$slug_dir" ]'
[ "$SYM" = 1 ] && check "5 listing shows ticket" '"$TASKS" | grep -q "\[ABC-123\]"'


# 6. two workspaces auto-creating through the same path get different folders
newws 6a
d6a="$("$JT" new "$(workitem_auto_title)" | tail -n1)"
newws 6b
d6b="$("$JT" new "$(workitem_auto_title)" | tail -n1)"
check "6 distinct auto folders" '[ -n "$d6a" ] && [ -n "$d6b" ] && [ "$d6a" != "$d6b" ]'
# same words from two workspaces: jt new itself must not share
newws 6c; d6c="$("$JT" new same words | tail -n1)"
newws 6d; d6d="$("$JT" new same words | tail -n1)"
check "6 jt new never shares a folder" '[ "$d6c" != "$d6d" ] && [ -d "$d6d" ]'
newws 6c; d6c2="$("$JT" new same words | tail -n1)"
check "6 jt new idempotent in same workspace" '[ "$d6c" = "$d6c2" ]'

# 7. workspace bound to a ticket folder keeps it when a different ticket arrives
newws 7
d7="$("$JT" ABC-1 first | tail -n1)"
out7="$("$JT" ABC-2 2>/dev/null | tail -n1)"
check "7 binding kept" '[ "$out7" = "$d7" ] && [ "$(head -n1 "$XDG_STATE_HOME/workenv/workspaces/ws-7")" = "$d7" ]'
check "7 manifest updated with note" 'grep -q "^ticket: ABC-2$" "$d7/manifest.md" && grep -q "ticket changed ABC-1 -> ABC-2" "$d7/manifest.md"'
check "7 no ABC-2 folder" '[ "$SYM" = 0 ] || [ "$(workitem_realpath "$WORKITEM_BUGS_ROOT/ABC-2")" = "$(workitem_realpath "$d7")" ]'
check "7 card renamed" 'grep -q "ABC-2 first" "$CMUX_LOG"'

# 8. lock: second taker fails while held, succeeds after release; atomic bind leaves no temp files
sfl="$T/lockbase"
workitem_lock "$sfl"
if [ "$(date +%s)" ]; then ( workitem_lock "$sfl" ) && bad "8 lock excludes" || ok "8 lock excludes"; fi
workitem_unlock "$sfl"
check "8 lock reusable after unlock" 'workitem_lock "$sfl" && workitem_unlock "$sfl"'
newws 8; workitem_bind "$d7"
check "8 atomic bind, no temp" '[ -z "$(ls "$XDG_STATE_HOME/workenv/workspaces" | grep tmp)" ]'

# 9. hung cmux cannot stall jt (stub sleeps 30s)
printf '#!/bin/sh\nsleep 30\n' >"$T/bin/cmux"
newws 9; s0=$(date +%s)
"$JT" new hang test >/dev/null 2>&1
check "9 hung cmux bounded" '[ $(( $(date +%s) - s0 )) -lt 25 ]'
cat >"$T/bin/cmux" <<'EOS'
#!/bin/sh
echo "$*" >>"$CMUX_LOG"
EOS

# 10. marker matcher (no jq needed)
mk() { workitem_marker_ticket "$1" 2>/dev/null || true; }
check "10 jt ABC-123"          '[ "$(mk "jt ABC-123")" = ABC-123 ]'
check "10 task ABC-123"        '[ "$(mk "task ABC-123")" = ABC-123 ]'
check "10 Bug: abc-123 (lowercase key)" '[ "$(mk "Bug: abc-123")" = ABC-123 ]'
check "10 leading whitespace"  '[ "$(mk "   JT ABC-5 more")" = ABC-5 ]'
check "10 marker on line 2"    '[ "$(mk "$(printf "hello\ntask ABC-1\n")")" = ABC-1 ]'
check "10 first marker wins"   '[ "$(mk "$(printf "jt ABC-1\njt ABC-2\n")")" = ABC-1 ]'
check "10 no: check bug mid-line" '[ -z "$(mk "check bug ABC-1 for context")" ]'
check "10 no: bare mention"    '[ -z "$(mk "see ABC-1")" ]'
check "10 no: UTF-8 look-alike" '[ -z "$(mk "task UTF-8")" ]'
check "10 no: SHA-256 look-alike" '[ -z "$(mk "jt SHA-256")" ]'
check "10 UTF-8 line skipped, next marker used" '[ "$(mk "$(printf "jt UTF-8\njt ABC-9\n")")" = ABC-9 ]'
check "10 no: key glued to text" '[ -z "$(mk "jt ABC-12x")" ] || [ "$(mk "jt ABC-12x")" != ABC-12 ]'

# 11. jt untag
newws 11
d11="$("$JT" new untag demo | tail -n1)"
"$JT" ABC-300 >/dev/null 2>&1
: >"$CMUX_LOG"
"$JT" untag >/dev/null 2>&1
check "11 ticket line removed" '! grep -q "^ticket:" "$d11/manifest.md" && grep -q "ticket removed (was ABC-300)" "$d11/manifest.md"'
check "11 folder and binding kept" '[ -d "$d11" ] && [ "$(head -n1 "$XDG_STATE_HOME/workenv/workspaces/ws-11")" = "$d11" ]'
check "11 card reset to title" 'grep -q "^rename-workspace untag demo$" "$CMUX_LOG"'
check "11 alias gone (symlink only)" '[ "$SYM" = 0 ] || [ ! -e "$WORKITEM_BUGS_ROOT/ABC-300" ]'
check "11 real dir alias not removed" 'mkdir -p "$WORKITEM_BUGS_ROOT/ABC-301" && "$JT" ABC-301 >/dev/null 2>&1; "$JT" untag >/dev/null 2>&1; [ -d "$WORKITEM_BUGS_ROOT/ABC-301" ]'
# 12. bound workspace never gets a new folder or rebind from jt <slug> / jt new
newws 12
d12="$("$JT" new first topic | tail -n1)"
n12="$(ls "$WORKITEM_TASKS_ROOT" | wc -l | tr -d " ")"
: >"$CMUX_LOG"
o12="$("$JT" new other words 2>/dev/null | tail -n1)"
check "12 new keeps folder, no rebind" '[ "$o12" = "$d12" ] && [ "$(head -n1 "$XDG_STATE_HOME/workenv/workspaces/ws-12")" = "$d12" ]'
check "12 new made no folder" '[ "$(ls "$WORKITEM_TASKS_ROOT" | wc -l | tr -d " ")" = "$n12" ]'
check "12 new renames card, no status" 'grep -q "^rename-workspace other words$" "$CMUX_LOG" && ! grep -q set-status "$CMUX_LOG"'
check "12 new notes folder on stderr" '"$JT" new more words 2>&1 >/dev/null | grep -q "keeps $d12"'
: >"$CMUX_LOG"
o12="$("$JT" my-slug Some title 2>/dev/null | tail -n1)"
check "12 slug keeps folder, no rebind" '[ "$o12" = "$d12" ] && [ "$(head -n1 "$XDG_STATE_HOME/workenv/workspaces/ws-12")" = "$d12" ] && [ "$(ls "$WORKITEM_TASKS_ROOT" | wc -l | tr -d " ")" = "$n12" ]'
check "12 slug card renamed" 'grep -q "^rename-workspace my-slug Some title$" "$CMUX_LOG" && ! grep -q set-status "$CMUX_LOG"'
"$JT" ABC-400 >/dev/null 2>&1; : >"$CMUX_LOG"
"$JT" new newer words >/dev/null 2>&1
check "12 tagged folder: card gets ticket" 'grep -q "^rename-workspace ABC-400 newer words$" "$CMUX_LOG" && grep -q "^ticket: ABC-400$" "$d12/manifest.md" && ! grep -q set-status "$CMUX_LOG"'

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
