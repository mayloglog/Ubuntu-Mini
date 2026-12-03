#!/bin/bash

#=================================================
#           PLEASE READ THIS BEFORE EDITING
#=================================================
# Build configuration for a minimal Ubuntu Live base intended for Cubic.
# This file is sourced by build.sh and should not be executed directly.
# Run `make customize` to set the system name, version and custom APT server
# through a terminal dialog. Manual edits are still supported.

#==========================
# Builder Environment Variables
#==========================
export DEBIAN_FRONTEND=noninteractive
SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
export SCRIPT_DIR

# The build environment itself stays deterministic and English.
export LC_ALL=en_US.UTF-8
export LANG=en_US.UTF-8
export LANGUAGE=en_US:en

#==========================
# OS system information
#==========================

# Ubuntu release codename to debootstrap and build against.
# Confirm the codename at https://ubuntu.com/about/release-cycle
# Examples: jammy noble oracular plucky questing resolute tenacious
# `make customize` sets this interactively.
export TARGET_UBUNTU_VERSION="resolute"

# Set to 1 to build a different Ubuntu release than the host runs, e.g. a
# Linux Mint based on noble producing a tenacious ISO. Keep 0 for the safe
# default, where host and target codenames must match.
export ALLOW_CROSS_VERSION_BUILD="0"

# Ubuntu mirror used by debootstrap and the Live rootfs.
# `make customize` writes the Ubuntu mirror URL here when you choose the
# "Ubuntu mirror" server type; the official Ubuntu keyring signs these repos.
export APT_SOURCE="http://archive.ubuntu.com/ubuntu/"

# Lowercase system name. Also used as the ISO search file and hostname.
export TARGET_NAME="ubuntu-base"

# Human-readable system name shown by the ISO and live boot menu.
export TARGET_BUSINESS_NAME="Ubuntu Base"

# Version number for the generated ISO.
export TARGET_BUILD_VERSION="1.0.0"

# Target CPU architecture: amd64 or arm64.
export TARGET_ARCH="${TARGET_ARCH:-$(dpkg --print-architecture 2>/dev/null || printf 'amd64')}"

#============================
# Optional custom APT repository
#============================

# Leave CUSTOM_APT_SERVER empty to build with Ubuntu packages only.
# `make customize` fills these in and verifies the signing key.
export CUSTOM_APT_SERVER=""
export CUSTOM_APT_KEY_URL=""
export CUSTOM_APT_KEY_FILE="$SCRIPT_DIR/keys/custom-archive-keyring.gpg"

# Repository layout expected below CUSTOM_APT_SERVER. Defaults match the
# common artifact-server layout: <server>/artifacts/<name>/ with the key at
# <server>/artifacts/certs/<name>.
export CUSTOM_APT_REPO_PATH="artifacts/$TARGET_NAME"
export CUSTOM_APT_SUITE="${TARGET_UBUNTU_VERSION}-addon"
export CUSTOM_APT_COMPONENTS="main"

#============================
# Downloaded package cache
#============================

# Set to 1 to keep apt-downloaded .deb files between builds. This lets a build
# interrupted by a network failure continue without downloading packages again.
# Set to 0 to discard the cache with the temporary chroot directories.
export KEEP_DOWNLOADED_DEBS="0"

# Persistent directory used to store the preserved .deb files.
export APT_CACHE_DIR="$SCRIPT_DIR/apt-cache"

#============================
# SquashFS compression
#============================

# Compression algorithm for the Live root filesystem (rootfs.squashfs):
#   xz    - highest compression ratio, slowest (default)
#   zstd  - fast with a good ratio
#   gzip  - widest compatibility
#   lzo   - fastest, larger image
# The build maps this to the matching mksquashfs -comp arguments.
export SQUASHFS_COMPRESSION="xz"
