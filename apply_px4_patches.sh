#!/usr/bin/env bash
# Apply the workspace's source patches to a PX4 checkout. Safe to rerun.
#
# Note: 'git apply' at the superproject root cannot modify files inside a
# submodule. Patches that touch submodule content must be applied in that
# submodule's own checkout.
set -euo pipefail

# Deterministic glob ordering regardless of the user's locale.
export LC_COLLATE=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

log()  { printf '[px4-patches] %s\n' "$*"; }
fail() { printf '[px4-patches] ERROR: %s\n' "$*" >&2; exit 1; }

if [ "$#" -gt 1 ]; then
    printf 'Usage: %s [PX4 checkout path]\n' "$0" >&2
    exit 1
fi

case "${1:-}" in
    -h|--help)
        printf 'Usage: %s [PX4 checkout path]\n' "$0"
        exit 0
        ;;
esac

PX4_DIR="${1:-${PX4_DIR:-$SCRIPT_DIR/PX4-Autopilot}}"
[ -d "$PX4_DIR" ] || fail "PX4 checkout not found: $PX4_DIR"
PX4_DIR="$(cd "$PX4_DIR" && pwd -P)"

# Require PX4_DIR to be the root of its own repository. Otherwise 'git apply'
# would silently operate relative to a subdirectory of some other repo.
toplevel="$(git -C "$PX4_DIR" rev-parse --show-toplevel 2>/dev/null)" \
    || fail "not a Git checkout: $PX4_DIR"
toplevel="$(cd "$toplevel" && pwd -P)"
[ "$toplevel" = "$PX4_DIR" ] \
    || fail "$PX4_DIR is inside another repository ($toplevel); pass the PX4 checkout root"

base="$(git -C "$PX4_DIR" describe --tags --always 2>/dev/null || printf 'unknown')"
log "PX4 checkout: $PX4_DIR (at $base)"

shopt -s nullglob
patches=("$SCRIPT_DIR"/patches/*.patch)

[ "${#patches[@]}" -gt 0 ] \
    || fail "no patches found in $SCRIPT_DIR/patches (partial download?); refusing to continue with an unpatched tree"

for patch in "${patches[@]}"; do
    name="${patch##*/}"
    if git -C "$PX4_DIR" apply --reverse --check "$patch" >/dev/null 2>&1; then
        log "Already applied: $name"
    elif git -C "$PX4_DIR" apply --check "$patch"; then
        git -C "$PX4_DIR" apply "$patch"
        log "Applied: $name"
    else
        {
            printf '[px4-patches] ERROR: cannot apply %s on %s.\n' "$name" "$base"
            printf '[px4-patches] The patch targets the PX4 version in PX4_VERSION; the tree may be on a different tag,\n'
            printf '[px4-patches] have local edits to the same files, or contain a partially applied copy of this patch.\n'
            printf '[px4-patches] Inspect with: git -C "%s" diff   (or git stash / git checkout -- <file>), then rerun setup.\n' "$PX4_DIR"
        } >&2
        exit 1
    fi
done
