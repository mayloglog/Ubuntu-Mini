#!/bin/bash

#==========================
# Set up the environment
#==========================
set -e                  # exit on error
set -o pipefail         # exit on pipeline error
set -u                  # treat unset variable as error
SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
export SCRIPT_DIR
# shellcheck disable=SC1091
source "$SCRIPT_DIR/args.sh"

function clean_all() {
    echo "Cleaning up..."
    # Release any lingering deb-cache bind mount BEFORE touching the chroot
    # trees: rm -rf through a live mount would delete the host apt-cache.
    local archives
    for root in new_building_os official_ubuntu_os; do
        archives="$SCRIPT_DIR/$root/var/cache/apt/archives"
        mountpoint -q "$archives" 2>/dev/null || continue
        sudo umount "$archives" 2>/dev/null || sudo umount -lf "$archives" 2>/dev/null || true
    done
    # Preserve downloaded packages before removing the chroots, so a
    # `make clean` after a failed build does not discard downloaded packages.
    # Archives already in the cache are skipped (cp -n), never overwritten.
    if [[ "${KEEP_DOWNLOADED_DEBS:-0}" == "1" ]]; then
        sudo mkdir -p "$APT_CACHE_DIR/live" "$APT_CACHE_DIR/boot"
        find "$SCRIPT_DIR/new_building_os/var/cache/apt/archives" -maxdepth 1 -type f -name '*.deb' \
            -exec cp -a -n -t "$APT_CACHE_DIR/live" {} + 2>/dev/null || true
        find "$SCRIPT_DIR/official_ubuntu_os/var/cache/apt/archives" -maxdepth 1 -type f -name '*.deb' \
            -exec cp -a -n -t "$APT_CACHE_DIR/boot" {} + 2>/dev/null || true
        echo "[CLEAN] Preserved downloaded .deb files in $APT_CACHE_DIR"
    fi
    sudo umount "$SCRIPT_DIR/new_building_os/sys" || sudo umount -lf "$SCRIPT_DIR/new_building_os/sys" || true
    sudo umount "$SCRIPT_DIR/new_building_os/proc" || sudo umount -lf "$SCRIPT_DIR/new_building_os/proc" || true
    sudo umount "$SCRIPT_DIR/new_building_os/dev" || sudo umount -lf "$SCRIPT_DIR/new_building_os/dev" || true
    sudo umount "$SCRIPT_DIR/new_building_os/run" || sudo umount -lf "$SCRIPT_DIR/new_building_os/run" || true
    sudo umount "$SCRIPT_DIR/image/isolinux/efi" || sudo umount -lf "$SCRIPT_DIR/image/isolinux/efi" || true
    sudo rm -rf "$SCRIPT_DIR/new_building_os" || true
    sudo rm -rf "$SCRIPT_DIR/official_ubuntu_os" || true
    sudo rm -rf "$SCRIPT_DIR/image" || true
    rm -f "$SCRIPT_DIR"/*.iso || true
}

# =============   main  ================
cd "$SCRIPT_DIR"

clean_all
