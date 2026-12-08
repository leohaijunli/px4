# PX4 development workspace

Docker-based source development for **PX4 v1.18.0** on **Ubuntu 24.04 LTS**,
with built-in `sihsim_quadx` simulation, optional Gazebo Harmonic, hardware
firmware build/upload, and VS Code debugging.

## Fresh-PC setup

Use an **Ubuntu 24.04 LTS** PC with an internet connection and a normal user
account that can run `sudo`. The Docker toolchain also uses Ubuntu 24.04.

The commands below enable **SIH and Gazebo**. Omit `--gazebo` for a smaller,
SIH-only image. Run the setup script without `sudo`; it requests elevation
only when needed.

> **Host changes:** full setup removes ModemManager (mobile broadband) and
> brltty (Braille support). If you need these services, install the host
> dependencies separately and use `--skip-host-install` instead.

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates git
git clone https://github.com/leohaijunli/px4.git ~/px4
cd ~/px4
./setup_px4_dev.sh --gazebo
```

Run the setup script as your normal user. It requests `sudo` when needed and:

1. Installs Docker, Git, host GDB/C++ headers, and USB/network tools.
2. Configures the `docker`, `dialout`, and `plugdev` groups.
3. Populates missing SITL/firmware scripts, Dockerfile, documentation, and
   `.vscode/` configuration; installs the C/C++ extension if VS Code is available.
4. Clones PX4 `v1.18.0` and its recursive submodules into `PX4-Autopilot/`.
5. Applies the included MAVLink LAN-broadcast patch.
6. Installs or reuses `~/miniconda3`, prepares a `px4` Python 3.12 environment
   with PX4's Python requirements, and initializes conda in `~/.bashrc`.
7. Builds and verifies the `px4-dev-local:v1.18.0` development image on the
   official `px4io/px4-dev:v1.18.0` base; `--gazebo` adds Gazebo Harmonic.
8. Compiles SITL as a smoke test.

**Log out and back in** after the first setup to activate the new groups.
Then verify Docker and choose a feature below:

```bash
cd ~/px4
docker info
```

### Upgrade an existing v1.17 workspace

After updating the workspace scripts, stop any SITL instance using the old
checkout. Setup does not switch an older checkout in place. Move it to a
backup path so its local changes, build outputs, and logs are preserved:

```bash
cd ~/px4
mv -T -- PX4-Autopilot "../PX4-Autopilot-v1.17.0-$(date +%Y%m%d-%H%M%S)"
./setup_px4_dev.sh --skip-host-install --gazebo
```

Omit `--gazebo` for SIH only. The new checkout uses the default path so the
VS Code tasks work without changes. Port any custom source changes separately.

### Start different features

Run these commands from `~/px4`. `start_sitl.sh` automatically activates the
host `px4` Conda environment when installed; Docker supplies the build tools.

| Feature | Command |
|---|---|
| Compile SITL only | `./start_sitl.sh build` |
| SIH quadrotor simulation | `./start_sitl.sh sim` |
| Gazebo X500 with GUI | `./start_sitl.sh gazebo` |
| Gazebo without GUI / over SSH | `HEADLESS=1 ./start_sitl.sh gazebo` |
| Gazebo VTOL model | `./start_sitl.sh gazebo gz_standard_vtol` |
| Gazebo world and simulation speed | `PX4_GZ_WORLD=windy PX4_SIM_SPEED_FACTOR=2 ./start_sitl.sh gazebo` |
| Debug SIH in container GDB | `./start_sitl.sh debug` — enter `run` at the GDB prompt |
| Interactive container shell | `./start_sitl.sh shell` |
| Open VS Code (install it separately) | `code ~/px4` |
| Free ports by stopping this workspace's SITL | `./start_sitl.sh ports` |
| Format all PX4 source files | `./start_sitl.sh format` |
| Remove all build outputs and SITL logs | `./start_sitl.sh clean` |

Run one simulator at a time; **Ctrl-C** stops it. Open QGroundControl on the
host or LAN with UDP port **14550** to connect. Until a ground station connects,
PX4 may report `No connection to the GCS` instead of `Ready for takeoff!`.

For real hardware, select your controller's target before building or uploading:

```bash
./build_firmware.sh list
BOARD=px4_fmu-v6x_default                  # example: Pixhawk 6X; change for your board
./build_firmware.sh build "$BOARD"
./build_firmware.sh devices
./build_firmware.sh upload "$BOARD"        # connect the controller by USB first
```

For an existing workspace whose image lacks Gazebo, enable it once with:

```bash
./setup_px4_dev.sh --gazebo --skip-host-install --skip-conda
```

Keep `--gazebo` on subsequent image rebuilds. See
[DEVELOPMENT.md](DEVELOPMENT.md) for detailed configuration and logging.

### Set up with only one script

`setup_px4_dev.sh` also works when copied by itself. It downloads missing
workspace files from this repository, including `start_sitl.sh`,
`build_firmware.sh`, the Dockerfile, and all five `.vscode/` JSON files.

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl
mkdir -p ~/px4
cd ~/px4
curl -fL https://raw.githubusercontent.com/leohaijunli/px4/main/setup_px4_dev.sh \
    -o setup_px4_dev.sh
chmod +x setup_px4_dev.sh
./setup_px4_dev.sh
```

