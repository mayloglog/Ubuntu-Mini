#!/bin/bash
set -e
set -o pipefail
set -u

print_ok "Building the dedicated non-host-only Dracut Live initrd..."

kernel_version=$(find /lib/modules -mindepth 1 -maxdepth 1 -type d \
    -printf '%f\n' | sort -V | tail -n 1)

live_initrd=/boot/live-initrd.img
# Generic Ubuntu Live initrd: no vendor-specific Dracut modules. Keep the
# lightweight VM display drivers early so the console is usable in QEMU and
# desktop hypervisors without pulling in physical-GPU firmware.
# dmsquash-live-autooverlay is intentionally omitted: this minimal base has no
# persistence/overlay feature, and that module's check() can fail on newer
# dracut builds ("cannot be installed"), aborting the initrd generation.
dracut \
    --force \
    --no-hostonly \
    --no-hostonly-cmdline \
    --add "dmsquash-live overlayfs" \
    --add-drivers "loop squashfs overlay virtio_gpu qxl bochs vmwgfx vboxvideo" \
    "$live_initrd" \
    "$kernel_version"

judge "Build dedicated Dracut Live initrd"
