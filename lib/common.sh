#!/usr/bin/env bash
# Shared helpers for the workenv installer. Source this file; do not execute it.
set -euo pipefail

: "${DRY_RUN:=0}"
: "${ASSUME_YES:=0}"
: "${WORKENV_BACKUP_ROOT:=$HOME/.workenv-backups}"
: "${WORKENV_RUN_TS:=$(date +%Y%m%d-%H%M%S)}"
export DRY_RUN ASSUME_YES WORKENV_BACKUP_ROOT WORKENV_RUN_TS

WORKENV_BACKUP_DIR="$WORKENV_BACKUP_ROOT/$WORKENV_RUN_TS"

info() { printf '[info] %s\n' "$*"; }
warn() { printf '[warn] %s\n' "$*" >&2; }
ok()   { printf '[ ok ] %s\n' "$*"; }
skip() { printf '[skip] %s\n' "$*"; }
die()  { printf '[fail] %s\n' "$*" >&2; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }

is_dry() { [ "$DRY_RUN" = "1" ]; }

# run CMD...: execute, or print in dry-run mode.
run() {
  if is_dry; then
    printf '[dry ] %s\n' "$*"
    return 0
  fi
  "$@"
}

brew_install() {
  local formula="$1"
  if have brew && brew list --formula "$formula" >/dev/null 2>&1; then
    skip "brew formula $formula already installed"
    return 0
  fi
  info "installing brew formula $formula"
  run brew install "$formula"
}

# brew_cask_install CASK [APP_PATH]: APP_PATH (optional) is an existing .app that counts as installed.
brew_cask_install() {
  local cask="$1" app="${2:-}"
  if [ -n "$app" ] && [ -d "$app" ]; then
    skip "$app already present"
    return 0
  fi
  if have brew && brew list --cask "$cask" >/dev/null 2>&1; then
    skip "brew cask $cask already installed"
    return 0
  fi
  info "installing brew cask $cask"
  run brew install --cask "$cask"
}

# backup_file PATH: copy to ~/.workenv-backups/<ts>/<abs path>, once per run per file.
backup_file() {
  local path="$1" dest
  [ -e "$path" ] || return 0
  dest="$WORKENV_BACKUP_DIR/${path#/}"
  if [ -e "$dest" ]; then
    return 0
  fi
  if is_dry; then
    printf '[dry ] backup %s -> %s\n' "$path" "$dest"
    return 0
  fi
  mkdir -p "$(dirname "$dest")"
  cp -p "$path" "$dest"
  info "backed up $path -> $dest"
}

# write_file_if_changed PATH: new content on stdin. Backs up, then writes. No-op if identical.
write_file_if_changed() {
  local path="$1" tmp
  tmp="$(mktemp "${TMPDIR:-/tmp}/workenv.XXXXXX")"
  cat >"$tmp"
  if [ -f "$path" ] && cmp -s "$tmp" "$path"; then
    rm -f "$tmp"
    skip "$path unchanged"
    return 0
  fi
  if is_dry; then
    printf '[dry ] write %s\n' "$path"
    rm -f "$tmp"
    return 0
  fi
  backup_file "$path"
  mkdir -p "$(dirname "$path")"
  cat "$tmp" >"$path"
  rm -f "$tmp"
  ok "wrote $path"
}

# link_file SRC DEST: symlink; no-op if already correct; backs up a differing existing file.
# A regular file byte-identical to SRC also counts as linked (ln -s copies on Git Bash for Windows).
link_file() {
  local src="$1" dest="$2"
  if [ -L "$dest" ] && [ "$(readlink "$dest")" = "$src" ]; then
    skip "$dest already linked"
    return 0
  fi
  if [ -f "$dest" ] && [ ! -L "$dest" ] && cmp -s "$src" "$dest"; then
    skip "$dest already up to date (identical copy)"
    return 0
  fi
  if is_dry; then
    printf '[dry ] link %s -> %s\n' "$dest" "$src"
    return 0
  fi
  mkdir -p "$(dirname "$dest")"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    backup_file "$dest"
    rm -f "$dest"
  fi
  ln -s "$src" "$dest"
  ok "linked $dest -> $src"
}

# version_ge A B: true if version A >= B.
version_ge() {
  [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n1)" = "$2" ]
}