To populate just the workspace files, use `./setup_px4_dev.sh --files-only`.
Rerunning setup reuses existing workspace files and a checkout based on the
requested PX4 tag.

### Gazebo Harmonic (optional)

The official `px4io/px4-dev:v1.18.0` base image does not include Gazebo.
Enable it during fresh-PC setup with `./setup_px4_dev.sh --gazebo`. To add it
to an already configured workspace, rebuild just the container environment:

```bash
./setup_px4_dev.sh --gazebo --skip-host-install --skip-conda
./start_sitl.sh gazebo                       # X500 quadrotor with GUI
./start_sitl.sh gazebo gz_standard_vtol      # another PX4 Gazebo target
HEADLESS=1 ./start_sitl.sh gazebo             # no GUI, suitable over SSH
PX4_GZ_WORLD=windy ./start_sitl.sh gazebo     # choose a world
```

The optional Docker layer installs Gazebo Harmonic and its build dependencies
from Gazebo's signed package repository; no Gazebo installation is needed on
the host. GUI mode uses the host's `DISPLAY` and X11 authentication (including
XWayland). If `xauth` is missing, install it with `sudo apt-get install xauth`.
With no `DISPLAY`, the script automatically uses headless mode.
`./start_sitl.sh sim` continues to use SIH, without launching Gazebo.
Keep passing `--gazebo` when rebuilding this image; a normal setup rebuild
selects the smaller SIH-only layer again.

### Host Python environment

The Miniconda3 environment is created automatically by `setup_px4_dev.sh`.
`start_sitl.sh` activates it at startup using `MINICONDA_DIR` and
`CONDA_ENV_NAME` (defaults: `~/miniconda3` and `px4`). If setup was run with
`--skip-conda`, the start script warns and continues with Docker only.
Activation inside a script does not change your calling terminal. For
host-side Python tools, open a new Bash terminal and run:

```bash
conda activate px4
```

To activate it in your current terminal:

```bash
source "$HOME/miniconda3/etc/profile.d/conda.sh"
conda activate px4
```

