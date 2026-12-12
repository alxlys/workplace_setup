#!/usr/bin/env bash
# Section 1: cmux terminal + review tooling (hooks, wt helper, lazygit + delta).
# Environment toggles (all optional):
#   WORKENV_SKIP_CMUX_INSTALL=1     never install cmux (steps needing cmux skip if absent)
#   WORKENV_CMUX_CASK=cmux          cask name to install when cmux is missing
#   WORKENV_CMUX_TAP=               optional tap to add first (e.g. manaflow-ai/cmux)
#   WORKENV_DELTA_SIDE_BY_SIDE=1    add --side-by-side to delta
#   WORKENV_LAZYGIT_EDITOR=zed|idea set the editor used by lazygit's `e`
#   WORKENV_INSTALL_ZED=1           brew install --cask zed
#   WORKENV_INSTALL_SMERGE=1        brew install --cask sublime-merge
set -euo pipefail

ROOT="${WORKENV_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# shellcheck source=lib/common.sh
. "$ROOT/lib/common.sh"

: "${WORKENV_SKIP_CMUX_INSTALL:=0}"
# Install method: Homebrew cask "cmux" (listed on formulae.brew.sh); the project README
# also documents a tap (manaflow-ai/cmux). Not verified on a real machine: see RUNBOOK TODO.
: "${WORKENV_CMUX_CASK:=cmux}"
: "${WORKENV_CMUX_TAP:=}"
: "${WORKENV_DELTA_SIDE_BY_SIDE:=0}"
: "${WORKENV_LAZYGIT_EDITOR:=}"
: "${WORKENV_INSTALL_ZED:=0}"
: "${WORKENV_INSTALL_SMERGE:=0}"

# ---------------------------------------------------------------- 1. cmux
cmux_present() {
  have cmux && return 0
  [ -d /Applications/cmux.app ] && return 0
  have brew && brew list --cask cmux >/dev/null 2>&1 && return 0
  return 1
}

CMUX_OK=0
if cmux_present; then
  skip "cmux already installed"
  CMUX_OK=1
elif [ "$WORKENV_SKIP_CMUX_INSTALL" = "1" ]; then
  skip "cmux install disabled (WORKENV_SKIP_CMUX_INSTALL=1)"
elif ! have brew; then
  warn "cmux missing and Homebrew not found; skipping cmux install"
else
  if [ -n "$WORKENV_CMUX_TAP" ]; then run brew tap "$WORKENV_CMUX_TAP"; fi
  brew_cask_install "$WORKENV_CMUX_CASK" /Applications/cmux.app
  if is_dry || cmux_present; then CMUX_OK=1; fi
fi

# ---------------------------------------------------------------- 2. cmux hooks
if [ "$CMUX_OK" = "1" ] && have cmux; then
  hooks_help="$(cmux hooks --help 2>&1 || true)"
  hooks_done=0
  if printf '%s\n' "$hooks_help" | grep -qiw 'status'; then
    if status_out="$(cmux hooks status 2>&1)" && [ -n "$status_out" ] \
       && ! printf '%s\n' "$status_out" | grep -qiE 'not (installed|configured|set up)|missing|no hooks|none'; then
      hooks_done=1
    fi
  fi
  if [ "$hooks_done" = "1" ]; then
    skip "cmux hooks already set up"
  else
    info "setting up cmux hooks (Claude Code, Codex)"
    run cmux hooks setup
  fi
elif [ "$CMUX_OK" = "1" ]; then
  warn "cmux app present but 'cmux' CLI not on PATH (command palette: Shell Command: Install 'cmux' in PATH); skipping hooks"
else
  warn "cmux unavailable; skipping cmux hooks setup"
fi

# ---------------------------------------------------------------- 3. wt helper
run mkdir -p "$HOME/.local/bin"
link_file "$ROOT/bin/wt" "$HOME/.local/bin/wt"
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) warn "$HOME/.local/bin is not on PATH; add it to your shell profile to use 'wt'" ;;
esac

# ---------------------------------------------------------------- 4. lazygit + delta
brew_install lazygit
brew_install git-delta
if [ "$WORKENV_INSTALL_ZED" = "1" ]; then brew_cask_install zed /Applications/Zed.app; fi
if [ "$WORKENV_INSTALL_SMERGE" = "1" ]; then brew_cask_install sublime-merge "/Applications/Sublime Merge.app"; fi

