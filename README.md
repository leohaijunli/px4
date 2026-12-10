# PX4 v1.17.0 development workspace

Build and run **PX4 v1.17.0** on **Ubuntu 24.04 LTS** with Docker. SIH
simulation is included; Gazebo Harmonic is optional.

## Quick start

Use the `setup-v1.17.0` branch in a separate directory from other PX4
releases. If you do not have the branch checked out, use the
[pinned standalone setup](DEVELOPMENT.md#set-up-with-only-one-script).

> Full host setup removes ModemManager and brltty because they can claim USB
> serial ports. If you need either service, install the host dependencies
> separately and run setup with `--skip-host-install`.

From the workspace root, run as a normal user with `sudo` access:

```bash
./setup_px4_dev.sh
```

Setup clones PX4 and its submodules into `PX4-Autopilot/`, builds the
`px4-dev-local:v1.17.0` image, and compiles SITL to verify the setup.

**Log out and back in** to apply the new Docker and USB group memberships.
Return to the workspace root and start the SIH quadrotor:

```bash
./start_sitl.sh sim
```

Press **Ctrl-C** to stop SITL. To connect QGroundControl, listen on UDP
**14550** on this PC or another PC on the same LAN.

## Common tasks

Run commands from the workspace root. Edit firmware in the separate
`PX4-Autopilot/` checkout.

| Goal | Command or instructions |
| --- | --- |
| Compile SITL without launching | `./start_sitl.sh build` |
| Run Gazebo with or without a GUI | [Gazebo Harmonic](DEVELOPMENT.md#gazebo-harmonic) |
| Build or flash flight-controller firmware | [Hardware firmware](DEVELOPMENT.md#hardware-firmware) |
| Debug with VS Code or GDB | [VS Code and debugging](DEVELOPMENT.md#vs-code-and-debugging) |
| Work over SSH or collect logs | [Remote access and logging](DEVELOPMENT.md#remote-access-and-logging) |

See the [development guide](DEVELOPMENT.md#setup-options) for setup options,
host Python, and source maintenance.
