# PX4 development workspace

Build and run **PX4 v1.18.0** on **Ubuntu 24.04 LTS**. Docker provides the
toolchain for SITL and flight-controller firmware. SIH simulation is included;
Gazebo Harmonic is optional.

## Quick start

Use a normal user account with `sudo` access. Do not run the setup script
with `sudo`.

> Full host setup removes ModemManager and brltty because they can claim USB
> serial ports. If you need either service, install the host dependencies
> separately and run setup with `--skip-host-install`.

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates git
git clone https://github.com/leohaijunli/px4.git ~/px4
cd ~/px4
./setup_px4_dev.sh
```

Setup clones PX4 and its submodules into `PX4-Autopilot/`, builds the
`px4-dev-local:v1.18.0` image, and compiles SITL to verify the setup.

**Log out and back in** to apply the new Docker and USB group memberships.
Then start the SIH quadrotor:

```bash
cd ~/px4
./start_sitl.sh sim
```

Press **Ctrl-C** to stop SITL. To connect QGroundControl, listen on UDP
**14550** on this PC or another PC on the same LAN.

## Common tasks

Run commands from `~/px4`. Edit firmware in the separate `PX4-Autopilot/`
checkout.

| Goal | Command or instructions |
| --- | --- |
| Compile SITL without launching | `./start_sitl.sh build` |
| Run Gazebo with or without a GUI | [Gazebo Harmonic](DEVELOPMENT.md#gazebo-harmonic) |
| Build or flash flight-controller firmware | [Hardware firmware](DEVELOPMENT.md#hardware-firmware) |
| Debug with VS Code or GDB | [VS Code and debugging](DEVELOPMENT.md#vs-code-and-debugging) |
| Work over SSH or collect logs | [Remote access and logging](DEVELOPMENT.md#remote-access-and-logging) |

See the [development guide](DEVELOPMENT.md#setup-options) for setup options,
host Python, and source maintenance.
