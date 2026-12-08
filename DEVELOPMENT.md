# PX4 development guide

This folder is a Docker-based development environment for PX4 v1.18.0 SITL and
hardware firmware on Ubuntu 24.04 LTS.

```
~/px4/
├── setup_px4_dev.sh       # single-file clean-host bootstrap
├── Dockerfile            # official px4io/px4-dev base + USB utilities
├── start_sitl.sh          # SITL build / run / debug wrapper
├── build_firmware.sh      # real-hardware build / upload wrapper
├── apply_px4_patches.sh   # apply workspace-specific source patches
├── patches/              # MAVLink LAN-broadcast patch and custom changes
├── PX4-Autopilot/         # firmware source (edit this)
│   └── build/
└── .vscode/               # IntelliSense, tasks, gdb launch
```

The source is bind-mounted into the Docker container at the same absolute
path, so edits on the host are visible immediately and build artifacts stay
on the host. The container runs as your UID/GID, so files do not become
root-owned.

## Build the complete environment from scratch

On a fresh Ubuntu 24.04 LTS PC, clone this repository and run setup as your
normal user:

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates git
git clone https://github.com/leohaijunli/px4.git ~/px4
cd ~/px4
./setup_px4_dev.sh
```

You can also copy **only `setup_px4_dev.sh`** into the destination workspace,
make it executable with `chmod +x setup_px4_dev.sh`, and run it. Setup downloads
the missing Dockerfile, helper scripts (including `start_sitl.sh`), source
patches, documentation, and `.vscode/` files from this repository. Use
`--files-only` to populate those files separately; this mode requires `curl`.
See [README.md](README.md#set-up-with-only-one-script) for the download commands.

The bootstrap is idempotent and performs the complete setup:

1. Installs host requirements: Docker, Git, GDB, C/C++ headers, USB tools,
   `iproute2`, and `lsof`.
2. Adds the user to `docker`, `dialout`, and `plugdev`.
3. Populates missing workspace files and installs `ms-vscode.cpptools` when
   VS Code is already installed.
4. Clones PX4 `v1.18.0` with all Git submodules, or reuses a checkout based on
   that tag. See the [upgrade instructions](README.md#upgrade-an-existing-v117-workspace)
   if you have an older checkout.
5. Applies `patches/*.patch` in filename order, skipping already-applied patches.
   The included patch enables MAVLink LAN broadcast for the SITL GCS link.
6. Installs or reuses `~/miniconda3`, prepares a `px4` Python 3.12 environment
   with PX4's Python requirements, and runs `conda init bash`.
7. Builds `px4-dev-local:v1.18.0` from the root `Dockerfile` on top of the
   official `px4io/px4-dev:v1.18.0` image.
8. Verifies GCC, `arm-none-eabi-gcc`, CMake, Ninja, gdb, `dfu-util`, and the
   essential Python modules.
9. Compiles `px4_sitl_default` as an end-to-end smoke test.

Build a hardware target during setup as an additional test. This example is
for a Pixhawk 6X; use the target for your actual controller:

```bash
./setup_px4_dev.sh --board px4_fmu-v6x_default
```

The image starts from PX4's official `px4io/px4-dev:v1.18.0` development image,
which already contains the native/SITL build tools, the NuttX ARM
cross-compiler and libraries, Python build dependencies, gdb, and the
formatters/static-analysis tools. The workspace `Dockerfile` adds USB tools,
debuggers, and small utilities used by `build_firmware.sh`. Gazebo is omitted
by default; `--gazebo` adds Harmonic and its build dependencies from Gazebo's
signed package repository, leaving the host free of simulator packages.

Override the base with `PX4_BASE_IMAGE` (for example a newer PX4 release
tag) and the local tag with `PX4_DOCKER_IMAGE`.

Useful bootstrap options:

```bash
./setup_px4_dev.sh --help
./setup_px4_dev.sh --files-only         # populate scripts and .vscode/ only
./setup_px4_dev.sh --skip-host-install  # host packages already installed
./setup_px4_dev.sh --skip-conda         # skip the host Python environment
./setup_px4_dev.sh --skip-image-build   # reuse existing local image
./setup_px4_dev.sh --skip-smoke-build   # skip the SITL compile
./setup_px4_dev.sh --gazebo             # include Gazebo Harmonic in Docker
./setup_px4_dev.sh --no-cache           # rebuild every image layer
```

After the first setup, log out and back in once to activate the new Docker and
USB groups. Then start SITL:

```bash
cd ~/px4
./start_sitl.sh sim
```

Successful startup prints `Ready for takeoff!`.

## Host Python environment

`setup_px4_dev.sh` installs Miniconda3 in `$HOME/miniconda3` on Linux x86_64 or
ARM64 if it is missing, then creates the `px4` environment under
`$HOME/miniconda3/envs/px4`. It provisions Python 3.12 and pip from `conda-forge`,
installs `PX4-Autopilot/Tools/setup/requirements.txt` after the source checkout,
and verifies the essential Python imports.

`start_sitl.sh` activates this host environment before dispatching its command.
It uses the same `MINICONDA_DIR` and `CONDA_ENV_NAME` overrides as setup; it
does not install Python into the container or pass the host Python `PATH` to
Docker. If the environment is absent, it warns and preserves Docker-only use.
This activation is confined to the script's process, not the calling terminal.

Setup runs `conda init bash` to configure `~/.bashrc`. In a new Bash terminal:

```bash
conda activate px4
python --version
# Run host-side PX4 Python tools here.
conda deactivate
```

To use it immediately in the terminal that ran setup, first run
`source "$HOME/miniconda3/etc/profile.d/conda.sh"`, then `conda activate px4`.

Environment overrides:

| Variable | Default | Purpose |
|---|---|---|
| `MINICONDA_DIR` | `$HOME/miniconda3` | Absolute Miniconda3 install path |
| `CONDA_ENV_NAME` | `px4` | Environment name under `$MINICONDA_DIR/envs/` |
| `CONDA_PYTHON_VERSION` | `3.12` | Python version to provision |

For example:

```bash
CONDA_ENV_NAME=px4-dev CONDA_PYTHON_VERSION=3.12 ./setup_px4_dev.sh
```

Use the chosen install path and environment name in activation commands when
overriding these defaults. Rerunning setup reuses Miniconda3 and the existing
environment, ensures the requested Python version and pip are installed, and
reinstalls any missing PX4 requirements. `--skip-conda` skips this step;
`--files-only` only populates workspace files. `--skip-host-install` skips apt
packages but still prepares the conda environment.

## Daily workflow

```bash
cd ~/px4

# Edit files under PX4-Autopilot/ with any editor.
# Incremental compile (ccache enabled):
./start_sitl.sh build

# Rebuild if needed and run SITL (also frees stale SITL ports):
./start_sitl.sh sim
```

`sim` runs `make px4_sitl sihsim_quadx`, so changed source files are rebuilt
before launch. Use `build` when you only want compile errors without starting
the simulator.

Other commands:

| Command | Purpose |
|---|---|
| `./start_sitl.sh debug` | Build and run SITL under gdb inside the container (interactive `pxh>` works) |
| `./start_sitl.sh ports` | Check and free the SITL UDP ports |
| `./start_sitl.sh gazebo [target]` | Build and run Gazebo Harmonic (default: `gz_x500`) |
| `./start_sitl.sh shell` | Shell inside the dev container (run `make`, `git`, tests, etc.) |
| `./start_sitl.sh format` | Format source with PX4's astyle rules |
| `./start_sitl.sh clean` | Delete `PX4-Autopilot/build` (needed after moving this folder) |
| `./start_sitl.sh update` | Fetch/pull firmware and submodules |

### Gazebo Harmonic

Enable Gazebo during initial setup with `./setup_px4_dev.sh --gazebo`, or
rebuild an existing development image without changing host packages/Python:

```bash
./setup_px4_dev.sh --gazebo --skip-host-install --skip-conda
./start_sitl.sh gazebo
./start_sitl.sh gazebo gz_x500_depth
HEADLESS=1 ./start_sitl.sh gazebo
PX4_GZ_WORLD=windy PX4_SIM_SPEED_FACTOR=2 ./start_sitl.sh gazebo
```

Use PX4's `gz_` targets, not Gazebo Classic targets. `GAZEBO_TARGET` changes
the default target. The runner checks that the container contains Gazebo
before releasing occupied SITL ports, and reconfigures an existing SIH-only
CMake cache without deleting build outputs.

GUI mode forwards X11/XWayland's `DISPLAY` using a temporary authentication
cookie, without `xhost +` or a privileged container. Install host `xauth` if
needed (`sudo apt-get install xauth`). Linux `/dev/dri` render devices and
their groups are passed through when present. For graphics-driver problems,
try `LIBGL_ALWAYS_SOFTWARE=1 ./start_sitl.sh gazebo`. No `DISPLAY` automatically
selects headless mode. Headless camera/LIDAR models may still need rendering.
Use `--gazebo` on subsequent setup rebuilds too: the choice is per invocation,
and rebuilding the same image tag without it selects the SIH-only layer.

Gazebo-enabled binaries link libraries supplied by the container; use
`./start_sitl.sh debug` for container GDB. Host-GDB F5 also requires those
libraries on the host. See PX4's
[Gazebo guide](https://docs.px4.io/v1.18/en/sim_gazebo_gz/) for models and worlds.

## Building firmware for a real flight controller

Use `build_firmware.sh` for hardware targets. It validates the target against
`PX4-Autopilot/boards/**/*.px4board`, builds with the same Docker toolchain,
and can upload through the PX4 serial bootloader.

A board target is required, so the script cannot accidentally flash a different
controller. The trailing `_default` is optional:

```bash
cd ~/px4

