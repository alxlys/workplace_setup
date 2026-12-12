#!/usr/bin/env bash
# Universal workstation installer. Runs modules/NN-name.sh in order.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export WORKENV_ROOT="$ROOT"

usage() {
  cat <<'USAGE'
Usage: install.sh [--dry-run] [--only MODULE]... [--skip MODULE]... [--yes] [--help]

  --dry-run       print actions, change nothing
  --only MODULE   run only this module (name without the NN- prefix, e.g. cmux); repeatable
  --skip MODULE   skip this module; repeatable
  --yes           non-interactive
  --help          show this help

Environment toggles are per-module; see RUNBOOK.md.
USAGE
}

DRY_RUN=0
ASSUME_YES=0
ONLY=()
SKIP=()
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --yes|-y) ASSUME_YES=1 ;;
    --only) [ $# -ge 2 ] || { echo "--only needs a value" >&2; exit 2; }; ONLY+=("$2"); shift ;;
    --skip) [ $# -ge 2 ] || { echo "--skip needs a value" >&2; exit 2; }; SKIP+=("$2"); shift ;;
    --help|-h) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
export DRY_RUN ASSUME_YES

# shellcheck source=lib/common.sh
. "$ROOT/lib/common.sh"

if [ "$(uname -s)" != "Darwin" ] && [ "$DRY_RUN" != "1" ]; then
  die "this installer targets macOS; use --dry-run on other systems"
fi

in_list() {
  local needle="$1"; shift
  local x
  for x in "$@"; do [ "$x" = "$needle" ] && return 0; done
  return 1
}

if [ "$DRY_RUN" != "1" ] && ! have brew; then
  die "Homebrew is required: install it from https://brew.sh (needs an admin password, so do it interactively), then re-run"
fi

case "$ROOT" in
  /tmp/*|/private/tmp/*|/var/folders/*|/private/var/folders/*)
    warn "$ROOT is a temporary location; hooks, bin symlinks and the pi extension point into this clone, so keep it at a stable path" ;;
esac

# Validate --only/--skip names against modules/.
VALID=()
for mod in "$ROOT"/modules/[0-9][0-9]-*.sh; do
  [ -e "$mod" ] || continue
  b="$(basename "$mod" .sh)"; VALID+=("${b#[0-9][0-9]-}")
done
for n in ${ONLY[@]+"${ONLY[@]}"} ${SKIP[@]+"${SKIP[@]}"}; do
  in_list "$n" "${VALID[@]}" || die "unknown module '$n'; valid modules: ${VALID[*]}"
done

# User-specific settings (prompted once, saved to $WORKENV_CONFIG; or export them).
prompt_config REPO_DIR "Path of your main git repo" "~/code/myrepo"
REPO_DIR="${REPO_DIR/#\~/$HOME}"; export REPO_DIR
prompt_config TICKET_PREFIX "Jira ticket key prefix (bug-style keys get the red ladybug)" "ABC for ABC-1234" '^[A-Za-z][A-Za-z0-9]*$'

failed=0
for mod in "$ROOT"/modules/[0-9][0-9]-*.sh; do
  [ -e "$mod" ] || continue
  base="$(basename "$mod" .sh)"
  name="${base#[0-9][0-9]-}"
  if [ "${#ONLY[@]}" -gt 0 ] && ! in_list "$name" "${ONLY[@]}"; then continue; fi
  if [ "${#SKIP[@]}" -gt 0 ] && in_list "$name" "${SKIP[@]}"; then
    skip "module $name (--skip)"
    continue
  fi
  info "=== module: $name ==="
  if ! bash "$mod"; then
    warn "module $name failed"
    failed=1
  fi
done

if [ "$failed" -ne 0 ]; then
  die "one or more modules failed"
fi
if [ -d "$WORKENV_BACKUP_DIR" ]; then
  ok "done (backups in $WORKENV_BACKUP_DIR)"
else
  ok "done (no files were backed up)"
fi
