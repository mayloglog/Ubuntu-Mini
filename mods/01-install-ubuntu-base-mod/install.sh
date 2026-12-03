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
# Standard Ubuntu Live media boots with an initramfs-tools/casper initrd.
# Do NOT install dracut here: it Conflicts with initramfs-tools.
apt install -y --no-install-recommends \
    ubuntu-minimal \
    linux-image-generic \
    initramfs-tools \
    initramfs-tools-core \
    casper \
    distro-info-data \
    lsb-release-minimal \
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

