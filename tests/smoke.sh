#!/usr/bin/env bash
# Post-install smoke test. Read-only apart from the interactive-zsh probe, which sources ~/.zshrc (plugins may touch caches). Safe to re-run.
# Usage: tests/smoke.sh [--only MODULE]... [--skip MODULE]... [--live]
# Prints PASS/FAIL/WARN per check and a summary; exits 1 if any FAIL.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODULES="cmux task-workspace shell-agent shell-history"
ONLY=(); SKIP=(); LIVE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --only) [ $# -ge 2 ] || { echo "--only needs a value" >&2; exit 2; }; ONLY+=("$2"); shift ;;
    --skip) [ $# -ge 2 ] || { echo "--skip needs a value" >&2; exit 2; }; SKIP+=("$2"); shift ;;
    --live) LIVE=1 ;;
    -h|--help) echo "Usage: smoke.sh [--only MODULE]... [--skip MODULE]... [--live]  (modules: $MODULES)"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done
for m in ${ONLY[@]+"${ONLY[@]}"} ${SKIP[@]+"${SKIP[@]}"}; do
  case " $MODULES " in *" $m "*) ;; *) echo "unknown module: $m (valid: $MODULES)" >&2; exit 2 ;; esac
done

want() {
  local m="$1" x
  if [ "${#ONLY[@]}" -gt 0 ]; then
    for x in "${ONLY[@]}"; do [ "$x" = "$m" ] && return 0; done
    return 1
  fi
  if [ "${#SKIP[@]}" -gt 0 ]; then
    for x in "${SKIP[@]}"; do [ "$x" = "$m" ] && return 1; done
  fi
  return 0
}

