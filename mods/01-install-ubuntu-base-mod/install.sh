#!/bin/bash
set -e                  # exit on error
set -o pipefail         # exit on pipeline error
set -u                  # treat unset variable as error
#==========================
# Install minimal Ubuntu base packages
#==========================

print_ok "Installing the minimal Ubuntu base and Live boot essentials..."
# Keep this payload deliberately small: the generated ISO is an Ubuntu base
# for later Cubic customization, not a branded desktop distribution.
apt install -y --no-install-recommends \
    ubuntu-minimal \
    linux-image-generic \
    dracut \
    dracut-core \
    dracut-install \
    initramfs-tools \
    kmod \
    lvm2 \
    iproute2 \
    netplan.io \
    network-manager \
    ca-certificates \
    gnupg \
    curl \
    wget \
    procps \
    findutils \
    grep \
    sed \
    gawk
judge "Install minimal Ubuntu base"

