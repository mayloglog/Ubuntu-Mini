#!/bin/bash
set -e
set -o pipefail
set -u

# Runs last on purpose: a desktop environment installed by an earlier mod can
# pull in storage/plymouth/systemd hooks. Rebuilding the Live initrd here means
# /casper/initrd always matches the final rootfs instead of the pre-desktop one.

print_ok "Building the standard Ubuntu casper Live initrd..."

# An older rootfs (or one built before the casper switch) may contain only
# dracut. `make chroot` enters an existing rootfs without re-running mod 01,
# and desktop packages do not install casper. Official Ubuntu Live media still
# boots with initramfs-tools + casper, so install them here if absent. This is
# idempotent: on a fresh full build mod 01 has already installed both.
need_casper=0
need_initramfs_tools=0
dpkg-query -W -f='${Status}' casper 2>/dev/null \
    | grep -q '^install ok installed' || need_casper=1
dpkg-query -W -f='${Status}' initramfs-tools 2>/dev/null \
    | grep -q '^install ok installed' || need_initramfs_tools=1

if [[ "$need_casper" == 1 || "$need_initramfs_tools" == 1 ]]; then
    missing=""
    [[ "$need_casper" == 1 ]] && missing="casper"
    [[ "$need_initramfs_tools" == 1 ]] && missing="$missing initramfs-tools"
    print_ok "Installing missing Live initrd packages:$missing"

    # `make iso` trims /var/lib/apt/lists in cleanup_live_image() BEFORE it
    # calls this self-heal, so a plain apt-get install reports
    # "no installation candidate" with an empty package index. Refresh the
    # lists here so the repair can actually resolve the packages. On a fresh
    # full build mod 01 already installed both, so this branch never runs.
    print_ok "Refreshing APT lists before repairing the Live initrd..."
    if ! DEBIAN_FRONTEND=noninteractive apt-get update; then
        print_error "apt-get update failed; cannot repair casper/initramfs-tools"
        exit 1
    fi
    judge "Refresh APT lists for Live initrd repair"

    # initramfs-tools Conflicts with dracut. A desktop meta-package such as
    # cinnamon-desktop-environment can pull dracut in, which makes apt remove
    # casper/initramfs-tools. Try a normal install first so apt resolves the
    # conflict itself; only remove dracut explicitly if apt still refuses.
    if ! DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        casper initramfs-tools; then
        if dpkg-query -W -f='${Status}' dracut 2>/dev/null \
            | grep -q '^install ok installed'; then
            print_ok "Removing dracut (conflicts with initramfs-tools)..."
            DEBIAN_FRONTEND=noninteractive apt-get remove -y dracut
            DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
                casper initramfs-tools
        else
            print_error "Unable to install casper and initramfs-tools; check the APT sources"
            exit 1
        fi
    fi

    for pkg in casper initramfs-tools; do
        if ! dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null \
            | grep -q '^install ok installed'; then
            print_error "$pkg is still not installed after apt; cannot build a casper initrd"
            exit 1
        fi
    done
fi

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
# the common virtual-machine disk/CD/network controllers. Desktop packages do
# not guarantee these are present in the final initramfs.
#
# Hyper-V Gen 2 attaches its virtual DVD through the synthetic SCSI controller,
# so hv_vmbus/hv_storvsc must be present: without them casper waits for
# /dev/disk/by-uuid/<ISO_UUID> and drops into an (initramfs) shell even when
# the same ISO boots in VirtualBox. hv_vmbus goes first because the other hv_*
# modules depend on it. VMware, QEMU/KVM, Xen and NVMe are covered as well.
# The existence check below skips modules not compiled into the target kernel,
# so this list is safe on both amd64 and arm64.
modules_file=/etc/initramfs-tools/modules
: > "$modules_file"
for module in \
    loop squashfs overlay isofs vfat \
    hv_vmbus hv_storvsc hv_netvsc \
    sd_mod sr_mod cdrom ata_piix ahci libahci \
    vmw_pvscsi mptspi mptsas \
    virtio_blk virtio_scsi virtio_pci \
    nvme xen_blkfront \
    usb_storage uas xhci_hcd ehci_hcd ohci_hcd uhci_hcd \
    virtio_net vmxnet3 xen_netfront e1000e \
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

# Print the hypervisor drivers that actually landed in the initrd, so a
# Hyper-V/VMware/QEMU boot failure can be diagnosed from the build log without
# booting the ISO. Capture the listing first to avoid SIGPIPE under pipefail.
initrd_list=$(lsinitramfs "$initrd" 2>/dev/null || true)
print_info "Hypervisor and storage drivers in $initrd:"
printf '%s\n' "$initrd_list" | grep -E \
    'hv_vmbus|hv_storvsc|hv_netvsc|vmw_pvscsi|virtio_blk|xen_blkfront|nvme|sd_mod|sr_mod' || true

if command -v file >/dev/null 2>&1; then
    initrd_type=$(file -b "$initrd" 2>/dev/null || true)
    print_ok "initrd format: $initrd_type"
fi

judge "Build standard Ubuntu casper Live initrd"
