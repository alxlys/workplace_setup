#!/usr/bin/env bash
# Section 4: shell history and suggestions (zsh-autosuggestions + Atuin).
# Ordering: this block is appended last in ~/.zshrc; section 3's (30-) "pi" block, written earlier, must precede autosuggestions.
# Atuin sync stays off: no register/login and no Atuin config is written (local history only).
# Environment toggles (all optional):
#   WORKENV_ZSHRC=PATH              zshrc to edit (default ~/.zshrc)
#   WORKENV_SKIP_ATUIN_IMPORT=1     do not import existing history
set -euo pipefail

ROOT="${WORKENV_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# shellcheck source=lib/common.sh
. "$ROOT/lib/common.sh"

: "${WORKENV_ZSHRC:=$HOME/.zshrc}"
: "${WORKENV_SKIP_ATUIN_IMPORT:=0}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/workenv"
IMPORT_MARK="$STATE_DIR/atuin-imported"

# ---------------------------------------------------------------- 1. packages
if have brew || is_dry; then
  brew_install zsh-autosuggestions
  brew_install atuin
else
  warn "brew not found; skipping zsh-autosuggestions and atuin (install Homebrew, then re-run)"
fi

# ---------------------------------------------------------------- 2. ~/.zshrc block
# shellcheck disable=SC2016  # single quotes are intentional: expanded by zsh, not here
managed_block "$WORKENV_ZSHRC" shell-history <<'BLOCK'
ZSH_AUTOSUGGEST_STRATEGY=(history completion)
[ -r "${HOMEBREW_PREFIX:-$(brew --prefix)}/share/zsh-autosuggestions/zsh-autosuggestions.zsh" ] && \
  source "${HOMEBREW_PREFIX:-$(brew --prefix)}/share/zsh-autosuggestions/zsh-autosuggestions.zsh"
command -v atuin >/dev/null 2>&1 && eval "$(atuin init zsh --disable-up-arrow)"
BLOCK

# ---------------------------------------------------------------- 3. one-time import
if [ "$WORKENV_SKIP_ATUIN_IMPORT" = "1" ]; then
  skip "atuin import disabled (WORKENV_SKIP_ATUIN_IMPORT=1)"
elif [ -e "$IMPORT_MARK" ]; then
  skip "atuin history already imported"
elif is_dry; then
  printf '[dry ] atuin import auto\n'
elif ! have atuin; then
  warn "atuin not installed; skipping history import (re-run after installing)"
elif atuin import auto; then
  mkdir -p "$STATE_DIR"
  date >"$IMPORT_MARK"
  ok "imported existing shell history into atuin"
else
  warn "atuin import auto failed; will retry on next run"
fi

ok "shell-history module complete"
