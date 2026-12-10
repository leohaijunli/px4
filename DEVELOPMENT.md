# PX4 development guide

Start with the [README quick start](README.md#quick-start). Run the commands
below from the workspace root (`~/px4`) unless noted otherwise.

## Setup options

Use `./setup_px4_dev.sh --help` for the full list. Common options:

| Option | Use when |
| --- | --- |
| `--skip-host-install` | Docker and the host dependencies are already installed. |
| `--skip-conda` | You do not need to install or update host Python. |
| `--skip-image-build` | The local development image already exists. |
| `--skip-smoke-build` | You do not want to compile SITL during setup. |
| `--board TARGET` | You also want to compile a specific hardware target during setup. |

Setup reuses a checkout based on the requested PX4 tag. If setup rejects a
different release, keep that checkout intact and use a separate workspace.
If you set `PX4_DIR` instead, use the same value across the workspace scripts.
The checked-in VS Code configuration expects `PX4-Autopilot/`.

### Set up with only one script

If you prefer not to clone the workspace repository, download the setup
script. It fetches the missing workspace files before provisioning PX4.

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl
mkdir -p ~/px4
cd ~/px4
curl -fsSL https://raw.githubusercontent.com/leohaijunli/px4/main/setup_px4_dev.sh \
    -o setup_px4_dev.sh
chmod +x setup_px4_dev.sh
./setup_px4_dev.sh
```

Use `--files-only` to fetch just the workspace files without provisioning PX4.
Use `PX4_WORKSPACE_REF` to pin helper downloads to a specific tag or commit.

## Gazebo Harmonic

Add `--gazebo` to the initial setup command, or rebuild the Docker image for
an existing workspace without reinstalling host packages or Python:

```bash
./setup_px4_dev.sh --gazebo --skip-host-install --skip-conda
```

Choose one launch command:

```bash
./start_sitl.sh gazebo                   # Default X500
HEADLESS=1 ./start_sitl.sh gazebo         # Headless X500
./start_sitl.sh gazebo gz_standard_vtol   # Another model
PX4_GZ_WORLD=windy PX4_SIM_SPEED_FACTOR=2 ./start_sitl.sh gazebo
```

Without `DISPLAY`, Gazebo starts headless. For a GUI, run from an X11/XWayland
session with a readable Xauthority file and `xauth` (`sudo apt-get install -y xauth`
if missing). For graphics issues, prepend `LIBGL_ALWAYS_SOFTWARE=1` to the
launch command.

Keep passing `--gazebo` when rebuilding the image. See
[PX4's Gazebo guide](https://docs.px4.io/v1.18/en/sim_gazebo_gz/) for supported
models and worlds.

## Hardware firmware

List targets and select the one that matches your flight controller:

```bash
./build_firmware.sh list
BOARD=px4_fmu-v6x_default   # Example: Pixhawk 6X. Change for your board.
./build_firmware.sh build "$BOARD"
```

Find the `.px4` upload package and other build artifacts under
`PX4-Autopilot/build/<target>/`.

To flash through the PX4 serial bootloader, connect the controller by USB
and close QGroundControl to free the serial port. In the same shell:

```bash
./build_firmware.sh devices
./build_firmware.sh upload "$BOARD"
```

`upload` builds first, then flashes from a USB-enabled privileged container.
If port detection fails, add `--port /dev/ttyACM0` (replace it with the port
shown by `devices`). If your board uses DFU instead, follow its DFU procedure.

### Bartington F32 on FMUv6X

The standard setup leaves the optional F32 receiver and ULog patches
unapplied. With PX4 v1.18.0 in `PX4-Autopilot/`, run
`./apply-bartington-f32-patch.sh --check` to check without changing source.
On Ubuntu, `./setup-build-px4-v6x.sh` applies the patches, installs missing
native tools if needed, and builds an FMUv6X `.px4` without flashing by default.
Set `PX4_REPO` if the PX4 checkout is in a different location.

## VS Code and debugging

Open the workspace with `code .`. If the C/C++ extension is missing, run
`code --install-extension ms-vscode.cpptools`.

- Run **PX4: Build SITL** from **Terminal → Run Task** to build and generate
  `compile_commands.json` for IntelliSense.
- Press **F5** and choose **PX4 SITL (sihsim_quadx)**. This prepares the build
  and launches the host's GDB. If you skipped host setup, install `gdb` and
  `build-essential` on the host.

If the host cannot run the container-built binary (for example, missing
Gazebo libraries), debug SIH inside Docker instead:

```bash
./start_sitl.sh debug
```

At the GDB prompt, type `run`. If a stale SITL instance blocks launch,
`./start_sitl.sh ports` checks the ports and can stop stale PX4 processes.

## Host Python environment

Unless you pass `--skip-conda`, setup prepares a Python 3.12 environment named
`px4` under `~/miniconda3`, with PX4's Python requirements. It is for tools
you run on the host; Docker builds do not depend on it.

```bash
source "$HOME/miniconda3/etc/profile.d/conda.sh"  # Only if Conda isn't loaded yet
conda activate px4
```

Use the same `MINICONDA_DIR` and `CONDA_ENV_NAME` overrides for setup and SITL
if you change either default. `start_sitl.sh` activates the environment for
its own commands, not for the shell you launched it from.

## Remote access and logging

To enable SSH and install `tmux`, run on the Ubuntu host:

```bash
sudo apt-get install -y openssh-server tmux
sudo systemctl enable --now ssh
```

Connect with `ssh USER@PX4_HOST` and run `tmux new -s px4` before starting
SITL in `~/px4`. Detach with **Ctrl-B**, then **D**; resume with
`tmux attach -t px4`. For remote editing, open `~/px4` on the host through
VS Code Remote - SSH.

| Log type | How to collect it |
| --- | --- |
| MAVLink telemetry (`.tlog`) | Enable telemetry logging in QGroundControl on the receiving PC. |
| Full PX4 ULog (`.ulg`) | Copy the SITL log directory after stopping SITL. For hardware, download the SD card logs with QGroundControl. |

SITL broadcasts from UDP `18570` to QGroundControl on UDP `14550`. Allow the
receiving port through the firewall. For a routed network or VPN, configure
an explicit MAVLink destination IP; LAN broadcasts do not cross routers.

In the PX4 console (`pxh>`), use `logger status` to check recording or
`logger on` to start recording without arming. From the client PC, copy the
completed SITL logs with:

```bash
scp -r USER@PX4_HOST:~/px4/PX4-Autopilot/build/px4_sitl_default/rootfs/log ./px4-logs
```

For live ULog streaming, set `MAV_PROTO_VER=2` and `SDLOG_BACKEND=3`, restart
PX4, and request streaming from QGroundControl or
`PX4-Autopilot/Tools/mavlink_ulog_streaming.py`. See the
[PX4 logging guide](https://docs.px4.io/v1.18/en/dev_log/logging).

## Source changes and rebuilds

Before editing firmware, create a branch with
`git -C PX4-Autopilot switch -c my-feature`. To share workspace-specific
changes, export them to `patches/`; setup applies patches in filename order.
`./start_sitl.sh update` uses a fast-forward-only pull; it does not switch
the checkout to a new release tag.

| Task | Command |
| --- | --- |
| Open the development container | `./start_sitl.sh shell` (then `make tests` to run PX4 tests) |
| Format PX4 source | `./start_sitl.sh format` (changes source files) |
| Rebuild after moving a checkout | Back up logs and artifacts, then run `./start_sitl.sh clean` followed by `./start_sitl.sh build`. CMake caches absolute paths; `clean` removes all build outputs. |
| Clean only one hardware target | `./build_firmware.sh clean <target>` |

For changes to PX4 itself, see the v1.18 references for
[modules](https://docs.px4.io/v1.18/en/modules/module_template),
[uORB topics](https://docs.px4.io/v1.18/en/middleware/uorb), and
[parameters](https://docs.px4.io/v1.18/en/advanced/parameters_and_configurations).
