#!/bin/bash
set -e
set -o pipefail
set -u

print_ok "Building the standard Ubuntu casper Live initrd..."

kernel_version=$(find /lib/modules -mindepth 1 -maxdepth 1 -type d \
    -printf '%f\n' 2>/dev/null | sort -V | tail -n 1 || true)
if [[ -z "$kernel_version" ]]; then
    print_error "No installed kernel modules found; cannot build the Live initrd"
    exit 1
fi

# Official Ubuntu Live media uses initramfs-tools with the casper scripts.
# Broad module inclusion keeps the ISO bootable on unfamiliar hardware instead
# of baking in this build host's device list (the behaviour of --no-hostonly).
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

# Make sure the filesystem/overlay and common virtual-GPU drivers are present
# even when the distro's default module set omits them.
modules_file=/etc/initramfs-tools/modules
: > "$modules_file"
for module in loop squashfs overlay isofs vfat virtio_gpu qxl bochs vmwgfx vboxvideo; do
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

judge "Build standard Ubuntu casper Live initrd"
