#!/usr/bin/env bash
#
# Bootstrap this PX4 development workspace from a clean Ubuntu/Debian host.
#
# Default workflow:
#   1. Install host packages (Docker, Git, GDB, headers, USB/network tools).
#   2. Add the user to docker, dialout, and plugdev.
#   3. Populate missing scripts, Dockerfile, documentation, and VS Code config.
#   4. Install the C/C++ extension if VS Code is available on the host.
#   5. Clone PX4 v1.17.0 with submodules and apply workspace source patches.
#   6. Build the local Docker image from ./Dockerfile.
#   7. Verify compilers, Python dependencies, USB tools, and debuggers.
#   8. Compile px4_sitl_default and optionally the target supplied with --board.
#
# This script can be copied by itself. Missing workspace files are downloaded
# from https://github.com/leohaijunli/px4 before building the environment.
#
# Run this script as your normal user; it invokes sudo only for host package
# installation, Docker service setup, and group membership.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PX4_WORKSPACE_REF="${PX4_WORKSPACE_REF:-main}"
PX4_WORKSPACE_URL="${PX4_WORKSPACE_URL:-https://raw.githubusercontent.com/leohaijunli/px4/$PX4_WORKSPACE_REF}"
PX4_VERSION="${PX4_VERSION:-v1.17.0}"
PX4_REPOSITORY="${PX4_REPOSITORY:-https://github.com/PX4/PX4-Autopilot.git}"
PX4_DIR="${PX4_DIR:-$SCRIPT_DIR/PX4-Autopilot}"
PX4_DIR="${PX4_DIR%/}"
PX4_DOCKER_IMAGE="${PX4_DOCKER_IMAGE:-px4-dev-local:${PX4_VERSION}}"
UBUNTU_VERSION="${UBUNTU_VERSION:-24.04}"
CCACHE_DIR="${CCACHE_DIR:-$HOME/.ccache}"
JOBS="${JOBS:-$(nproc 2>/dev/null || printf '4')}"

SKIP_HOST_INSTALL=0
SKIP_IMAGE_BUILD=0
SKIP_SMOKE_BUILD=0
FILES_ONLY=0
NO_CACHE=0
HARDWARE_BOARD="${PX4_BOARD:-}"

declare -a DOCKER=()
DOCKER_NEEDS_SUDO=0

log()  { printf '\033[1;34m[px4-setup]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[px4-setup]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[px4-setup] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<EOF
PX4 development environment bootstrap

Usage: $0 [options]

Options:
  --board TARGET        also compile a real-hardware target after SITL
  --files-only          populate scripts and VS Code config, then exit
  --skip-host-install   use the already-installed host packages
  --skip-image-build    reuse the existing local Docker image
  --skip-smoke-build    do not compile px4_sitl_default
  --no-cache            rebuild every Dockerfile layer
  -h, --help            show this help

Environment overrides:
  PX4_WORKSPACE_REF     workspace files ref      (default: main)
  PX4_WORKSPACE_URL     base URL for missing workspace files
  PX4_VERSION           source version/tag       (default: v1.17.0)
  PX4_REPOSITORY        source repository URL
  PX4_DIR               checkout path            (default: <script>/PX4-Autopilot)
  PX4_DOCKER_IMAGE      local image tag          (default: px4-dev-local:\$PX4_VERSION)
  UBUNTU_VERSION        image base               (default: 24.04)
  CCACHE_DIR            compiler cache           (default: \$HOME/.ccache)
  JOBS                  submodule checkout jobs  (default: host CPU count)
  PX4_BOARD             same as --board

Examples:
  $0
  $0 --files-only
  $0 --board px4_fmu-v6x_default
  $0 --skip-host-install --skip-smoke-build
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --board)
            [ "$#" -ge 2 ] || die "--board requires a target"
            HARDWARE_BOARD="$2"
            shift 2
            ;;
        --skip-host-install)
            SKIP_HOST_INSTALL=1
            shift
            ;;
        --files-only)
            FILES_ONLY=1
            shift
            ;;
        --skip-image-build)
            SKIP_IMAGE_BUILD=1
            shift
            ;;
        --skip-smoke-build)
            SKIP_SMOKE_BUILD=1
            shift
            ;;
        --no-cache)
            NO_CACHE=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "unknown option '$1' (try: $0 --help)"
            ;;
    esac
done

if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
    die "run this script as '$SUDO_USER' without sudo; it requests sudo only when needed"
fi

if [ -n "$HARDWARE_BOARD" ] \
    && ! [[ "$HARDWARE_BOARD" =~ ^[A-Za-z0-9._+-]+$ ]]; then
    die "invalid board target '$HARDWARE_BOARD'"
