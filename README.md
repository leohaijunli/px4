# PX4 development workspace

Docker-based source development for **PX4 v1.17.0**, with built-in
`sihsim_quadx` simulation, hardware firmware build/upload, and VS Code debugging.

## Fresh-PC setup

Use a Linux PC running **Ubuntu 24.04 LTS** (recommended) or Debian, with an
internet connection and a normal user account that can run `sudo`.

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates git
git clone https://github.com/leohaijunli/px4.git ~/px4
cd ~/px4
./setup_px4_dev.sh
```

Run the setup script as your normal user. It requests `sudo` when needed and:

1. Installs Docker, Git, host GDB/C++ headers, and USB/network tools.
2. Configures the `docker`, `dialout`, and `plugdev` groups.
3. Populates missing SITL/firmware scripts, Dockerfile, documentation, and
   `.vscode/` configuration; installs the C/C++ extension if VS Code is available.
4. Clones PX4 `v1.17.0` and its recursive submodules into `PX4-Autopilot/`.
5. Applies the included MAVLink LAN-broadcast patch.
6. Builds and verifies the `px4-dev-local:v1.17.0` development image.
7. Compiles SITL as a smoke test.

**Log out and back in** after the first setup to activate the new groups.
Then start the simulator:

```bash
cd ~/px4
docker info
./start_sitl.sh sim
```

A successful startup prints `Ready for takeoff!`. SIH simulation runs inside
PX4; its GCS link supports QGroundControl on the host or LAN.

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
Rerunning setup reuses existing workspace files and the PX4 checkout.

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
├── Dockerfile            # Ubuntu 24.04 PX4 toolchains and libraries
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
./setup_px4_dev.sh --skip-image-build
./setup_px4_dev.sh --skip-smoke-build
./setup_px4_dev.sh --no-cache
```

Use `PX4_WORKSPACE_REF` to choose the Git ref used to fetch missing workspace
files. `PX4_VERSION`, `PX4_DIR`, `PX4_DOCKER_IMAGE`, and `CCACHE_DIR` customize
the source version, checkout, image, and compiler-cache location. The included
VS Code configuration uses the default `PX4-Autopilot/` checkout location.