# User-specific settings are never hardcoded. prompt_config VAR QUESTION HINT [REGEX]
# resolves VAR from the environment, then $WORKENV_CONFIG, then asks (saved for next run).
# With --yes there is no one to ask: fail with the variable to export.
: "${WORKENV_CONFIG:=$HOME/.config/workenv/config.env}"
prompt_config() {
  local var="$1" question="$2" hint="$3" regex="${4:-.+}" cur="${!1:-}" val
  if [ -z "$cur" ]; then cur="$(config_value "$var")"; fi
  if [ -z "$cur" ]; then
    [ "$ASSUME_YES" = "1" ] && die "$var is not set; export $var=<value> or run without --yes to be prompted"
    while :; do
      read -r -p "$question (e.g. $hint): " val || die "no input for $var"
      [[ "$val" =~ $regex ]] && break
      warn "invalid value for $var"
    done
    cur="$val"
    save_config "$var" "$cur"
  fi
  export "$var=$cur"
}

# config_value VAR: value saved in $WORKENV_CONFIG (empty if none).
config_value() {
  [ -f "$WORKENV_CONFIG" ] || return 0
  ( . "$WORKENV_CONFIG" >/dev/null 2>&1; printf '%s' "${!1:-}" )
}

# save_config VAR VALUE: append VAR=VALUE to $WORKENV_CONFIG (dry-run: only print).
save_config() {
  if is_dry; then
    printf '[dry ] save %s to %s\n' "$1" "$WORKENV_CONFIG"
    return 0
  fi
  mkdir -p "$(dirname "$WORKENV_CONFIG")"
  printf '%s=%q\n' "$1" "$2" >>"$WORKENV_CONFIG"
}

# ---------------------------------------------------------------- LM Studio model selection
# lmstudio_api_base: WORKENV_LMSTUDIO_URL without the trailing /v1 (default http://127.0.0.1:1234).
lmstudio_api_base() {
  local u="${WORKENV_LMSTUDIO_URL:-http://127.0.0.1:1234/v1}"
  u="${u%/}"; u="${u%/v1}"
  printf '%s' "$u"
}

# lmstudio_models_json: GET <base>/api/v0/models (JSON on stdout; empty + nonzero if unreachable).
lmstudio_models_json() {
  have curl || return 1
  curl -fsS --max-time 3 "$(lmstudio_api_base)/api/v0/models" 2>/dev/null
}