NPASS=0; NFAIL=0; NWARN=0
pass() { NPASS=$((NPASS+1)); printf 'PASS  %s\n' "$*"; }
fail() { NFAIL=$((NFAIL+1)); printf 'FAIL  %s\n' "$*"; }
warn() { NWARN=$((NWARN+1)); printf 'WARN  %s\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }
# tmo SECS CMD...: macOS has no `timeout` by default; use gtimeout, else run unbounded.
tmo() { local s="$1"; shift; if have timeout; then timeout "$s" "$@"; elif have gtimeout; then gtimeout "$s" "$@"; else "$@"; fi; }

# need_cmd CMD LEVEL(fail|warn)
need_cmd() { if have "$1"; then pass "command $1"; else "$2" "command $1 not on PATH"; fi; }

# Paths (same overrides as the installer).
CONFIG="${WORKENV_CONFIG:-$HOME/.config/workenv/config.env}"
ZSHRC="${WORKENV_ZSHRC:-$HOME/.zshrc}"
CODEX_DIR="${CODEX_HOME:-$HOME/.codex}"
BIN="$HOME/.local/bin"

# check_link SRC DEST: DEST links into this repo (or is an identical copy, as on Git Bash for Windows).
check_link() {
  local src="$1" dest="$2" t
  if [ -L "$dest" ]; then
    t="$(readlink "$dest")"
    if [ ! -e "$dest" ]; then fail "$dest is a dangling symlink -> $t"
    elif [ "$t" = "$src" ] || [ "${t#"$ROOT"/}" != "$t" ]; then pass "$dest -> repo"
    else fail "$dest points outside this repo: $t"; fi
  elif [ -f "$dest" ]; then
    if cmp -s "$src" "$dest"; then warn "$dest is an identical copy, not a symlink"
    else fail "$dest exists but is not a link to $src"; fi
  else
    fail "$dest missing"
  fi
}

# count_lines FILE FIXED_STRING -> number of lines containing it
count_lines() { [ -f "$1" ] || { echo 0; return; }; grep -cF -- "$2" "$1" 2>/dev/null || true; }

# one_block FILE MARKER LABEL: marker appears exactly once
one_block() {
  local n; n="$(count_lines "$1" "$2")"; n="${n:-0}"
  if [ "$n" = "1" ]; then pass "$3: block appears once"
  elif [ "$n" = "0" ]; then fail "$3: block missing in $1"
  else fail "$3: block appears $n times in $1"; fi
}

valid_json() {
  if [ ! -f "$1" ]; then fail "$1 missing"; return 1; fi
  if ! have jq; then warn "jq missing; cannot validate $1"; return 1; fi
  if jq empty "$1" >/dev/null 2>&1; then pass "valid JSON: $1"; return 0; fi
  fail "invalid JSON: $1"; return 1
}

# hooks_present FILE LABEL: all events registered and the scripts exist under the repo's hooks/.
hooks_present() {
  local f="$1" label="$2" ev cmds c p
  [ -f "$f" ] && have jq && jq empty "$f" >/dev/null 2>&1 || return 0
  for ev in UserPromptSubmit SessionStart Stop; do
    cmds="$(jq -r --arg ev "$ev" '(.hooks[$ev] // [])[]?.hooks[]?.command? // empty' "$f" 2>/dev/null | grep -F "$ROOT/hooks/" || true)"
    if [ -z "$cmds" ]; then fail "$label hook $ev not registered for $ROOT/hooks/"; continue; fi
    while IFS= read -r c; do
      p="${c#*\'}"; p="${p%%\'*}"
      if [ -f "$p" ]; then pass "$label $ev hook script exists"; else fail "$label $ev hook script missing: $p"; fi
    done <<<"$cmds"
  done
}

echo "smoke: repo $ROOT"
[ "$(uname -s)" = "Darwin" ] || warn "not macOS ($(uname -s)); expect many FAILs"

# ---------------------------------------------------------------- general
if have brew; then pass "command brew"; else fail "command brew not on PATH"; fi
case ":$PATH:" in *":$BIN:"*) pass "$BIN is on PATH" ;; *) warn "$BIN is not on PATH (open a new terminal or add it)" ;; esac
case "$ROOT" in /tmp/*|/var/tmp/*|/private/tmp/*|/var/folders/*) warn "repo is in a temp dir ($ROOT); links and hooks will break" ;; esac
for c in pi claude codex; do need_cmd "$c" warn; done

# ---------------------------------------------------------------- config.env
if [ -f "$CONFIG" ]; then
  for v in REPO_DIR TICKET_PREFIX; do
    if grep -Eq "^${v}=." "$CONFIG"; then pass "config.env has $v"; else warn "config.env lacks $v ($CONFIG; fine if it was exported during install)"; fi
  done
  if grep -Eq "^PI_MODEL_ID=." "$CONFIG"; then pass "config.env has PI_MODEL_ID (optional)"
  else warn "config.env lacks PI_MODEL_ID (optional; see models.json below)"; fi
  rd="$( (. "$CONFIG" >/dev/null 2>&1; printf '%s' "${REPO_DIR:-}") 2>/dev/null )"
  rd="${rd/#\~/$HOME}"
  if [ -n "$rd" ] && git -C "$rd" rev-parse --git-dir >/dev/null 2>&1; then pass "REPO_DIR is a git repo"
  else warn "REPO_DIR '${rd:-unset}' is not a git repo"; fi
else
  warn "config file missing: $CONFIG (only written when the installer prompted; fine if values were exported)"
fi

# ---------------------------------------------------------------- 10-cmux
if want cmux; then
  echo "-- module: cmux"
  need_cmd cmux fail; need_cmd lazygit fail; need_cmd delta fail
  check_link "$ROOT/bin/wt" "$BIN/wt"
  if [ -n "${LG_CONFIG_FILE:-}" ]; then LG="${LG_CONFIG_FILE%%,*}"
  elif [ -n "${XDG_CONFIG_HOME:-}" ]; then LG="$XDG_CONFIG_HOME/lazygit/config.yml"
  else LG="$HOME/Library/Application Support/lazygit/config.yml"; fi
  if [ ! -f "$LG" ]; then fail "lazygit config missing: $LG"
  elif grep -Eq '^[[:space:]]*(paging|pagers)' "$LG" && grep -q 'delta' "$LG"; then pass "lazygit config uses delta pager"
  else fail "lazygit config has no delta pager: $LG"; fi
fi

# ---------------------------------------------------------------- 20-task-workspace
if want task-workspace; then
  echo "-- module: task-workspace"
  need_cmd jq fail; need_cmd micro fail; need_cmd sqlite3 warn
  for b in jt tasks playbook wi-record-session; do check_link "$ROOT/bin/$b" "$BIN/$b"; done
  check_link "$ROOT/extensions/pi/workenv-sessions.ts" "$HOME/.pi/agent/extensions/workenv-sessions.ts"
  [ -d "$HOME/Documents/tasks" ] && pass "~/Documents/tasks exists" || fail "~/Documents/tasks missing"
  [ -d "$HOME/Documents/bugs" ] && pass "~/Documents/bugs exists" || fail "~/Documents/bugs missing"
  [ -f "$HOME/.config/micro/settings.json" ] && pass "micro settings.json exists" || fail "micro settings.json missing"
  for f in "$HOME/.claude/CLAUDE.md" "$HOME/.codex/AGENTS.md" "$HOME/.pi/agent/AGENTS.md"; do
    if [ -f "$f" ]; then
      nb="$(grep -cE '<!-- workenv:work-item-protocol v[^ ]* BEGIN -->' "$f" || true)"
      ne="$(grep -cE '<!-- workenv:work-item-protocol v[^ ]* END -->' "$f" || true)"
      if [ "${nb:-0}" = "1" ] && [ "${ne:-0}" = "1" ]; then pass "protocol block once in $f"
      else fail "protocol block in $f: ${nb:-0} BEGIN, ${ne:-0} END (want 1/1)"; fi
    else fail "$f missing"; fi
  done
  for j in "$HOME/.claude/settings.json" "$CODEX_DIR/hooks.json" "$HOME/.config/cmux/cmux.json"; do valid_json "$j"; done
  hooks_present "$HOME/.claude/settings.json" "claude"
  hooks_present "$CODEX_DIR/hooks.json" "codex"
  CJ="$HOME/.config/cmux/cmux.json"
  if [ -f "$CJ" ] && have jq && jq -e '(.commands // []) | any(.name == "Task workspace")' "$CJ" >/dev/null 2>&1; then
    pass "cmux.json has Task workspace command"
  else fail "cmux.json lacks the Task workspace command"; fi
  [ -d "$HOME/Documents/playbooks" ] && pass "~/Documents/playbooks exists" || fail "~/Documents/playbooks missing"
fi

# ---------------------------------------------------------------- 30-shell-agent
if want shell-agent; then
  echo "-- module: shell-agent"
  MJ="$HOME/.pi/agent/models.json"
  if valid_json "$MJ" && have jq; then
    if jq -e '.providers.lmstudio.baseUrl' "$MJ" >/dev/null 2>&1; then pass "models.json has lmstudio provider"
    else fail "models.json lacks providers.lmstudio"; fi
    CFG_MODEL="$(jq -r '.providers.lmstudio.models[0].id // empty' "$MJ" 2>/dev/null || true)"
    if [ -n "$CFG_MODEL" ]; then pass "models.json model: $CFG_MODEL"
    else warn "PI_MODEL_ID not configured: no model in models.json (load a model in LM Studio, then ./install.sh --yes --only shell-agent)"; fi
  fi
  if [ -f "$ZSHRC" ]; then
    nb="$(grep -cE '^# workenv:shell-agent v[^ ]* BEGIN' "$ZSHRC" || true)"
    ne="$(grep -cE '^# workenv:shell-agent v[^ ]* END' "$ZSHRC" || true)"
    if [ "${nb:-0}" = "1" ] && [ "${ne:-0}" = "1" ]; then pass "shell-agent block once in $ZSHRC"
    else fail "shell-agent block in $ZSHRC: ${nb:-0} BEGIN, ${ne:-0} END (want 1/1)"; fi
  else fail "$ZSHRC missing"; fi
fi

# ---------------------------------------------------------------- 40-shell-history
if want shell-history; then
  echo "-- module: shell-history"
  need_cmd atuin fail
  one_block "$ZSHRC" "# >>> workplace_setup: shell-history >>>" "shell-history"
  one_block "$ZSHRC" "# <<< workplace_setup: shell-history <<<" "shell-history end marker"
  if [ -f "$ZSHRC" ]; then
    la="$(grep -nE '^# workenv:shell-agent v[^ ]* BEGIN' "$ZSHRC" | head -n1 | cut -d: -f1)"
    lh="$(grep -nF '# >>> workplace_setup: shell-history >>>' "$ZSHRC" | head -n1 | cut -d: -f1)"
    if [ -n "$la" ] && [ -n "$lh" ]; then
      if [ "$la" -lt "$lh" ]; then pass "shell-agent block precedes shell-history block"
      else fail "shell-history block (line $lh) is before shell-agent block (line $la)"; fi
    fi
  fi
  [ -f "${XDG_STATE_HOME:-$HOME/.local/state}/workenv/atuin-imported" ] && pass "atuin history import marker present" \
    || warn "atuin import marker missing (import not done, or WORKENV_SKIP_ATUIN_IMPORT=1)"
fi

# ---------------------------------------------------------------- zshrc syntax and functions
if want shell-agent || want shell-history; then
  if have zsh && [ -f "$ZSHRC" ]; then
    if zsh -n "$ZSHRC" 2>/dev/null; then pass "zsh -n $ZSHRC"; else fail "zsh -n reports a syntax error in $ZSHRC"; fi
    if want shell-agent; then
      out="$(tmo 20 zsh -ic 'whence -w ask _pi_agent _pi_fix' 2>/dev/null </dev/null || true)"
      if printf '%s' "$out" | grep -q 'ask: function' && printf '%s' "$out" | grep -q '_pi_agent: function'; then
        pass "interactive zsh defines ask and _pi_agent"
      else warn "could not confirm ask/_pi_agent in an interactive zsh (timeout, or .zshrc needs a tty)"; fi
    fi
  else
    warn "zsh or $ZSHRC unavailable; skipping zshrc syntax check"
  fi
fi

# ---------------------------------------------------------------- live checks
if [ "$LIVE" = "1" ]; then
  echo "-- live checks"
  url="$(jq -r '.providers.lmstudio.baseUrl // empty' "$HOME/.pi/agent/models.json" 2>/dev/null || true)"
  url="${url:-${WORKENV_LMSTUDIO_URL:-http://127.0.0.1:1234/v1}}"
  if have curl && curl -fsS --max-time 3 "${url%/}/models" >/dev/null 2>&1; then pass "LM Studio reachable at $url"
  else warn "LM Studio not reachable at $url"; fi
  if [ -n "${CFG_MODEL:-}" ] && have curl && have jq; then
    base="${url%/}"; base="${base%/v1}"
    if curl -fsS --max-time 3 "$base/api/v0/models" 2>/dev/null \
        | jq -e --arg m "$CFG_MODEL" '(.data // []) | any(.id == $m and .state == "loaded")' >/dev/null 2>&1; then
      pass "model $CFG_MODEL is loaded in LM Studio"
    else warn "model $CFG_MODEL is not loaded in LM Studio (lms load $CFG_MODEL)"; fi
  fi
  if have cmux; then
    if tmo 10 cmux hooks status >/dev/null 2>&1; then pass "cmux hooks status ok"; else warn "cmux hooks status failed or unsupported"; fi
  else warn "cmux missing; skipping hooks status"; fi
  if have atuin; then
    if tmo 10 atuin status >/dev/null 2>&1; then pass "atuin status ok"; else warn "atuin status failed (expected if not logged in)"; fi
  else warn "atuin missing; skipping status"; fi
fi

echo "smoke summary: $NPASS pass, $NFAIL fail, $NWARN warn"
[ "$NFAIL" -eq 0 ] || exit 1
exit 0