Use this environment for host-side PX4 Python tools. Python and pip come from
`conda-forge`; setup installs `PX4-Autopilot/Tools/setup/requirements.txt` into
the environment with pip. See [DEVELOPMENT.md](DEVELOPMENT.md#host-python-environment)
for environment overrides and rerunning setup.

## VS Code and debugging

Install [Visual Studio Code](https://code.visualstudio.com/) on the host. If it
was installed after setup, install the recommended extension:

```bash
code --install-extension ms-vscode.cpptools
cd ~/px4
code .
```

Open the workspace root containing `start_sitl.sh` and `PX4-Autopilot/`.
The `.vscode/` configuration provides IntelliSense, build/upload tasks, and
**F5 → PX4 SITL (sihsim_quadx)** debugging. F5 uses host GDB and requires a host
runtime compatible with the Ubuntu 24.04 container-built binary.
After enabling Gazebo, the binary also links Gazebo libraries; prefer the
Docker debugger below unless those libraries are installed on the host too.

For an interactive PX4 console with GDB inside Docker:

```bash
./start_sitl.sh debug
# At the (gdb) prompt, enter: run
```

## Remote access and logging

This workspace supports remote development and telemetry/log collection:

| Goal | Method |
|---|---|
| Remote terminal or IDE | SSH or VS Code Remote-SSH into the PX4 development PC |
| Record received MAVLink telemetry (`.tlog`) | QGroundControl on another PC on the same LAN, listening on UDP `14550` |
| Collect full PX4 logs (`.ulg`) | Copy SITL's `PX4-Autopilot/build/px4_sitl_default/rootfs/log/` over SSH, or download hardware logs through QGroundControl |
| Stream full ULog data live | Request ULog streaming from QGroundControl or PX4's `Tools/mavlink_ulog_streaming.py`, with MAVLink 2 and the MAVLink logging backend enabled |

The setup patch enables LAN broadcast from SITL's GCS link (local UDP `18570`
to remote UDP `14550`). For a different network, use a routed/VPN connection
and an explicit MAVLink destination IP. See
[remote setup and logging instructions](DEVELOPMENT.md#remote-access-and-logging)
for SSH, persistent sessions, and log retrieval.

## Hardware firmware

Find the target for your actual flight controller:

```bash
./build_firmware.sh list
```

Example for a **Pixhawk 6X**; change `BOARD` to match your hardware:

```bash
BOARD=px4_fmu-v6x_default
./build_firmware.sh build "$BOARD"
./build_firmware.sh devices
# Connect the controller by USB, then:
./build_firmware.sh upload "$BOARD"
```

You can also build that target during initial setup:

```bash
./setup_px4_dev.sh --board "$BOARD"
```

Firmware artifacts are written to `PX4-Autopilot/build/<target>/` as `.px4`,
`.bin`, and `.elf` files. See [DEVELOPMENT.md](DEVELOPMENT.md) for port selection,
supported board examples, custom modules, uORB topics, parameters, and debugging.

## Workspace layout

```text
px4/
├── setup_px4_dev.sh       # full bootstrap; can be copied by itself
├── Dockerfile            # official PX4 toolchain image + USB utilities
├── start_sitl.sh          # build, simulate, debug, inspect ports
├── build_firmware.sh      # hardware build, upload, device inspection
├── apply_px4_patches.sh   # idempotent source-patch application
├── patches/              # reproducible workspace-specific PX4 changes
├── .vscode/              # IntelliSense, tasks, F5 configuration
├── DEVELOPMENT.md        # detailed development instructions
└── PX4-Autopilot/         # separate firmware Git checkout created by setup
```

Edit source under `PX4-Autopilot/`, then rebuild with `./start_sitl.sh build`
or `./build_firmware.sh build <target>`. Keep custom PX4 changes in your firmware
fork or export them to `patches/`; the outer workspace repository tracks the
bootstrap and patch files. Patches are applied in filename order by setup.

Build directories contain absolute paths. On a new machine, let setup create
the checkout and fresh build outputs. If you move an existing built checkout,
`./start_sitl.sh clean` removes **all** PX4 build outputs before rebuilding.

## Useful setup options

```bash
./setup_px4_dev.sh --help
./setup_px4_dev.sh --files-only
./setup_px4_dev.sh --skip-host-install
./setup_px4_dev.sh --skip-conda
./setup_px4_dev.sh --skip-image-build
./setup_px4_dev.sh --skip-smoke-build
./setup_px4_dev.sh --gazebo
./setup_px4_dev.sh --no-cache
```

Use `PX4_WORKSPACE_REF` to choose the Git ref used to fetch missing workspace
files. `PX4_VERSION`, `PX4_DIR`, `PX4_DOCKER_IMAGE`, `PX4_BASE_IMAGE`, and
`CCACHE_DIR` customize the source version, checkout, local image tag, official
PX4 base image, and compiler-cache location. If you select another source
version, check that the workspace patches still apply. The included VS Code
configuration uses the default `PX4-Autopilot/` checkout location.
