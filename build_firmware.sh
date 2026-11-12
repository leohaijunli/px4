#!/usr/bin/env bash
#
# build_firmware.sh - build and upload PX4 firmware for real hardware.
#
# Layout (shared with start_sitl.sh):
#
#   <root>/
#   ├── setup_px4_dev.sh
#   ├── Dockerfile
#   ├── start_sitl.sh
#   ├── build_firmware.sh
#   ├── DEVELOPMENT.md
#   ├── .vscode/
#   └── PX4-Autopilot/
#
# The PX4 source is built with the same Docker toolchain used for SITL. No
# board is assumed: pass a target explicitly or set PX4_BOARD. This prevents
# accidentally building/flashing a different flight controller than intended.
#
# Usage:
#   ./build_firmware.sh list [pattern]
#   ./build_firmware.sh build [board]
#   ./build_firmware.sh upload [board] [--port DEVICE] [--force]
#   ./build_firmware.sh flash [board] [--port DEVICE] [--force]
#   ./build_firmware.sh devices
#   ./build_firmware.sh clean [board]
#
# Board target examples:
#   px4_fmu-v6x_default      Pixhawk 6X
#   px4_fmu-v6c_default      Pixhawk 6C
#   px4_fmu-v5x_default      Pixhawk 5X
#   px4_fmu-v5_default       Pixhawk 4 / FMUv5
#   holybro_kakuteh7_default Holybro Kakute H7
#
# The trailing "_default" is optional, so "px4_fmu-v6x" is accepted too.
#
# Environment overrides:
#   PX4_BOARD         default board target (otherwise pass it as an argument)
#   PX4_DIR           firmware checkout  (default: <script dir>/PX4-Autopilot)
#   PX4_VERSION       firmware tag       (default: v1.17.0)
#   PX4_DOCKER_IMAGE  build image        (default: px4-dev-local:$PX4_VERSION)
#   CCACHE_DIR        compiler cache     (default: $HOME/.ccache)
#
# Uploading requires a USB flight controller. The upload step runs in a
# separate privileged container with /dev mounted so the PX4 bootloader is
# visible. The build itself runs in the normal unprivileged container.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PX4_VERSION="${PX4_VERSION:-v1.17.0}"
PX4_DIR="${PX4_DIR:-$SCRIPT_DIR/PX4-Autopilot}"
PX4_DIR="${PX4_DIR%/}"
PX4_DOCKER_IMAGE="${PX4_DOCKER_IMAGE:-px4-dev-local:${PX4_VERSION}}"
CCACHE_DIR="${CCACHE_DIR:-$HOME/.ccache}"

# Docker bind mounts require absolute paths; normalize overrides.
if command -v realpath >/dev/null 2>&1; then
    PX4_DIR="$(realpath -m "$PX4_DIR")"
    CCACHE_DIR="$(realpath -m "$CCACHE_DIR")"
fi

