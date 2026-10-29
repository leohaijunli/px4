#!/usr/bin/env bash
#
# start_sitl.sh - PX4 SITL development environment (Docker, no Gazebo).
#
# Layout: this script and the PX4 source live in the same folder:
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
# Firmware : v1.17.0
# Image    : px4-dev-local:v1.17.0 (built locally from ./Dockerfile)
# SITL     : sihsim_quadx - built-in SIH dynamics, no external simulator
# MAVLink  : PX4's GCS link broadcasts on the LAN (UDP 18570) because
#            px4-rc.mavlink is started with the -p flag.
#
# Usage:
#   ./start_sitl.sh setup    # clone firmware if missing + verify docker
#   ./start_sitl.sh build    # compile the SITL binary
#   ./start_sitl.sh sim      # free stale SITL ports, build & launch SITL
#   ./start_sitl.sh debug    # build & run SITL under gdb
#   ./start_sitl.sh ports    # check and free the SITL UDP ports
#   ./start_sitl.sh shell    # interactive shell inside the container
#   ./start_sitl.sh format   # format the source with PX4's astyle rules
#   ./start_sitl.sh update   # pull latest + update submodules
#   ./start_sitl.sh clean    # remove build output
#
# Before launching, `sim` checks the UDP ports bound by SITL. A previous PX4
# process or SITL container is stopped automatically. Any other process holding
# one of those ports is reported instead of being killed.
#
# Environment overrides:
#   PX4_DIR           firmware checkout       (default: <script dir>/PX4-Autopilot)
#   PX4_VERSION       firmware tag             (default: v1.17.0)
#   PX4_DOCKER_IMAGE  Docker image             (default: px4-dev-local:$PX4_VERSION)
#   SITL_AIRFRAME     airframe                (default: sihsim_quadx)
#   CCACHE_DIR        compiler cache           (default: $HOME/.ccache)
#   PX4_HOME_LAT/LON/ALT  SITL world origin
#   MAGGCS_SITL_AREA  preset origin: sidney | renfrew | chilliwack
#   MAGGCS_SITL_HOME_FILE explicit MagGCS sitl-home.json path
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PX4_VERSION="${PX4_VERSION:-v1.17.0}"
PX4_DIR="${PX4_DIR:-$SCRIPT_DIR/PX4-Autopilot}"
PX4_DOCKER_IMAGE="${PX4_DOCKER_IMAGE:-px4-dev-local:${PX4_VERSION}}"
SITL_AIRFRAME="${SITL_AIRFRAME:-sihsim_quadx}"
CCACHE_DIR="${CCACHE_DIR:-$HOME/.ccache}"

log()  { printf '\033[1;34m[px4]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[px4]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[px4] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------------------
# SITL world origin: MagGCS settings file -> PX4_HOME_* -> preset -> Sidney.
# ---------------------------------------------------------------------------
MAGGCS_SITL_HOME_FILE_DEFAULT="$HOME/.config/io.maggcs.desktop/sitl-home.json"
MAGGCS_SITL_HOME_FILE="${MAGGCS_SITL_HOME_FILE:-${MAGGCS_SITL_HOME_FILE_DEFAULT}}"
DEFAULT_HOME_LAT="${DEFAULT_HOME_LAT:-48.6493}"
DEFAULT_HOME_LON="${DEFAULT_HOME_LON:--123.3982}"
DEFAULT_HOME_ALT="${DEFAULT_HOME_ALT:-5}"

preset_coords() {
    case "${1:-}" in
        renfrew)    printf '%s %s %s\n' 45.4726 -76.6858 120 ;;
        chilliwack) printf '%s %s %s\n' 49.1577 -121.9510 10 ;;
        sidney|"")  printf '%s %s %s\n' 48.6493 -123.3982 5 ;;
        *) return 1 ;;
    esac
}

