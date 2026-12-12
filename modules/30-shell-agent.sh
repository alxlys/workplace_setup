#!/usr/bin/env bash
# Section 3: shell agent (pi + LM Studio): /agent, /fix, ask() in ~/.zshrc; LM Studio provider in ~/.pi/agent/models.json.
# Environment toggles (all optional):
#   PI_MODEL_ID=<id>                LM Studio model id (see `lms ls`); prompted once and saved otherwise
#   WORKENV_LMSTUDIO_URL=...        base URL (default http://127.0.0.1:1234/v1)
#   WORKENV_INSTALL_GLOW=1          brew install glow (answers rendered as markdown; else plain output)
#   WORKENV_ZSHRC=...               file to edit instead of ~/.zshrc
set -euo pipefail

ROOT="${WORKENV_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# shellcheck source=lib/common.sh
. "$ROOT/lib/common.sh"

: "${WORKENV_LMSTUDIO_URL:=http://127.0.0.1:1234/v1}"
: "${WORKENV_INSTALL_GLOW:=0}"
: "${WORKENV_ZSHRC:=$HOME/.zshrc}"

prompt_config PI_MODEL_ID "LM Studio model id for pi (run: lms ls)" "qwen/qwen3-coder-30b" '^[A-Za-z0-9._:/@+-]+$'

# json_merge_file PATH JQ_FILTER [jq args...]: same helper as modules/20-task-workspace.sh.
json_merge_file() {
  local path="$1" filter="$2"; shift 2
  local cur="{}" new
  if ! have jq; then
    if is_dry; then printf '[dry ] merge %s (jq not installed yet)\n' "$path"; return 0; fi
    warn "jq missing; cannot merge $path"; return 1
  fi
  if [ -s "$path" ]; then
    cur="$(cat "$path")"
    printf '%s' "$cur" | jq -e . >/dev/null 2>&1 || { warn "$path is not valid JSON; leaving it alone"; return 1; }
  fi
  new="$(printf '%s' "$cur" | jq "$@" "$filter")"
  printf '%s\n' "$new" | write_file_if_changed "$path"
}

# ---------------------------------------------------------------- 1. packages
if have brew || is_dry; then
  brew_install jq
  if [ "$WORKENV_INSTALL_GLOW" = "1" ]; then brew_install glow; fi
else
  warn "brew not found; skipping installs (jq is needed to merge models.json)"
fi
if have glow; then info "glow found: answers will be rendered with glow"; else skip "glow not installed (plain output; WORKENV_INSTALL_GLOW=1 to install)"; fi
have pi || warn "pi not on PATH; install it (npm install -g @earendil-works/pi-coding-agent) before using /agent"

# ---------------------------------------------------------------- 2. pi -> LM Studio provider
# Existing providers/models are kept; only the lmstudio provider keys below are set, and the model id is added if absent.
# shellcheck disable=SC2016
MODELS_FILTER='
  .providers = (.providers // {})
  | .providers.lmstudio = ((.providers.lmstudio // {}) + {baseUrl: $url, api: "openai-completions", apiKey: "lm-studio"})
  | .providers.lmstudio.models = ((.providers.lmstudio.models // [])
      | if any(.[]; .id == $m) then . else . + [{id: $m}] end)'
json_merge_file "$HOME/.pi/agent/models.json" "$MODELS_FILTER" --arg url "$WORKENV_LMSTUDIO_URL" --arg m "$PI_MODEL_ID" \
  || warn "pi models.json not updated"

# ---------------------------------------------------------------- 3. ~/.zshrc block
BLOCK_SRC="$ROOT/templates/shell-agent/agent.zsh"
BEGIN_RE='# workenv:shell-agent v[^ ]* BEGIN'
END_RE='# workenv:shell-agent v[^ ]* END'
AUTOSUG_RE='^(source|[.])[[:space:]].*zsh-autosuggestions'   # top-level (unindented) lines only

# install_zsh_block FILE: replace an existing block in place; else insert above the first
# zsh-autosuggestions source line; else append.
install_zsh_block() {
  local target="$1" tmpb tmpo merged
  [ -f "$BLOCK_SRC" ] || { warn "missing $BLOCK_SRC"; return 1; }
  tmpb="$(mktemp "${TMPDIR:-/tmp}/workenv.XXXXXX")"
  awk -v m="$PI_MODEL_ID" '{ gsub(/\{\{PI_MODEL\}\}/, m); print }' "$BLOCK_SRC" >"$tmpb"
  if [ -f "$target" ] && grep -qE "$BEGIN_RE" "$target" && ! grep -qE "$END_RE" "$target"; then
    warn "$target has a shell-agent BEGIN marker but no END; leaving it unchanged"
    rm -f "$tmpb"; return 0
  fi
  tmpo="$(mktemp "${TMPDIR:-/tmp}/workenv.XXXXXX")"
  if [ -f "$target" ] && grep -qE "$BEGIN_RE" "$target"; then
    awk -v bf="$tmpb" -v b="$BEGIN_RE" -v e="$END_RE" '
      $0 ~ b && !done { while ((getline line < bf) > 0) print line; close(bf); skipping = 1; done = 1; next }
      skipping { if ($0 ~ e) skipping = 0; next }
      { print }' "$target" >"$tmpo"
  elif [ -f "$target" ] && grep -qE "$AUTOSUG_RE" "$target"; then
    awk -v bf="$tmpb" -v a="$AUTOSUG_RE" '
      $0 ~ a && !done { while ((getline line < bf) > 0) print line; close(bf); print ""; done = 1 }
      { print }' "$target" >"$tmpo"
  else
    if [ -s "$target" ]; then
      cat "$target" >"$tmpo"
      [ -z "$(tail -c1 "$target")" ] || printf '\n' >>"$tmpo"
      printf '\n' >>"$tmpo"
    fi
    cat "$tmpb" >>"$tmpo"
  fi
  merged="$(cat "$tmpo"; printf x)"; merged="${merged%x}"
  rm -f "$tmpb" "$tmpo"
  printf '%s' "$merged" | write_file_if_changed "$target"
}
install_zsh_block "$WORKENV_ZSHRC"

ok "shell agent module complete (open a new shell or: source ~/.zshrc)"
