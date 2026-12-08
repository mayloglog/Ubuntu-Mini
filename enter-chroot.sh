#!/bin/bash

# Enter the build chroot for manual customization (for example installing a
# desktop by hand). When the interactive shell exits, this script rebuilds the
# standard Ubuntu casper Live initrd from the FINAL rootfs and verifies it.
#
# Why a wrapper instead of a hook inside the chroot: `exit` is a shell builtin
# with no reliable global hook, so the rebuild has to happen in the parent
# process that receives control back after you leave the chroot.

set -e
set -o pipefail
set -u

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
export SCRIPT_DIR
cd "$SCRIPT_DIR"

# shellcheck disable=SC1091
source "$SCRIPT_DIR/shared.sh"
restore_permissions "$SCRIPT_DIR"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/args.sh"

ROOT="$SCRIPT_DIR/new_building_os"

if [[ ! -d "$ROOT" ]]; then
    print_error "Live root not found: $ROOT"
    echo "Run 'make' once to create the build root before entering the chroot."
    exit 1
fi

# Staging area for the helper scripts used by the post-exit rebuild. Kept
# inside the chroot so update-initramfs sees a normal root filesystem.
REBUILD_DIR="/root/casper-rebuild"
HOST_REBUILD_DIR="$ROOT$REBUILD_DIR"

function mount_chroot_folders() {
    print_ok "Mounting chroot filesystems..."
    sudo mount --bind /dev "$ROOT/dev"
    sudo mount --bind /run "$ROOT/run"
    sudo chroot "$ROOT" mount none -t proc /proc
    sudo chroot "$ROOT" mount none -t sysfs /sys
    sudo chroot "$ROOT" mount none -t devpts /dev/pts
    judge "Mount chroot filesystems"
}

function unmount_chroot_folders() {
    local mp
    for mp in /dev/pts /sys /proc; do
        sudo chroot "$ROOT" umount "$mp" 2>/dev/null || \
            sudo chroot "$ROOT" umount -lf "$mp" 2>/dev/null || true
    done
    for mp in dev run; do
        mountpoint -q "$ROOT/$mp" 2>/dev/null || continue
        sudo umount "$ROOT/$mp" 2>/dev/null || sudo umount -lf "$ROOT/$mp" 2>/dev/null || true
    done
}

function prepare_rebuild_helpers() {
    print_ok "Preparing the post-exit initrd rebuild helpers..."
    sudo mkdir -p "$HOST_REBUILD_DIR"
    sudo cp "$SCRIPT_DIR/shared.sh" "$HOST_REBUILD_DIR/shared.sh"
    sudo cp "$SCRIPT_DIR/mods/99-casper-live-initrd/install.sh" "$HOST_REBUILD_DIR/install.sh"
    judge "Prepare initrd rebuild helpers"
}

function rebuild_and_verify() {
    print_ok "Rebuilding the casper Live initrd after chroot exit..."

    # Source both files in one shell so the module's print_ok/judge helpers
    # are defined even though install.sh does not source shared.sh itself.
    sudo chroot "$ROOT" /bin/bash -c \
        '. /root/casper-rebuild/shared.sh; . /root/casper-rebuild/install.sh'
    judge "Rebuild casper Live initrd"

    local initrd
    initrd=$(readlink -f "$ROOT/boot/initrd.img" 2>/dev/null || true)
    if [[ ! -f "$initrd" ]]; then
        initrd=$(find "$ROOT/boot" -maxdepth 1 -type f -name 'initrd.img-*' \
            2>/dev/null | sort -V | tail -n 1 || true)
    fi
    if [[ ! -f "$initrd" ]]; then
        print_error "No initrd found in the Live root after rebuild"
        exit 1
    fi

    # Verify the exact file that would ship in the ISO. The module already
    # checks this; repeat here so a failure cannot be silently ignored.
    if ! lsinitramfs "$initrd" 2>/dev/null | grep -q 'scripts/casper'; then
        print_error "casper scripts missing from $initrd; refusing to finish"
        exit 1
    fi
    if lsinitramfs "$initrd" 2>/dev/null | grep -q 'dracut'; then
        print_error "dracut files found in $initrd; refusing to finish"
        exit 1
    fi

    # Refresh the ISO payload if an image tree already exists from a build.
    if [[ -d "$SCRIPT_DIR/image/casper" ]]; then
        sudo cp "$initrd" "$SCRIPT_DIR/image/casper/initrd"
        print_ok "Refreshed image/casper/initrd"
    else
        print_warn "No image/casper directory yet; the next 'make' will copy this initrd."
    fi

    if command -v file >/dev/null 2>&1; then
        print_ok "Final initrd format: $(file -b "$initrd" 2>/dev/null || true)"
    fi
}

function cleanup() {
    sudo rm -rf "$HOST_REBUILD_DIR" 2>/dev/null || true
    unmount_chroot_folders
}
trap cleanup EXIT

mount_chroot_folders
prepare_rebuild_helpers

print_ok "Entering the Live chroot. Type 'exit' when you are done..."
sudo chroot "$ROOT" /bin/bash || true

rebuild_and_verify
print_ok "Chroot customization finished; the Live initrd matches the final rootfs."