./build_firmware.sh list px4_fmu-v6      # find targets
./build_firmware.sh build px4_fmu-v6x    # compile only
./build_firmware.sh upload px4_fmu-v6x   # build + upload over USB
./build_firmware.sh flash px4_fmu-v6x    # same as upload
```

Or set a default target for the current shell:

```bash
export PX4_BOARD=px4_fmu-v6x_default
./build_firmware.sh build
./build_firmware.sh upload
```

Common targets:

| Flight controller | Target |
|---|---|
| Pixhawk 6X | `px4_fmu-v6x_default` |
| Pixhawk 6C | `px4_fmu-v6c_default` |
| Pixhawk 5X | `px4_fmu-v5x_default` |
| Pixhawk 4 / FMUv5 | `px4_fmu-v5_default` |
| Holybro Kakute H7 | `holybro_kakuteh7_default` |

Use `./build_firmware.sh devices` to inspect the serial ports, by-id links,
group membership, and PX4-like USB devices. If auto-detection fails:

```bash
./build_firmware.sh upload px4_fmu-v6x --port /dev/ttyACM0
```

Artifacts are written to `PX4-Autopilot/build/<target>/`:

- `<target>.px4` - upload package
- `<target>.bin` - raw firmware image
- `<target>.elf` - ELF with debug symbols

The build runs in the normal unprivileged container. Upload runs in a separate
privileged container with `/dev` mounted so the bootloader is visible, and adds
your host `dialout`/`plugdev` groups so the container user can open the port.
Close QGroundControl or anything else holding the flight controller's serial
port before uploading.

This workflow uses PX4's serial bootloader. Boards that require DFU flashing
need `dfu-util` and the board-specific DFU procedure instead.

## VS Code

Install [Visual Studio Code](https://code.visualstudio.com/) on the host.
Setup installs the recommended extension automatically when `code` is
available. If VS Code was installed later, run:

```bash
code --install-extension ms-vscode.cpptools
```

Then open the workspace root with `code ~/px4`. The checked-in configuration
provides:

- **IntelliSense** from
  `PX4-Autopilot/build/px4_sitl_default/compile_commands.json` (C++17, C11).
- **Tasks** (`Terminal -> Run Task`):
  - `PX4: Build SITL`
  - `PX4: Run SITL`
  - `PX4: Debug SITL (terminal gdb)`
  - `PX4: Free SITL Ports`
  - `PX4: Build firmware`
  - `PX4: Upload firmware`
  - `PX4: List firmware boards`
  - `PX4: Firmware USB devices`
  - `PX4: Format (astyle)`
  - `PX4: Clean`
- **F5 launch**: `PX4 SITL (sihsim_quadx)`. It first runs
  `PX4: Prepare debug` (incremental build + port check), then starts the
  debugger with the `sihsim_quadx` model.

F5 runs the container-built binary with the host `gdb`, which setup installs.
The host runtime must be compatible with the Ubuntu 24.04 image; Ubuntu 24.04
is the recommended host for F5. If using `--skip-host-install`, install `gdb`
and `build-essential` on the host for debugging and IntelliSense.

F5 provides breakpoints, stepping, and variable watches. For an interactive
PX4 `pxh>` console while debugging, use:

```bash
./start_sitl.sh debug
```

That runs `gdb` inside the container with the full toolchain and a live shell.

After adding new source files or a new module, CMake reconfigures on the next
build and `compile_commands.json` is regenerated. If IntelliSense looks stale,
run `PX4: Build SITL`, then reload the VS Code window.

## Remote access and logging

### Remote login and VS Code

On the PX4 development PC, enable SSH and install a persistent terminal:

```bash
sudo apt-get install -y openssh-server tmux
sudo systemctl enable --now ssh
```

Connect from your other PC using the development PC's username and address:

```bash
ssh USER@PX4_HOST
tmux new -s px4
cd ~/px4
./start_sitl.sh sim
```

Detach with **Ctrl-B, then D** to keep SITL running after the SSH connection
ends. Reconnect with SSH and `tmux attach -t px4`.

For the IDE, install **Remote - SSH** (`ms-vscode-remote.remote-ssh`) in VS Code
on the client PC, connect to `USER@PX4_HOST`, and open `~/px4` on that host.
Install the C/C++ extension on the SSH host when prompted. The workspace's
build and debug tasks then execute on the PX4 PC.

### Remote telemetry recording

1. Run `./start_sitl.sh sim` on the PX4 PC.
2. On another PC on the same LAN, open QGroundControl with a UDP connection
   listening on port **14550**.
3. Enable/save MAVLink telemetry logs in QGroundControl to record `.tlog` files
   on the receiving PC.

The included patch enables MAVLink broadcast on the GCS link. PX4's local
port is **18570** and the receiver's port is **14550**. With host firewalls,
allow inbound UDP `14550` on the receiver and reply traffic to UDP `18570` on
the PX4 host. Wi-Fi client isolation must allow communication between the PCs.
For a routed or VPN connection, configure an explicit MAVLink destination IP;
LAN broadcasts stay on their local network.

### Full PX4 ULog files

PX4's logger records internal uORB topics in `.ulg` files. Check the logger
from the PX4 `pxh>` console and request immediate logging:

```text
logger status
logger on
```

`logger off` returns to the configured automatic logging behavior. Use
`logger status` to check whether the file is still being written; shutting
down SITL closes the current log. Copy completed SITL logs from your other PC:

```bash
scp -r USER@PX4_HOST:~/px4/PX4-Autopilot/build/px4_sitl_default/rootfs/log ./px4-logs
```

On hardware, the logs live on the controller's SD card and can be downloaded
with QGroundControl's log-download tool.

Live **ULog streaming** is also supported by QGroundControl and
`PX4-Autopilot/Tools/mavlink_ulog_streaming.py`. The receiving client must
request the stream. Enable MAVLink 2 (`MAV_PROTO_VER=2`) and the MAVLink logging
backend (`SDLOG_BACKEND=3` enables both file and MAVLink logging; restart PX4
after changing the backend). Budget at least roughly **50 KB/s** for the
default topic set; one client can request ULog streaming at a time.

For background and topic selection, see the
[PX4 v1.18 logging guide](https://github.com/PX4/PX4-Autopilot/blob/v1.18.0/docs/en/dev_log/logging.md).

## Adding a custom module

A module lives in `PX4-Autopilot/src/modules/<name>/` and needs three pieces:
`Kconfig`, `CMakeLists.txt`, and the implementation. `src/modules/payload_deliverer`
is a good current reference (ModuleBase + ModuleParams + `module.yaml`).

### 1. Kconfig

`PX4-Autopilot/src/modules/my_module/Kconfig`:

```kconfig
menuconfig MODULES_MY_MODULE
	bool "my_module"
	default n
	---help---
		Enable my_module