log()  { printf '\033[1;34m[px4]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[px4]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[px4] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

need_docker() {
    command -v docker >/dev/null 2>&1 || die "docker is not installed"
    docker info >/dev/null 2>&1 || die "docker daemon not running or no permission"
}

require_checkout() {
    [ -d "$PX4_DIR/.git" ] \
        || die "PX4 source not found at $PX4_DIR. Run ./start_sitl.sh setup first."
}

# ---------------------------------------------------------------------------
# Board target resolution. PX4 names a target from the board file path:
#   boards/px4/fmu-v6x/default.px4board -> px4_fmu-v6x_default
# ---------------------------------------------------------------------------
declare -a BOARD_TARGETS=()

load_board_targets() {
    if [ "${#BOARD_TARGETS[@]}" -gt 0 ]; then
        return 0
    fi

    local file rel target
    while IFS= read -r file; do
        rel="${file#"$PX4_DIR/boards/"}"
        rel="${rel%.px4board}"
        target="${rel//\//_}"
        BOARD_TARGETS+=("$target")
    done < <(find "$PX4_DIR/boards" -mindepth 3 -maxdepth 3 -name '*.px4board' -print | sort)

    [ "${#BOARD_TARGETS[@]}" -gt 0 ] \
        || die "no board targets found under $PX4_DIR/boards"
}

target_exists() {
    local target
    for target in "${BOARD_TARGETS[@]}"; do
        [ "$target" = "$1" ] && return 0
    done
    return 1
}

resolve_board() {
    local want="${1:-}"

    if [ -z "$want" ]; then
        die "no board target given. Use 'PX4_BOARD=<target> $0 build' or '$0 build <target>'. Try '$0 list'."
    fi

    # Accept a board-file path or a filename, in addition to the PX4 target.
    want="${want%.px4board}"
    case "$want" in
        */boards/*) want="${want##*/boards/}" ;;
        boards/*) want="${want#boards/}" ;;
    esac
    want="${want//\//_}"

    load_board_targets

    if target_exists "$want"; then
        printf '%s\n' "$want"
        return 0
    fi

    if target_exists "${want}_default"; then
        printf '%s\n' "${want}_default"
        return 0
    fi

    die "unknown board target '$want'. Run '$0 list' or '$0 list <pattern>'."
}

# ---------------------------------------------------------------------------
# Containers
# ---------------------------------------------------------------------------
docker_build() {
    require_checkout
    need_docker
    mkdir -p "$CCACHE_DIR"

    local tty=()
    [ -t 0 ] && [ -t 1 ] && tty=(-it)

    log "Running in $PX4_DOCKER_IMAGE"
    docker run --rm "${tty[@]}" \
        --init \
        --user "$(id -u):$(id -g)" \
        -e HOME=/tmp \
        -e CCACHE_DIR="$CCACHE_DIR" \
        -v "$PX4_DIR:$PX4_DIR" \
        -v "$CCACHE_DIR:$CCACHE_DIR" \
        -w "$PX4_DIR" \
        "$PX4_DOCKER_IMAGE" \
        bash -lc "$1"
}

docker_upload() {
    require_checkout
    need_docker
    mkdir -p "$CCACHE_DIR"

    local tty=()
    [ -t 0 ] && [ -t 1 ] && tty=(-it)

    # The PX4 bootloader and normal firmware both appear as USB serial
    # devices. Passing the host groups lets the container user open them.
    local group_args=()
    local group gid
    for group in dialout plugdev; do
        gid="$(getent group "$group" 2>/dev/null | cut -d: -f3 || true)"
        if [ -n "$gid" ]; then
            group_args+=(--group-add "$gid")
        fi
    done

    local udev_args=()
    [ -d /run/udev ] && udev_args=(-v /run/udev:/run/udev:ro)

    log "Running USB upload container ($PX4_DOCKER_IMAGE)"
    docker run --rm "${tty[@]}" \
        --init \
        --privileged \
        --network host \
        --user "$(id -u):$(id -g)" \
        "${group_args[@]}" \
        -e HOME=/tmp \
        -e CCACHE_DIR="$CCACHE_DIR" \
        -v "$PX4_DIR:$PX4_DIR" \
        -v "$CCACHE_DIR:$CCACHE_DIR" \
        -v /dev:/dev \
        "${udev_args[@]}" \
        -w "$PX4_DIR" \
        "$PX4_DOCKER_IMAGE" \
        bash -lc "$1"
}

# ---------------------------------------------------------------------------
# Build / upload helpers
# ---------------------------------------------------------------------------
report_firmware() {
    local board=$1 fw ext found=0
    for ext in px4 bin elf; do
        fw="$PX4_DIR/build/$board/$board.$ext"
        if [ -f "$fw" ]; then
            log "  $fw ($(du -h "$fw" | cut -f1))"
            found=1
        fi
    done

    if [ "$found" -eq 0 ]; then
        warn "No firmware artifacts found under $PX4_DIR/build/$board"
    fi
}

build_board() {
    local board=$1
    log "Building $board"
    docker_build "make $board"
    report_firmware "$board"
}

has_serial_device() {
    compgen -G '/dev/ttyACM*' >/dev/null 2>&1 && return 0
    compgen -G '/dev/ttyUSB*' >/dev/null 2>&1 && return 0
    compgen -G '/dev/serial/by-id/*' >/dev/null 2>&1 && return 0
    return 1
}

upload_auto() {
    local board=$1 force=$2 target=upload
    [ "$force" -eq 1 ] && target=force-upload

    log "Uploading $board over USB (auto-detect, target: $target)"
    docker_upload "make $board $target"
}

upload_with_port() {
    local board=$1 port=$2 force=$3
    local fw="$PX4_DIR/build/$board/$board.px4"
    local cmd="python3 Tools/px_uploader.py"

    [ -f "$fw" ] || die "firmware package not found: $fw"
    [ "$force" -eq 1 ] && cmd="$cmd --force"
    cmd="$cmd --port $(printf '%q' "$port") $(printf '%q' "$fw")"

    log "Uploading $fw to $port"
    docker_upload "$cmd"
}

# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------
cmd_list() {
    require_checkout
    load_board_targets

    local pattern="${1:-}" target
    if [ -n "$pattern" ]; then
        for target in "${BOARD_TARGETS[@]}"; do
            case "$target" in
                *$pattern*) printf '%s\n' "$target" ;;
            esac
        done
    else
        for target in "${BOARD_TARGETS[@]}"; do
            case "$target" in
                *_default) printf '%s\n' "$target" ;;
            esac
        done
    fi
}

cmd_build() {
    local board="${PX4_BOARD:-}"

    require_checkout

    case "${1:-}" in
        --board)
            [ "$#" -ge 2 ] || die "--board requires a target"
            board="$2"
            shift 2
            ;;
        "")
            ;;
        -*)
            die "unknown option '$1'"
            ;;
        *)
            board="$1"
            shift
            ;;
    esac
    [ "$#" -eq 0 ] || die "unexpected argument '$1'"

    board="$(resolve_board "$board")"
    build_board "$board"
}

cmd_upload() {
    local board="" port="" force=0

    while [ "$#" -gt 0 ]; do
        case "$1" in
            --board)
                [ "$#" -ge 2 ] || die "--board requires a target"
                [ -z "$board" ] || die "board target specified more than once"
                board="$2"
                shift 2
                ;;
            --port)
                [ "$#" -ge 2 ] || die "--port requires a device (for example /dev/ttyACM0)"
                port="$2"
                shift 2
                ;;
            --force)
                force=1
                shift
                ;;
            -h|--help)
                usage
                return 0
                ;;
            -*)
                die "unknown option '$1'"
                ;;
            *)
                [ -z "$board" ] || die "board target specified more than once"
                board="$1"
                shift
                ;;
        esac
    done

    [ -n "$board" ] || board="${PX4_BOARD:-}"
    board="$(resolve_board "$board")"

    require_checkout
    need_docker

    if [ -n "$port" ]; then
        case "$port" in
            *'*'*|*,*) ;; # let px_uploader expand a glob/list
            *) [ -e "$port" ] || die "serial port not found: $port" ;;
        esac
    else
        has_serial_device \
            || die "no USB serial device found. Connect the flight controller first, or pass --port /dev/ttyACM0. Run '$0 devices' to inspect."
    fi

    build_board "$board"

    if [ -n "$port" ]; then
        upload_with_port "$board" "$port" "$force"
    else
        upload_auto "$board" "$force"
    fi
}

cmd_devices() {
    need_docker

    echo "Serial devices:"
    local found=0 pattern
    for pattern in /dev/ttyACM* /dev/ttyUSB*; do
        if [ -e "$pattern" ]; then
            ls -l "$pattern"
            found=1
        fi
    done
    [ "$found" -eq 1 ] || echo "  none"

    echo
    echo "/dev/serial/by-id:"
    if [ -d /dev/serial/by-id ]; then
        ls -l /dev/serial/by-id 2>/dev/null || true
    else
        echo "  none"
    fi

    echo
    echo "User groups: $(id -nG)"
    [ -n "${PX4_BOARD:-}" ] && echo "PX4_BOARD: $PX4_BOARD"

    if command -v lsusb >/dev/null 2>&1; then
        echo
        echo "PX4-like USB devices:"
        lsusb 2>/dev/null \
            | grep -Ei 'px4|pixhawk|3d robotics|holybro|matek|cuav|auterion|ark|proficnc|bitcraze|gumstix' \
            || echo "  none detected"
    fi
}

cmd_clean() {
    require_checkout

    local board="${PX4_BOARD:-}"
    case "${1:-}" in
        --board)
            [ "$#" -ge 2 ] || die "--board requires a target"
            board="$2"
            shift 2
            ;;
        "")
            ;;
        -*)
            die "unknown option '$1'"
            ;;
        *)
            board="$1"
            shift
            ;;
    esac
    [ "$#" -eq 0 ] || die "unexpected argument '$1'"

    board="$(resolve_board "$board")"
    log "Removing $PX4_DIR/build/$board"
    rm -rf "$PX4_DIR/build/$board"
}

usage() {
    cat <<EOF
PX4 firmware build/upload (Docker, $PX4_VERSION)

  $0 list [pattern]       list board targets (default: *_default)
  $0 build [board]        build firmware only
  $0 upload [board]       build and upload over USB
  $0 flash [board]        alias for upload (build + upload)
  $0 devices              show serial/USB devices and group info
  $0 clean [board]        remove that board's build directory

Board selection:
  Pass a target, use --board <target>, or set PX4_BOARD.
  The trailing "_default" is optional: px4_fmu-v6x == px4_fmu-v6x_default.

Upload options:
  --port DEVICE           use a specific port (for example /dev/ttyACM0)
  --force                 override the board/erase checks (PX4 force-upload)

Examples:
  $0 list px4_fmu-v6
  $0 build px4_fmu-v6x
  $0 upload px4_fmu-v6x
  $0 upload px4_fmu-v6x --port /dev/ttyACM0
  PX4_BOARD=px4_fmu-v6c_default $0 flash

Environment overrides:
  PX4_BOARD         default board target
  PX4_DIR           firmware checkout    (default: <script dir>/PX4-Autopilot)
  PX4_VERSION       firmware tag         (default: v1.17.0)
  PX4_DOCKER_IMAGE  build image          (default: px4-dev-local:\$PX4_VERSION)
  CCACHE_DIR        ccache location       (default: \$HOME/.ccache)

Upload runs in a separate privileged container with /dev mounted so the PX4
bootloader is visible. The build itself runs in the normal unprivileged
container. Connect the flight controller by USB before using upload/flash.
EOF
}

case "${1:-}" in
    list|boards)    shift; cmd_list "$@" ;;
    build)          shift; cmd_build "$@" ;;
    upload|flash)   shift; cmd_upload "$@" ;;
    devices|usb)    cmd_devices ;;
    clean)          shift; cmd_clean "$@" ;;
    ""|-h|--help|help) usage ;;
    *) die "unknown command '$1' (try: $0 --help)" ;;
esac