# Config file location (lazygit docs: macOS default, XDG_CONFIG_HOME, LG_CONFIG_FILE).
if [ -n "${LG_CONFIG_FILE:-}" ]; then
  LG_CFG="${LG_CONFIG_FILE%%,*}"
elif [ -n "${XDG_CONFIG_HOME:-}" ]; then
  LG_CFG="$XDG_CONFIG_HOME/lazygit/config.yml"
else
  LG_CFG="$HOME/Library/Application Support/lazygit/config.yml"
fi

# Pager config format: git.pagers (list) is used by lazygit >= 0.57.0 (docs confirmed);
# older versions use git.paging {colorArg, pager}. Unknown version -> new format.
LG_PAGER_NEW_MIN="0.57.0"
lg_version=""
if have lazygit; then
  lg_raw="$(lazygit --version 2>/dev/null || true)"
  # Output looks like: "commit=.., version=0.58.1, os=darwin, ... git version=2.50"
  lg_version="$(printf '%s\n' "$lg_raw" | grep -oE '(^|, )version=[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1 | sed 's/.*=//' || true)"
  if [ -z "$lg_version" ]; then
    lg_version="$(printf '%s\n' "$lg_raw" | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1 || true)"
  fi
fi
pager_cmd="delta --dark --paging=never --line-numbers"
if [ "$WORKENV_DELTA_SIDE_BY_SIDE" = "1" ]; then pager_cmd="$pager_cmd --side-by-side"; fi

if [ -n "$lg_version" ] && ! version_ge "$lg_version" "$LG_PAGER_NEW_MIN"; then
  info "lazygit $lg_version: using legacy git.paging format"
  PAGER_BLOCK="git:
  paging:
    colorArg: always
    pager: $pager_cmd"
else
  info "lazygit ${lg_version:-unknown}: using git.pagers format"
  PAGER_BLOCK="git:
  pagers:
    - colorArg: always
      pager: $pager_cmd"
fi

EDITOR_BLOCK=""
case "$WORKENV_LAZYGIT_EDITOR" in
  "") ;;
  zed)
    EDITOR_BLOCK="os:
  editPreset: zed" ;;
  idea)
    EDITOR_BLOCK="os:
  edit: 'idea {{filename}}'
  editAtLine: 'idea --line {{line}} {{filename}}'
  editAtLineAndWait: 'idea --wait --line {{line}} {{filename}}'" ;;
  *) warn "WORKENV_LAZYGIT_EDITOR='$WORKENV_LAZYGIT_EDITOR' not recognized (use zed or idea); leaving editor unset" ;;
esac

# lg_apply_block TOPKEY SKIP_REGEX BLOCK
lg_apply_block() {
  local top="$1" skip_re="$2" block="$3"
  if [ ! -f "$LG_CFG" ]; then
    printf '%s\n' "$block" | write_file_if_changed "$LG_CFG"
    return 0
  fi
  if grep -qE "$skip_re" "$LG_CFG"; then
    skip "$LG_CFG already has a '$top' setting matching /$skip_re/; leaving it alone"
    return 0
  fi
  if grep -qE "^${top}:" "$LG_CFG"; then
    if have yq; then
      local tmpb merged
      tmpb="$(mktemp "${TMPDIR:-/tmp}/workenv.XXXXXX")"
      printf '%s\n' "$block" >"$tmpb"
      merged="$(yq eval-all 'select(fileIndex == 0) *+ select(fileIndex == 1)' "$LG_CFG" "$tmpb")"
      rm -f "$tmpb"
      printf '%s\n' "$merged" | write_file_if_changed "$LG_CFG"
    else
      warn "$LG_CFG has a '$top:' key and yq is not installed; add this manually under it:"
      printf '%s\n' "$block" >&2
    fi
    return 0
  fi
  { cat "$LG_CFG"; printf '\n%s\n' "$block"; } | write_file_if_changed "$LG_CFG"
}

lg_apply_block git '^[[:space:]]+(paging|pagers):' "$PAGER_BLOCK"
if [ -n "$EDITOR_BLOCK" ]; then
  lg_apply_block os '^[[:space:]]+(editPreset|edit):' "$EDITOR_BLOCK"
else
  skip "lazygit editor unset (set WORKENV_LAZYGIT_EDITOR=zed|idea to configure)"
fi

ok "cmux module complete"