```

### 2. CMakeLists.txt

```cmake
px4_add_module(
	MODULE modules__my_module
	MAIN my_module
	SRCS
		my_module.cpp
	MODULE_CONFIG
		module.yaml
	DEPENDS
	)
```

- `MAIN my_module` defines the shell command name (`my_module start`).
- `MODULE_CONFIG module.yaml` is only needed when the module has parameters.
- Add libraries to `DEPENDS` when using them (for example `px4_work_queue`).

### 3. Enable it for SITL

Add to `PX4-Autopilot/boards/px4/sitl/default.px4board`:

```
CONFIG_MODULES_MY_MODULE=y
```

Then rebuild:

```bash
./start_sitl.sh build
```

The command is available in the running SITL shell:

```
pxh> my_module start
pxh> my_module status
```

To start it automatically on every SITL boot, add `my_module start` to the
relevant startup script (`ROMFS/px4fmu_common/init.d-posix/rcS` or an
airframe-specific `rc.*_apps`).

## Adding a uORB topic

1. Create `PX4-Autopilot/msg/MyTopic.msg`:

```
uint64 timestamp        # time since system start (microseconds)
float32 value
```

2. Add `MyTopic.msg` to the `msg_files` list in
   `PX4-Autopilot/msg/CMakeLists.txt`.
3. Rebuild. The generated header is
   `build/px4_sitl_default/uORB/topics/MyTopic.h` (include it as
   `<uORB/topics/MyTopic.h>`).
4. Publish/subscribe with `uORB::Publication<MyTopic>` and
   `uORB::Subscription`.
5. Inspect it at runtime:

```
pxh> listener MyTopic
pxh> uorb top MyTopic
```

## Adding parameters

Use a `module.yaml` next to the module and reference it with
`MODULE_CONFIG module.yaml` in `CMakeLists.txt`:

```yaml
module_name: my_module