fi

as_root() {
    if [ "$(id -u)" -eq 0 ]; then
        "$@"
    elif command -v sudo >/dev/null 2>&1; then
        sudo "$@"
    else
        die "sudo is required to install host dependencies"
    fi
}

install_host_dependencies() {
    [ "$(uname -s)" = Linux ] || die "automatic host setup supports Linux only"
    [ -r /etc/os-release ] || die "cannot identify the host distribution"

    # shellcheck disable=SC1091
    . /etc/os-release
    case "${ID:-} ${ID_LIKE:-}" in
        *ubuntu*|*debian*) ;;
        *)
            die "automatic package installation supports Ubuntu/Debian. Install Docker and Git manually, then use --skip-host-install."
            ;;
    esac

    log "Installing host development dependencies"
    as_root apt-get update
    local packages=(
        build-essential
        ca-certificates
        curl
        gdb
        git
        iproute2
        lsof
        usbutils
    )
    # Do not install docker.io over an existing Docker CE/Desktop package.
    command -v docker >/dev/null 2>&1 || packages+=(docker.io)
    as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        "${packages[@]}"

    if command -v systemctl >/dev/null 2>&1; then
        as_root systemctl enable --now docker || warn "systemd could not start Docker"
    elif command -v service >/dev/null 2>&1; then
        as_root service docker start || warn "service could not start Docker"
    fi

    local dev_user="${SUDO_USER:-${USER:-$(id -un)}}"
    if [ "$dev_user" != root ]; then
        local group
        for group in docker dialout plugdev; do
            getent group "$group" >/dev/null 2>&1 || as_root groupadd "$group"
        done
        as_root usermod -aG docker,dialout,plugdev "$dev_user"
    fi
}

install_workspace_files() (
    # Stage every missing file before installing any of them, so an interrupted
    # download can be retried. Existing workspace files may contain local edits.
    local files=(
        .gitignore
        .dockerignore
        Dockerfile
        start_sitl.sh
        build_firmware.sh
        apply_px4_patches.sh
        patches/0001-sitl-enable-mavlink-broadcast.patch
        .vscode/c_cpp_properties.json
        .vscode/extensions.json
        .vscode/launch.json
        .vscode/settings.json
        .vscode/tasks.json
        README.md
        DEVELOPMENT.md
    )
    local missing=() file
    for file in "${files[@]}"; do
        if [ ! -e "$SCRIPT_DIR/$file" ] && [ ! -L "$SCRIPT_DIR/$file" ]; then
            missing+=("$file")
        fi
    done

    if [ "${#missing[@]}" -gt 0 ]; then
        command -v curl >/dev/null 2>&1 \
            || die "curl is required to download workspace files; install curl or run the full setup"

        local staging
        staging="$(mktemp -d "$SCRIPT_DIR/.px4-setup.XXXXXX")"
        trap 'rm -rf "$staging"' EXIT

        for file in "${missing[@]}"; do
            log "Downloading workspace file: $file"
            mkdir -p "$staging/$(dirname "$file")"
            curl --fail --location --silent --show-error --retry 3 \
                --connect-timeout 15 --max-time 120 \
                "${PX4_WORKSPACE_URL%/}/$file" --output "$staging/$file" \
                || die "could not download $file from $PX4_WORKSPACE_URL"
        done

        for file in "${missing[@]}"; do
            mkdir -p "$SCRIPT_DIR/$(dirname "$file")"
            mv "$staging/$file" "$SCRIPT_DIR/$file"
        done
    fi

    chmod +x "$SCRIPT_DIR/start_sitl.sh" "$SCRIPT_DIR/build_firmware.sh" \
        "$SCRIPT_DIR/apply_px4_patches.sh"
    log "Workspace scripts and VS Code configuration are ready at $SCRIPT_DIR"
)

configure_vscode() {
    if command -v code >/dev/null 2>&1 && [ "$(id -u)" -ne 0 ]; then
        log "Installing VS Code C/C++ extension"
        code --install-extension ms-vscode.cpptools \
            || warn "Install the C/C++ extension with: code --install-extension ms-vscode.cpptools"
    else
        log "VS Code config is ready. After installing VS Code, run: code --install-extension ms-vscode.cpptools"
    fi
}

