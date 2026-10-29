#!/usr/bin/env bash
# Apply the workspace's source patches to a PX4 checkout. Safe to rerun.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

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
[ -e "$PX4_DIR/.git" ] || {
    printf '[px4-patches] PX4 checkout not found: %s\n' "$PX4_DIR" >&2
    exit 1
}

shopt -s nullglob
patches=("$SCRIPT_DIR"/patches/*.patch)

for patch in "${patches[@]}"; do
    if git -C "$PX4_DIR" apply --reverse --check "$patch" >/dev/null 2>&1; then
        printf '[px4-patches] Already applied: %s\n' "${patch##*/}"
    elif git -C "$PX4_DIR" apply --check "$patch"; then
        git -C "$PX4_DIR" apply "$patch"
        printf '[px4-patches] Applied: %s\n' "${patch##*/}"
    else
        printf '[px4-patches] Cannot apply %s. Resolve the source conflict and rerun setup.\n' \
            "${patch##*/}" >&2
        exit 1
    fi
done