# pick_model [loaded|downloaded|any]: models JSON on stdin; prints one model id (nothing if none).
# Accepts the REST shape ({"data":[...]}) or a bare array (lms --json). Entries need id (or
# identifier/modelKey); type "embed*" is excluded; state "loaded" marks loaded models.
#   loaded      only loaded models
#   downloaded  every non-embedding model, state ignored
#   any         loaded models if there are any, else downloaded (default)
# Ranking: tool_use capability, then id matching coder|instruct, then id order.
pick_model() {
  local mode="${1:-any}"
  have jq || return 0
  # shellcheck disable=SC2016
  jq -r --arg mode "$mode" '
    (if type == "object" then (.data // .models // []) else . end)
    | (if type == "array" then . else [] end)
    | map(select(type == "object")
        | {id: (.id // .identifier // .modelKey // ""),
           type: ((.type // "llm") | tostring),
           loaded: ((.state // "") == "loaded"),
           tool: ((((.capabilities // []) | if type == "array" then index("tool_use") != null else false end)
                   or (.trainedForToolUse == true)))}
        | select(.id != "" and (.type | test("embed"; "i") | not)))
    | . as $all
    | ($all | map(select(.loaded))) as $loaded
    | (if $mode == "loaded" then $loaded
       elif $mode == "downloaded" then $all
       elif ($loaded | length) > 0 then $loaded
       else $all end)
    | sort_by([(if .tool then 0 else 1 end), (if (.id | test("coder|instruct"; "i")) then 0 else 1 end), .id])
    | (.[0].id // empty)' 2>/dev/null || true
}

# resolve_model_id: sets and exports PI_MODEL_ID (possibly empty) and PI_MODEL_SOURCE
# (exported|config|loaded|auto-picked|none). Order: exported, config.env, loaded in LM Studio,
# auto-pick from downloaded LLMs (then `lms load` unless WORKENV_LMS_AUTOLOAD=0). Never dies.
resolve_model_id() {
  local id="${PI_MODEL_ID:-}" src="" json="" psj="" lsj=""
  if [ -n "$id" ]; then
    src=exported
  else
    id="$(config_value PI_MODEL_ID)"
    [ -z "$id" ] || src=config
  fi
  if [ -z "$id" ]; then
    json="$(lmstudio_models_json || true)"
    if [ -n "$json" ]; then id="$(printf '%s' "$json" | pick_model loaded)"; fi
    if [ -z "$id" ] && have lms; then
      psj="$(lms ps --json 2>/dev/null </dev/null | jq -c 'if type == "array" then map(.state = "loaded") else . end' 2>/dev/null || true)"
      if [ -n "$psj" ]; then id="$(printf '%s' "$psj" | pick_model loaded)"; fi
    fi
    [ -z "$id" ] || src=loaded
  fi
  if [ -z "$id" ]; then
    if [ -n "$json" ]; then id="$(printf '%s' "$json" | pick_model downloaded)"; fi
    if [ -z "$id" ] && have lms; then
      lsj="$(lms ls --json 2>/dev/null </dev/null || true)"
      if [ -n "$lsj" ]; then id="$(printf '%s' "$lsj" | pick_model downloaded)"; fi
    fi
    if [ -n "$id" ]; then
      src=auto-picked
      if [ "${WORKENV_LMS_AUTOLOAD:-1}" = "0" ]; then
        info "WORKENV_LMS_AUTOLOAD=0: not loading $id"
      elif have lms; then
        run lms load "$id" </dev/null || warn "lms load $id failed; load it in LM Studio yourself"
      else
        warn "lms CLI not found; load $id in LM Studio yourself"
      fi
    fi
  fi
  if [ -n "$id" ]; then
    info "PI_MODEL_ID=$id (source: $src)"
    case "$src" in loaded|auto-picked) save_config PI_MODEL_ID "$id" ;; esac
  else
    src=none
    warn "no LM Studio model found (LM Studio not running, or no LLMs downloaded); the model-specific parts are skipped"
    warn "load a model and re-run: ./install.sh --yes --only shell-agent  (or export PI_MODEL_ID=<id from: lms ls>)"
  fi
  PI_MODEL_ID="$id"; PI_MODEL_SOURCE="$src"
  export PI_MODEL_ID PI_MODEL_SOURCE
}

# managed_block PATH ID: block body on stdin. Maintains a marker-delimited block in PATH:
#   # >>> workplace_setup: ID >>>  ...  # <<< workplace_setup: ID <<<
# An existing block is replaced in place; otherwise it is appended at the end of the file.
# Content outside the markers is untouched. No-op if the result is identical.
managed_block() {
  local path="$1" id="$2" body begin end cur=""
  begin="# >>> workplace_setup: $id >>>"
  end="# <<< workplace_setup: $id <<<"
  body="$(cat)"
  [ -f "$path" ] && cur="$(cat "$path"; printf x)" && cur="${cur%x}"
  {
    if printf '%s' "$cur" | grep -qxF "$begin"; then
      # Values go via ENVIRON, not -v: awk -v interprets backslash escapes (e.g. a trailing `\`).
      printf '%s' "$cur" | WB_B="$begin" WB_E="$end" WB_BODY="$body" awk '
        BEGIN { b = ENVIRON["WB_B"]; e = ENVIRON["WB_E"]; body = ENVIRON["WB_BODY"] }
        $0 == b { print b; print body; print e; skipping = 1; next }
        skipping && $0 == e { skipping = 0; next }
        !skipping { print }'
    else
      printf '%s' "$cur"
      if [ -n "$cur" ] && [ "${cur%$'\n'}" = "$cur" ]; then printf '\n'; fi
      if [ -n "$cur" ]; then printf '\n'; fi
      printf '%s\n%s\n%s\n' "$begin" "$body" "$end"
    fi
  } | write_file_if_changed "$path"
}

# json_merge_file PATH JQ_FILTER [jq args...]: merge into PATH (or create it), write only if changed.
# The filter receives the existing document (or {}) as input.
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
