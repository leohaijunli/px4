# syntax=docker/dockerfile:1

# Local PX4 v1.17 development image.
#
# This image intentionally excludes Gazebo: the workspace uses PX4's built-in
# SIH simulator. It includes the native SITL toolchain, NuttX/ARM firmware
# toolchain, Python build dependencies, debuggers, formatters, and USB/DFU
# utilities needed by build_firmware.sh.

ARG UBUNTU_VERSION=24.04
FROM ubuntu:${UBUNTU_VERSION}

ARG PX4_VERSION=v1.17.0

LABEL org.opencontainers.image.title="Local PX4 development environment"
LABEL org.opencontainers.image.description="PX4 SITL and NuttX firmware toolchain"
LABEL org.opencontainers.image.version="${PX4_VERSION}"

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    TZ=Etc/UTC \
    RUNS_IN_DOCKER=true \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    CCACHE_DIR=/ccache

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Bootstrap Git, then use the dependency installer from the exact PX4 release.
# It installs the supported compiler/build stack, Python packages, code-quality
# tools, gdb, and the NuttX ARM embedded toolchain. --no-sim-tools omits Gazebo
# and GUI dependencies; SIH SITL still builds and runs normally.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates git \
    && git clone --depth 1 --branch "${PX4_VERSION}" \
        https://github.com/PX4/PX4-Autopilot.git /tmp/PX4-Autopilot \
    && bash /tmp/PX4-Autopilot/Tools/setup/ubuntu.sh --no-sim-tools \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        bc \
        dfu-util \
        iproute2 \
        lsof \
        procps \
        usbutils \
    && git config --system --add safe.directory '*' \
    && rm -rf \
        /tmp/PX4-Autopilot \
        /root/.cache/pip \
        /var/lib/apt/lists/*

# PX4's installer places the Xtensa toolchain here for boards that need it.
ENV PATH="${PATH}:/opt/xtensa-esp-elf/bin"

WORKDIR /workspace

CMD ["/bin/bash"]
