#!/bin/bash
set -e
set -o pipefail
set -u

# Runs last on purpose: a desktop environment installed by an earlier mod can
# pull in storage/plymouth/systemd hooks. Rebuilding the Live initrd here means
# /casper/initrd always matches the final rootfs instead of the pre-desktop one.

print_ok "Building the standard Ubuntu casper Live initrd..."

kernel_version=$(find /lib/modules -mindepth 1 -maxdepth 1 -type d \
    -printf '%f\n' 2>/dev/null | sort -V | tail -n 1 || true)
if [[ -z "$kernel_version" ]]; then
    print_error "No installed kernel modules found; cannot build the Live initrd"
    exit 1
fi

# Official Ubuntu Live media uses initramfs-tools with the casper scripts.
# MODULES=most keeps the initrd generic instead of baking in this build host's
# device list (the old dracut --no-hostonly behaviour).
conf=/etc/initramfs-tools/initramfs.conf
mkdir -p /etc/initramfs-tools
if [[ ! -f "$conf" ]]; then
    cat > "$conf" <<EOF
MODULES=most
BUSYBOX=y
KEYMAP=n
COMPRESS=xz
BOOT=local
DEVICE=
NFSROOT=auto
EOF
else
    for entry in "MODULES=most" "BUSYBOX=y" "COMPRESS=xz"; do
        key=${entry%%=*}
        value=${entry#*=}
        if grep -q "^${key}=" "$conf"; then
            sed -i "s|^${key}=.*|${key}=${value}|" "$conf"
        else
            printf '%s\n' "$entry" >> "$conf"
        fi
    done
fi

# Always include the modules needed to find and mount the ISO/squashfs, plus
# VirtualBox's common disk/CD controllers. Desktop packages do not guarantee
# these are present in the final initramfs.
modules_file=/etc/initramfs-tools/modules
: > "$modules_file"
for module in \
    loop squashfs overlay isofs vfat \
    sd_mod sr_mod cdrom ata_piix ahci libahci \
    virtio_blk virtio_scsi virtio_pci \
    usb_storage uas xhci_hcd ehci_hcd ohci_hcd uhci_hcd \
    virtio_gpu qxl bochs vmwgfx vboxvideo; do
    if find "/lib/modules/$kernel_version" -type f -name "${module}.ko*" \
        -print -quit 2>/dev/null | grep -q .; then
        printf '%s\n' "$module" >> "$modules_file"
    fi
done

if [[ -f "/boot/initrd.img-$kernel_version" ]]; then
    update-initramfs -u -k "$kernel_version"
else
    update-initramfs -c -k "$kernel_version"
fi

initrd="/boot/initrd.img-$kernel_version"
if [[ ! -f "$initrd" ]]; then
    print_error "initramfs was not generated: $initrd"
    exit 1
fi

# Fail here instead of shipping an initrd that drops into a dracut emergency
# shell. The screenshot error came from dracut's rdsosreport.txt path, not from
# a casper Live initrd.
if ! lsinitramfs "$initrd" 2>/dev/null | grep -q 'scripts/casper'; then
    print_error "casper scripts are missing from $initrd; check that the casper package is installed"
    exit 1
fi
if lsinitramfs "$initrd" 2>/dev/null | grep -q 'dracut'; then
    print_error "dracut files found in $initrd; remove the dracut module/packages before rebuilding"
    exit 1
fi

if command -v file >/dev/null 2>&1; then
    initrd_type=$(file -b "$initrd" 2>/dev/null || true)
    print_ok "initrd format: $initrd_type"
fi

judge "Build standard Ubuntu casper Live initrd"