select_docker_command() {
    command -v docker >/dev/null 2>&1 || die "docker is not installed"

    if docker info >/dev/null 2>&1; then
        DOCKER=(docker)
    elif [ "$(id -u)" -eq 0 ]; then
        die "Docker daemon is not running"
    elif command -v sudo >/dev/null 2>&1 && sudo docker info >/dev/null 2>&1; then
        DOCKER=(sudo docker)
        DOCKER_NEEDS_SUDO=1
    else
        die "Docker daemon is unavailable. Start it and verify with: docker info"
    fi
}

checkout_source() {
    command -v git >/dev/null 2>&1 || die "git is not installed"

    if [ -d "$PX4_DIR/.git" ]; then
        log "Using existing PX4 checkout at $PX4_DIR (local changes are preserved)"
        git -C "$PX4_DIR" submodule sync --recursive
        git -C "$PX4_DIR" submodule update --init --recursive --jobs "$JOBS"
        return 0
    fi

    if [ -e "$PX4_DIR" ] && [ -n "$(find "$PX4_DIR" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" ]; then
        die "$PX4_DIR exists but is not a PX4 Git checkout"
    fi

    log "Cloning PX4 $PX4_VERSION into $PX4_DIR"
    git clone \
        --branch "$PX4_VERSION" \
        --depth 1 \
        --recurse-submodules \
        --jobs "$JOBS" \
        "$PX4_REPOSITORY" \
        "$PX4_DIR"
}

build_image() {
    local args=(
        build
        --pull
        --build-arg "UBUNTU_VERSION=$UBUNTU_VERSION"
        --build-arg "PX4_VERSION=$PX4_VERSION"
        --tag "$PX4_DOCKER_IMAGE"
        --file "$SCRIPT_DIR/Dockerfile"
    )
    [ "$NO_CACHE" -eq 1 ] && args+=(--no-cache)
    args+=("$SCRIPT_DIR")

    log "Building local Docker image $PX4_DOCKER_IMAGE"
    "${DOCKER[@]}" "${args[@]}"
}

verify_image() {
    "${DOCKER[@]}" image inspect "$PX4_DOCKER_IMAGE" >/dev/null 2>&1 \
        || die "Docker image not found: $PX4_DOCKER_IMAGE"

    log "Verifying compilers and essential libraries"
    "${DOCKER[@]}" run --rm "$PX4_DOCKER_IMAGE" bash -lc '
        set -e
        printf "Host compiler: "; gcc --version | head -n 1
        printf "ARM compiler:  "; arm-none-eabi-gcc --version | head -n 1
        printf "CMake:         "; cmake --version | head -n 1
        printf "Ninja:         "; ninja --version
        printf "GDB:           "; gdb --version | head -n 1
        printf "DFU:           "; dfu-util --version 2>&1 | head -n 1
        python3 -c "import jinja2, kconfiglib, lxml, serial, yaml; print(\"Python modules: jinja2 kconfiglib lxml pyserial yaml OK\")"
    '
}

container_build() {
    local target=$1
    mkdir -p "$CCACHE_DIR"

    log "Compiling $target"
    "${DOCKER[@]}" run --rm \
        --init \
        --user "$(id -u):$(id -g)" \
        -e HOME=/tmp \
        -e CCACHE_DIR="$CCACHE_DIR" \
        -v "$PX4_DIR:$PX4_DIR" \
        -v "$CCACHE_DIR:$CCACHE_DIR" \
        -w "$PX4_DIR" \
        "$PX4_DOCKER_IMAGE" \
        bash -lc "make $(printf '%q' "$target")"
}

main() {
    if [ "$FILES_ONLY" -eq 1 ]; then
        install_workspace_files
        return 0
    fi

    if [ "$SKIP_HOST_INSTALL" -eq 0 ]; then
        install_host_dependencies
    fi

    install_workspace_files
    configure_vscode
    select_docker_command
    checkout_source
    "$SCRIPT_DIR/apply_px4_patches.sh" "$PX4_DIR"

    if [ "$SKIP_IMAGE_BUILD" -eq 0 ]; then
        build_image
    fi

    verify_image

    if [ "$SKIP_SMOKE_BUILD" -eq 0 ]; then
        container_build px4_sitl_default
    fi

    if [ -n "$HARDWARE_BOARD" ]; then
        container_build "$HARDWARE_BOARD"
    fi

    echo
    log "PX4 development environment is ready."
    log "Source: $PX4_DIR"
    log "Image:  $PX4_DOCKER_IMAGE"
    log "Next:   ./start_sitl.sh sim"
    log "         ./build_firmware.sh list"
    log "IDE:    code \"$SCRIPT_DIR\""

    if [ "$DOCKER_NEEDS_SUDO" -eq 1 ]; then
        warn "Log out and back in once so your new docker group membership takes effect."
    fi
}

main