resolve_sitl_home() {
    local file="$MAGGCS_SITL_HOME_FILE"
    if [ ! -f "$file" ]; then
        local wsl_file
        wsl_file="$(ls /mnt/c/Users/*/AppData/Roaming/io.maggcs.desktop/sitl-home.json 2>/dev/null | head -n 1 || true)"
        if [ -n "$wsl_file" ] && [ -f "$wsl_file" ]; then
            file="$wsl_file"
        fi
    fi

    local saved_lat="" saved_lon=""
    if [ -f "$file" ]; then
        saved_lat="$(sed -n 's/.*"lat":\([-0-9.eE]*\).*/\1/p' "$file" | head -n 1)"
        saved_lon="$(sed -n 's/.*"lon":\([-0-9.eE]*\).*/\1/p' "$file" | head -n 1)"
    fi
    if ! [[ "$saved_lat" =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; then saved_lat=""; fi
    if ! [[ "$saved_lon" =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; then saved_lon=""; fi

    local area_lat="" area_lon="" area_alt=""
    if [ -n "${MAGGCS_SITL_AREA:-}" ]; then
        read -r area_lat area_lon area_alt < <(preset_coords "$MAGGCS_SITL_AREA" 2>/dev/null || printf '')
    fi

    PX4_HOME_LAT="${PX4_HOME_LAT:-${area_lat:-${saved_lat:-${DEFAULT_HOME_LAT}}}}"
    PX4_HOME_LON="${PX4_HOME_LON:-${area_lon:-${saved_lon:-${DEFAULT_HOME_LON}}}}"
    PX4_HOME_ALT="${PX4_HOME_ALT:-${area_alt:-${DEFAULT_HOME_ALT}}}"
}

need_docker() {
    command -v docker >/dev/null 2>&1 || die "docker is not installed"
    docker info >/dev/null 2>&1 || die "docker daemon not running or no permission"
}

# ---------------------------------------------------------------------------
# Port guards. SITL instance 0 binds these UDP ports on the host network.
# ---------------------------------------------------------------------------
SITL_UDP_PORTS=(
    18570   # GCS / QGroundControl
    14580   # offboard / API
    14280   # onboard payload
    13030   # onboard gimbal
    19450   # SIH HIL link
)

port_in_use() {
    ss -H -lun "sport = :$1" 2>/dev/null | grep -q .
}

port_pids() {
    local port=$1 pids=""
    pids="$(ss -H -lunp "sport = :$port" 2>/dev/null \
        | grep -o 'pid=[0-9]*' | cut -d= -f2 | sort -u || true)"
    if [ -z "$pids" ] && command -v lsof >/dev/null 2>&1; then
        pids="$(lsof -nP -iUDP:"$port" -t 2>/dev/null | sort -u || true)"
    fi
    printf '%s\n' "$pids"
}

pid_container_id() {
    local pid=$1
    [ -r "/proc/$pid/cgroup" ] || return 0
    sed -n 's#.*docker[-/]\([0-9a-f]\{64\}\).*#\1#p' "/proc/$pid/cgroup" | head -n 1
}

pid_cmdline() {
    tr '\0' ' ' < "/proc/$1/cmdline" 2>/dev/null || true
}

is_px4_text() {
    case "${1,,}" in
        *px4*|*sihsim*) return 0 ;;
        *) return 1 ;;
    esac
}

is_px4_process() {
    local pid=$1 comm first
    comm="$(cat "/proc/$pid/comm" 2>/dev/null || true)"
    case "${comm,,}" in
        px4*|*sihsim*) return 0 ;;
    esac
    first="$(pid_cmdline "$pid" | awk '{print $1}')"
    first="${first##*/}"
    case "${first,,}" in
        px4*|*sihsim*) return 0 ;;
        *) return 1 ;;
    esac
}

stop_container() {
    local cid=$1
    log "Stopping stale SITL container ${cid:0:12}"
    docker stop "$cid" >/dev/null 2>&1 || true
}