parameters:
    - group: My Module
      definitions:
        MY_GAIN:
            description:
                short: Example gain
            type: float
            min: 0.0
            max: 10.0
            default: 1.0
```

After rebuilding, the parameter is available as `PARAM_MY_GAIN` in code and:

```
pxh> param show MY_GAIN
pxh> param set MY_GAIN 2.5
```

Older modules use `*_params.c` files instead. Do not mix the two styles in one
module.

## Keeping custom features across updates

`PX4-Autopilot/` is a separate Git checkout created by setup. Save source
changes in your PX4 fork or as numbered patches in the workspace's `patches/`
directory. Additional patches should apply after the existing ones. The
outer repository versions the development tools and source patches.

`update` runs `git pull --ff-only`, which will not overwrite local commits.
Use a branch for your work:

```bash
git -C PX4-Autopilot switch -c my-feature
git -C PX4-Autopilot add -A
git -C PX4-Autopilot commit -m "My custom feature"
```

To update later:

```bash
git -C PX4-Autopilot fetch --tags
git -C PX4-Autopilot rebase v1.18.0   # or your chosen upstream tag
```

Commit before large refactors, and keep custom code in separate module
directories where possible; this makes rebasing much easier.

## Rebuild from scratch

```bash
./start_sitl.sh clean
./start_sitl.sh build
```

`clean` is required if you move a built checkout to a different path, because
the CMake cache stores absolute paths. It removes all PX4 build outputs,
including hardware firmware builds. `./build_firmware.sh clean <target>`
removes only one hardware target.

## Quick debugging notes

- Breakpoints work in any file compiled into `bin/px4`; the binary is built
  with debug info and is not stripped.
- Source paths in the binary match the host paths, so VS Code resolves them
  directly.
- If SITL fails to start, run `./start_sitl.sh ports` to see whether a stale
  process or container owns one of `18570 14580 14280 13030 19450`.
- Use `./start_sitl.sh shell`, then `make tests` inside the container for the
  PX4 unit test suite.