release_sitl_pid() {
    local port=$1 pid=$2 cid image cmd
    cid="$(pid_container_id "$pid")"

    if [ -n "$cid" ]; then
        image="$(docker inspect -f '{{.Config.Image}}' "$cid" 2>/dev/null || true)"
        cmd="$(docker inspect -f '{{join .Config.Cmd " "}}' "$cid" 2>/dev/null || true)"
        if ! is_px4_text "$image $cmd"; then
            die "Port $port is held by container ${cid:0:12} ($image), which is not a PX4/SITL container. Refusing to stop it."
        fi
        stop_container "$cid"
        return 0
    fi

    cmd="$(pid_cmdline "$pid")"
    if ! is_px4_process "$pid"; then
        die "Port $port is held by PID $pid ($cmd), which is not a PX4/SITL process. Stop it manually and retry."
    fi

    log "Stopping stale PX4 process PID $pid"
    kill "$pid" 2>/dev/null || true
    for _ in $(seq 1 30); do
        kill -0 "$pid" 2>/dev/null || return 0
        sleep 0.1
    done
    kill -9 "$pid" 2>/dev/null || true
}

stop_stale_sitl_containers() {
    local cid image cmd netmode
    while read -r cid image cmd; do
        [ -n "$cid" ] || continue
        netmode="$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$cid" 2>/dev/null || true)"
        [ "$netmode" = "host" ] || continue
        if is_px4_text "$image $cmd"; then
            stop_container "$cid"
        fi
    done < <(docker ps --format '{{.ID}} {{.Image}} {{.Command}}' 2>/dev/null || true)
}

ensure_sitl_ports_free() {
    command -v ss >/dev/null 2>&1 || die "ss (iproute2) is required to check SITL ports"

    local port pids pid released=0
    for port in "${SITL_UDP_PORTS[@]}"; do
        port_in_use "$port" || continue

        log "Port $port is already in use, releasing it..."
        pids="$(port_pids "$port")"
        if [ -n "$pids" ]; then
            for pid in $pids; do
                release_sitl_pid "$port" "$pid"
            done
        fi

        # A container running as root does not expose its PID through `ss`,
        # so fall back to stopping host-network PX4 containers by image/cmd.
        if port_in_use "$port"; then
            stop_stale_sitl_containers
        fi

        for _ in $(seq 1 50); do
            port_in_use "$port" || break
            sleep 0.2
        done
        if port_in_use "$port"; then
            die "Port $port is still in use. Inspect with: sudo ss -lunp 'sport = :$port'"
        fi
        released=1
    done

    if [ "$released" -eq 1 ]; then
        log "SITL ports released."
    fi
}

require_checkout() {
    [ -d "$PX4_DIR/.git" ] || die "PX4 not found at $PX4_DIR, run: $0 setup"
}

clone_repo() {
    if [ -d "$PX4_DIR/.git" ]; then
        log "PX4 already present at $PX4_DIR"
    else
        log "Cloning PX4-Autopilot $PX4_VERSION into $PX4_DIR"
        git clone --branch "$PX4_VERSION" --depth 1 --recurse-submodules \
            https://github.com/PX4/PX4-Autopilot.git "$PX4_DIR"
    fi
    log "Syncing submodules"
    git -C "$PX4_DIR" submodule update --init --recursive
    "$SCRIPT_DIR/apply_px4_patches.sh" "$PX4_DIR"
}

docker_run() {
    require_checkout
    need_docker
    mkdir -p "$CCACHE_DIR"

    local tty=()
    [ -t 0 ] && [ -t 1 ] && tty=(-it)

    local home_env=()
    if [ -n "${PX4_HOME_LAT:-}" ]; then
        home_env=(
            -e "PX4_HOME_LAT=$PX4_HOME_LAT"
            -e "PX4_HOME_LON=$PX4_HOME_LON"
            -e "PX4_HOME_ALT=$PX4_HOME_ALT"
        )
    fi

    log "Running in $PX4_DOCKER_IMAGE"
    docker run --rm "${tty[@]}" \
        --init \
        --network host \
        --user "$(id -u):$(id -g)" \
        -e HOME=/tmp \
        -e CCACHE_DIR="$CCACHE_DIR" \
        -v "$PX4_DIR:$PX4_DIR" \
        -v "$CCACHE_DIR:$CCACHE_DIR" \
        "${home_env[@]}" \
        -w "$PX4_DIR" \
        "$PX4_DOCKER_IMAGE" \
        bash -lc "$1"
}

cmd_setup() {
    need_docker
    clone_repo
    log "Setup complete."
    log "Next:  $0 build   (compile SITL)"
    log "       $0 sim     (build + launch PX4 SITL)"
}

cmd_build() {
    docker_run "make px4_sitl_default"
}

cmd_sim() {
    resolve_sitl_home
    need_docker
    ensure_sitl_ports_free
    log "Launching PX4 SITL airframe '$SITL_AIRFRAME' (no Gazebo)."
    log "SITL origin: $PX4_HOME_LAT, $PX4_HOME_LON, ${PX4_HOME_ALT} m"
    log "MAVLink GCS output is on UDP 18570; QGC can connect on this host or the LAN."
    docker_run "make px4_sitl $SITL_AIRFRAME"
}

cmd_debug() {
    resolve_sitl_home
    need_docker
    ensure_sitl_ports_free

    log "Building SITL and starting gdb."
    log "In gdb: 'run' to start, Ctrl-C to break, 'bt' for a backtrace, 'quit' to exit."
    docker_run "make px4_sitl_default && \
        cd build/px4_sitl_default/src/modules/simulation/simulator_sih && \
        exec env PX4_SIM_MODEL=sihsim_quadx PX4_SIMULATOR=sihsim \
        gdb -q -iex 'set debuginfod enabled off' -iex 'set disable-randomization off' \
        -iex 'handle SIGCONT nostop noprint pass' \
        --args ../../../../bin/px4"
}

cmd_ports() {
    need_docker
    ensure_sitl_ports_free
    log "SITL ports are free."
}

cmd_shell() {
    log "Opening an interactive shell inside the PX4 dev container."
    docker_run "bash"
}

cmd_update() {
    need_docker
    require_checkout
    log "Updating firmware + submodules"
    git -C "$PX4_DIR" fetch --tags
    git -C "$PX4_DIR" pull --ff-only || warn "pull skipped (detached tag?)"
    git -C "$PX4_DIR" submodule update --init --recursive
}

cmd_format() {
    log "Formatting source with PX4's astyle rules (this touches all source files)."
    docker_run "make format"
}

cmd_clean() {
    require_checkout
    log "Removing $PX4_DIR/build"
    rm -rf "$PX4_DIR"/build "$PX4_DIR"/build-*
}

usage() {
    cat <<EOF
PX4 SITL development environment (Docker, $PX4_VERSION)

Layout: $(basename "$0") and PX4-Autopilot/ share the same folder.

  $0 setup    clone firmware if missing and verify docker
  $0 build    compile the SITL binary (px4_sitl_default)
  $0 sim      free stale SITL ports, then build and launch PX4 SITL
                           ($SITL_AIRFRAME, SIH, no Gazebo)
  $0 debug    build SITL and run it under gdb
  $0 ports    check and free the SITL UDP ports
  $0 shell    interactive shell in the dev container
  $0 format   format source with PX4's astyle rules
  $0 update   pull latest firmware + submodules
  $0 clean    delete build output

Environment overrides:
  PX4_DIR           firmware checkout    (default: <script dir>/PX4-Autopilot)
  PX4_VERSION       firmware tag         (default: v1.17.0)
  PX4_DOCKER_IMAGE  dev image            (default: px4-dev-local:\$PX4_VERSION)
  SITL_AIRFRAME     airframe             (default: sihsim_quadx)
  CCACHE_DIR        ccache location       (default: \$HOME/.ccache)
  PX4_HOME_LAT/LON/ALT  SITL world origin
EOF
}

case "${1:-}" in
    setup)  cmd_setup ;;
    build)  cmd_build ;;
    sim|run) cmd_sim ;;
    debug)  cmd_debug ;;
    ports)  cmd_ports ;;
    shell)  cmd_shell ;;
    format) cmd_format ;;
    update) cmd_update ;;
    clean)  cmd_clean ;;
    ""|-h|--help|help) usage ;;
    *) die "unknown command '$1' (try: $0 --help)" ;;
esac
