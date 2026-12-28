#!/bin/bash

#==========================
# Set up the environment
#==========================
set -e                  # exit on error
set -o pipefail         # exit on pipeline error
set -u                  # treat unset variable as error
SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
export SCRIPT_DIR

source "$SCRIPT_DIR/shared.sh"
restore_permissions "$SCRIPT_DIR"
source "$SCRIPT_DIR/args.sh"

# Keep the volume label fixed and generic. Rufus ISO mode rewrites matching
# boot-command substrings, so the label must not overlap with kernel parameters
# or with user-supplied system names.
LIVE_MEDIA_LABEL="UBUNTU_LIVE"

# Reject unsupported targets before starting either build workshop.
case "$TARGET_ARCH" in
    amd64|arm64) ;;
    *)
        print_error "Unsupported target architecture: $TARGET_ARCH"
        exit 1
        ;;
esac

# Official Ubuntu repositories are split by architecture: archive.ubuntu.com
# hosts amd64/i386, while ports.ubuntu.com/ubuntu-ports hosts arm64 and the
# other non-x86 architectures. Rewrite only empty or official default URLs so
# that switching TARGET_ARCH never points debootstrap/apt at the wrong tree.
# Any user-supplied mirror is used verbatim (arm64 mirrors must follow the
# ubuntu-ports layout, e.g. mirrors.aliyun.com/ubuntu-ports).
function resolve_ubuntu_apt_source() {
    local default_amd64="http://archive.ubuntu.com/ubuntu/"
    local default_arm64="http://ports.ubuntu.com/ubuntu-ports/"
    local official_target
    case "$TARGET_ARCH" in
        amd64) official_target="$default_amd64" ;;
        arm64) official_target="$default_arm64" ;;
        *) return 0 ;;
    esac
    case "${APT_SOURCE:-}" in
        ""|\
        "$default_amd64"|"https://archive.ubuntu.com/ubuntu/"|\
        "$default_arm64"|"https://ports.ubuntu.com/ubuntu-ports/")
            APT_SOURCE="$official_target" ;;
    esac
    export APT_SOURCE
}
resolve_ubuntu_apt_source

function bind_signal() {
    print_ok "Bind signal..."
    trap umount_on_exit EXIT
    judge "Bind signal"
}

# Copy .deb files into the persistent cache. Files already present are skipped
# so repeated backups never re-copy or overwrite an existing archive.
function preserve_deb_cache() {
    local root="$1" dest="$2"
    [[ "${KEEP_DOWNLOADED_DEBS:-0}" == "1" ]] || return 0
    local archives="$root/var/cache/apt/archives"
    [[ -d "$archives" ]] || return 0
    sudo mkdir -p "$dest"
    sudo find "$archives" -maxdepth 1 -type f -name '*.deb' \
        -exec cp -a -n -t "$dest" {} + 2>/dev/null || true
}

# Trim builder-only leftovers from the Live root right before it is exported
# into squashfs. Downloaded .deb files are the only cache item kept here: they
# are snapshotted to apt-cache first, so no deletion can lose a package that
# was fetched by the build or by a manual chroot session.
function cleanup_live_image() {
    local root="$SCRIPT_DIR/new_building_os"

    # Safety first: copy the caches before deleting anything. Archives already
    # in apt-cache are skipped by preserve_deb_cache (cp -n).
    preserve_deb_cache "$root" "$APT_CACHE_DIR/live" || true
    preserve_deb_cache "$SCRIPT_DIR/official_ubuntu_os" "$APT_CACHE_DIR/boot" || true

    print_ok "Removing builder-only files before exporting the Live payload..."

    # apt bookkeeping only; downloaded .deb files are deliberately left alone.
    sudo rm -f "$root/var/cache/apt/archives/lock" 2>/dev/null || true
    sudo rm -rf "$root/var/cache/apt/archives/partial" 2>/dev/null || true
    sudo rm -f "$root/var/cache/apt/pkgcache.bin" "$root/var/cache/apt/srcpkgcache.bin" 2>/dev/null || true
    sudo find "$root/var/lib/apt/lists" -mindepth 1 -maxdepth 1 \
        ! -name 'lock' ! -name 'partial' -delete 2>/dev/null || true

    # Builder state that must not ship inside the ISO.
    sudo find "$root/var/log" -mindepth 1 -delete 2>/dev/null || true
    sudo find "$root/tmp" -mindepth 1 -delete 2>/dev/null || true
    sudo rm -f "$root/root/.bash_history" "$root/root/.config/mimeapps.list" 2>/dev/null || true
    sudo rm -rf "$root/root/.cache" "$root/root/.local/share/gnome-shell/extensions" 2>/dev/null || true

    # Keys, timezone and merged-usrmerge leftovers tied to this build host.
    sudo find "$root/etc/ssh" -maxdepth 1 \
        \( -name 'ssh_host_*_key' -o -name 'ssh_host_*_key.pub' \) \
        -delete 2>/dev/null || true
    sudo rm -f "$root/etc/localtime" "$root/etc/timezone" 2>/dev/null || true
    sudo rm -rf "$root/bin.usr-is-merged" "$root/lib.usr-is-merged" \
        "$root/sbin.usr-is-merged" 2>/dev/null || true

    judge "Clean builder-only files before export"
}

# Feed the persistent cache back into a fresh chroot so `apt-get install` in
# the mods phase reuses the .deb files instead of re-downloading them. This is a
# different stage from debootstrap --cache-dir: that option only covers the
# handful of base packages debootstrap itself fetches, while this covers the
# large package set installed later in the build.
function restore_deb_cache() {
    local root="$1" src="$2"
    [[ "${KEEP_DOWNLOADED_DEBS:-0}" == "1" ]] || return 0
    [[ -d "$src" ]] || return 0
    sudo mkdir -p "$root/var/cache/apt/archives"
    sudo find "$src" -maxdepth 1 -type f -name '*.deb' \
        -exec cp -a -t "$root/var/cache/apt/archives" {} + 2>/dev/null || true
}

# Bind the persistent deb cache straight onto the chroot's archives directory
# instead of copying archives out after every apt run. Any package downloaded
# inside the chroot (build mods or a manual session) lands in apt-cache
# immediately, so nothing has to be preserved afterwards. The mount is released
# before cleanup_live_image/export_live_payload, keeping host .deb files out of
# the squashfs, and on every exit path.
function mount_deb_cache() {
    local root="$1" cache="$2"
    [[ "${KEEP_DOWNLOADED_DEBS:-0}" == "1" ]] || return 0
    local archives="$root/var/cache/apt/archives"
    sudo mkdir -p "$archives" "$cache"
    mountpoint -q "$archives" 2>/dev/null && return 0
    print_ok "Binding deb cache $cache -> $archives"
    sudo mount --bind "$cache" "$archives"
    judge "Bind deb cache"
}

function umount_deb_cache() {
    local root="$1"
    local archives="$root/var/cache/apt/archives"
    mountpoint -q "$archives" 2>/dev/null || return 0
    sudo umount "$archives" 2>/dev/null || sudo umount -lf "$archives" 2>/dev/null || true
}

function prepare_iso_directory() {
    print_ok "Creating image directory..."
    mkdir -p image/{casper,isolinux,.disk}
    judge "Create image directory"
}

# Contract: prepare_iso_directory has created the shared image/ output tree.
# On success, this workshop has unmounted new_building_os. When export_payload
# is 1 it also exports:
#   image/casper/{filesystem.squashfs,vmlinuz,initrd,filesystem.manifest,filesystem.size}
#   image/boot/grub/fonts/unicode-16.pf2
# Pass 0 from `make chroot`: that path only needs a built rootfs to customize,
# so no squashfs is compressed. `make iso` regenerates the whole payload from
# the final rootfs in regenerate_iso_mode -> export_live_payload.
# We require the completed system to provide its kernel symlink and the
# Ubuntu casper initrd generated by initramfs-tools. No branded GRUB theme is
# used. Only this workshop knows those rootfs paths; build_iso consumes them.
function run_chroot_live() {
    local export_payload="${1:-1}"
    download_base_system
    mount_folders
    setup_apt
    apply_mods
    # Downloads already went straight into apt-cache through the bind mount.
    # umount_folders releases it before cleanup/squashfs inspect the rootfs.
    umount_folders
    cleanup_live_image
    prepare_live_grub_font
    if [[ "$export_payload" == "1" ]]; then
        export_live_payload
    else
        print_ok "Skipping Live payload export/compression; 'make iso' will do it after customization."
    fi
}

function download_base_system() {
    # Early mods need dbus-uuidgen; the Ubuntu base supplies dbus-bin.
    # debootstrap reuses/downloads these packages through --cache-dir, so the
    # base packages now join the persistent cache too (no re-download).
    bootstrap_ubuntu_root "$SCRIPT_DIR/new_building_os" \
        ca-certificates,wget,dbus-bin "$APT_CACHE_DIR/live"
    # debootstrap's own cache only covers the base packages it fetches. The
    # bulk of the payload is installed later by apt in apply_mods, so copy the
    # persistent cache into the chroot archives BEFORE that stage runs.
    if [[ "${KEEP_DOWNLOADED_DEBS:-0}" == "1" ]]; then
        restore_deb_cache "$SCRIPT_DIR/new_building_os" "$APT_CACHE_DIR/live"
        print_ok "Restored cached .deb files into the Live root"
    fi
}

# Shared bootstrap only; package sources and workshop actions remain explicit.
function bootstrap_ubuntu_root() {
    local target_root=$1
    local packages=$2
    local cache_dir="${3:-}"
    print_ok "Bootstrapping Ubuntu $TARGET_UBUNTU_VERSION ($TARGET_ARCH) in $target_root..."
    sudo mkdir -p "$target_root"
    # debootstrap's own cache is the only way to avoid re-downloading the base
    # package set: it checks cache_dir for each .deb before fetching and stores
    # new downloads there. Our old restore ran AFTER debootstrap, too late to
    # help. Requires an absolute path, which APT_CACHE_DIR already is.
    if [[ "${KEEP_DOWNLOADED_DEBS:-0}" == "1" && -n "$cache_dir" ]]; then
        sudo mkdir -p "$cache_dir"
        print_ok "Reusing cached .deb files from $cache_dir"
        sudo debootstrap --arch="$TARGET_ARCH" --variant=minbase \
            --cache-dir="$cache_dir" \
            --include="$packages" \
            "$TARGET_UBUNTU_VERSION" "$target_root" "$APT_SOURCE"
    else
        sudo debootstrap --arch="$TARGET_ARCH" --variant=minbase \
            --include="$packages" \
            "$TARGET_UBUNTU_VERSION" "$target_root" "$APT_SOURCE"
    fi
    judge "Bootstrap Ubuntu build environment"
}

function configure_ubuntu_sources() {
    local target_root=$1
    print_ok "Setting up Ubuntu apt sources in chroot..."
    sudo mkdir -p "$target_root/etc/apt/sources.list.d"
    sudo tee "$target_root/etc/apt/sources.list.d/ubuntu.sources" > /dev/null <<EOF
Types: deb
URIs: $APT_SOURCE
Suites: $TARGET_UBUNTU_VERSION
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: $APT_SOURCE
Suites: $TARGET_UBUNTU_VERSION-updates
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: $APT_SOURCE
Suites: $TARGET_UBUNTU_VERSION-backports
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: $APT_SOURCE
Suites: $TARGET_UBUNTU_VERSION-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
    judge "Set up Ubuntu apt sources"

    # Remove stale legacy-format sources.list (debootstrap artifact).
    # Ubuntu 24.04+ uses deb822 .sources files in sources.list.d/ instead.
    sudo rm -f "$target_root/etc/apt/sources.list"
}

function mount_folders() {
    print_ok "Reloading systemd daemon..."
    sudo systemctl daemon-reload
    judge "Reload systemd daemon"

    print_ok "Mounting /dev /run from host to build dir..."
    sudo mount --bind /dev new_building_os/dev
    sudo mount --bind /run new_building_os/run
    judge "Mount /dev /run"

    print_ok "Mounting /proc /sys /dev/pts within chroot..."
    sudo chroot new_building_os mount none -t proc /proc
    sudo chroot new_building_os mount none -t sysfs /sys
    sudo chroot new_building_os mount none -t devpts /dev/pts
    judge "Mount /proc /sys /dev/pts"

    print_ok "Copying mods to chroot /root/mods..."
    sudo cp -r "$SCRIPT_DIR/mods" new_building_os/root/mods
    sudo cp "$SCRIPT_DIR/args.sh" new_building_os/root/mods/args.sh
    sudo cp "$SCRIPT_DIR/shared.sh" new_building_os/root/mods/shared.sh

    # From here on apt writes downloaded .deb files directly into apt-cache.
    mount_deb_cache "$SCRIPT_DIR/new_building_os" "$APT_CACHE_DIR/live"
}

function setup_apt() {
    local root="$SCRIPT_DIR/new_building_os"
    configure_ubuntu_sources "$root"

    # The `apt` CLI deletes downloaded .deb files right after installing them
    # (unlike `apt-get`, which keeps them). The build itself uses apt-get, but
    # this setting also covers any `apt install` run later in a manual chroot,
    # so packages installed while customizing still reach the persistent cache.
    sudo tee "$root/etc/apt/apt.conf.d/99-keep-downloaded-debs" > /dev/null <<'EOF'
Binary::apt::APT::Keep-Downloaded-Packages "true";
EOF

    if [[ -n "${CUSTOM_APT_SERVER:-}" ]]; then
        local key_url="${CUSTOM_APT_KEY_URL:-${CUSTOM_APT_SERVER%/}/artifacts/certs/$TARGET_NAME}"
        local keyring="custom-archive-keyring.gpg"
        local repo_path="${CUSTOM_APT_REPO_PATH:-artifacts/$TARGET_NAME}"

        print_ok "Adding custom APT key ..."
        sudo mkdir -p "$root/usr/share/keyrings"
        local key_file="${CUSTOM_APT_KEY_FILE:-$SCRIPT_DIR/keys/custom-archive-keyring.gpg}"
        if [[ -f "$key_file" ]]; then
            sudo cp "$key_file" "$root/usr/share/keyrings/$keyring"
        else
            print_warn "Stored key not found; downloading from $key_url"
            curl --fail --show-error --location "$key_url" | \
                sed '1s/^\xEF\xBB\xBF//' | \
                gpg --dearmor | \
                sudo tee "$root/usr/share/keyrings/$keyring" > /dev/null
        fi
        judge "Add custom APT key"

        print_ok "Generating custom.sources for $CUSTOM_APT_SERVER ..."
        sudo tee "$root/etc/apt/sources.list.d/custom.sources" > /dev/null <<EOF
Types: deb
URIs: ${CUSTOM_APT_SERVER%/}/$repo_path
Suites: ${CUSTOM_APT_SUITE:-$TARGET_UBUNTU_VERSION-addon}
Components: ${CUSTOM_APT_COMPONENTS:-main}
Architectures: $TARGET_ARCH
Signed-By: /usr/share/keyrings/$keyring
EOF
        judge "Generate custom APT source"
    else
        print_ok "No custom APT server configured; using Ubuntu repositories only."
    fi

    print_ok "Running apt update in chroot..."
    sudo chroot "$root" apt-get update
    judge "Apt update in chroot"

    print_ok "Upgrading base system packages..."
    sudo chroot "$root" apt-get -y upgrade
    judge "Upgrade base system"
}

function apply_mods() {
    print_ok "Running install_all_mods.sh in new_building_os..."
    print_warn "============================================"
    print_warn "   The following will run in chroot ENV!"
    print_warn "============================================"
    sudo chroot new_building_os /usr/bin/env DEBIAN_FRONTEND=${DEBIAN_FRONTEND:-readline} /root/mods/install_all_mods.sh -
    print_warn "============================================"
    print_warn "   chroot ENV execution completed!"
    print_warn "============================================"
    judge "Run install_all_mods.sh in new_building_os"

    print_ok "Sleeping for 5 seconds to allow chroot to exit cleanly..."
    sleep 5
}

function umount_folders() {
    # Release the cache first: cleanup_live_image and export_live_payload run
    # after this function and must never see (or squash) the host cache tree.
    umount_deb_cache "$SCRIPT_DIR/new_building_os"

    print_ok "Unmounting /proc /sys /dev/pts within chroot..."
    for mp in /dev/pts /sys /proc; do
        sudo chroot new_building_os umount "$mp" 2>/dev/null || sudo chroot new_building_os umount -lf "$mp"
    done
    judge "Unmount /proc /sys /dev/pts"

    print_ok "Unmounting /dev /run outside of chroot..."
    for mp in dev run; do
        local target="new_building_os/$mp"
        mountpoint -q "$target" 2>/dev/null || continue
        sudo umount "$target" 2>/dev/null || sudo umount -lf "$target"
    done
    judge "Unmount /dev /run"
}

function prepare_live_grub_font() {
    print_ok "Generating BIOS Unicode font for the Live ISO..."
    mkdir -p \
        image/isolinux \
        image/boot/grub/fonts
    grub-mkfont \
        --size="16" \
        --output="image/isolinux/unicode-16.pf2" \
        "/usr/share/fonts/opentype/unifont/unifont.otf"
    cp "image/isolinux/unicode-16.pf2" \
        "image/boot/grub/fonts/unicode-16.pf2"
    judge "Prepare readable Live GRUB font"
}

function export_live_payload() {
    local REAL_VMLINUZ REAL_INITRD filesystem_size
    # Copy the kernel and the casper Live initrd into the standard Ubuntu
    # /casper layout. Both are resolved from the root filesystem symlinks so
    # a stale kernel left behind by apt is never selected.
    print_ok "Copying the Ubuntu casper Live boot artifacts to /casper..."
    # /vmlinuz and /boot/initrd.img are absolute symlinks (e.g. -> /boot/vmlinuz-6.x).
    # Resolving them from the host with `readlink -f new_building_os/...` would
    # follow the link to the HOST's /boot, not the chroot's. Ask the chroot to
    # canonicalise instead, then prefix its root to get a host-side path.
    local vmlinuz_link initrd_link
    vmlinuz_link=$(sudo chroot new_building_os readlink -f /vmlinuz 2>/dev/null || true)
    initrd_link=$(sudo chroot new_building_os readlink -f /boot/initrd.img 2>/dev/null || true)
    REAL_VMLINUZ="new_building_os${vmlinuz_link}"
    REAL_INITRD="new_building_os${initrd_link}"
    if [ ! -f "$REAL_VMLINUZ" ]; then
        REAL_VMLINUZ=$(find new_building_os/boot -maxdepth 1 -type f \
            -name 'vmlinuz-*' 2>/dev/null | sort -V | tail -n 1 || true)
    fi
    if [ ! -f "$REAL_INITRD" ]; then
        REAL_INITRD=$(find new_building_os/boot -maxdepth 1 -type f \
            -name 'initrd.img-*' 2>/dev/null | sort -V | tail -n 1 || true)
    fi
    if [ ! -f "$REAL_VMLINUZ" ] || [ ! -f "$REAL_INITRD" ]; then
        print_error "Missing kernel or casper initrd in the Live root"
        exit 1
    fi
    # A mismatched pair (kernel from one version, initrd from another) drops
    # the boot into an initramfs shell. Make both come from the same version.
    local vmlinuz_ver initrd_ver
    vmlinuz_ver=$(printf '%s' "$(basename "$REAL_VMLINUZ")" | sed -E 's/^(vmlinuz|linux)-//')
    initrd_ver=$(printf '%s' "$(basename "$REAL_INITRD")" | sed -E 's/^initrd.img-//')
    if [ -n "$vmlinuz_ver" ] && [ "$vmlinuz_ver" != "$initrd_ver" ]; then
        local matched_initrd="new_building_os/boot/initrd.img-$vmlinuz_ver"
        if [ -f "$matched_initrd" ]; then
            print_warn "initrd ($initrd_ver) did not match kernel ($vmlinuz_ver); using the matching initrd"
            REAL_INITRD="$matched_initrd"
        else
            print_warn "Kernel $vmlinuz_ver has no matching initrd in the Live root (found $initrd_ver)"
        fi
    fi
    sudo cp "$REAL_VMLINUZ" image/casper/vmlinuz
    sudo cp "$REAL_INITRD" image/casper/initrd
    judge "Copy kernel files"

    # generate manifest
    print_ok "Generating manifest for filesystem..."
    sudo chroot new_building_os dpkg-query -W --showformat='${Package} ${Version}\n' | sudo tee image/casper/filesystem.manifest >/dev/null 2>&1
    judge "Generate manifest for filesystem"
    judge "Generate manifest for filesystem-desktop"

    # Compression method is configurable; xz is the default for the smallest
    # image. Note xz does NOT support -Xcompression-level in mksquashfs (only
    # zstd/gzip do); its ratio is driven by the dictionary size instead, so
    # -Xdict-size 100% (equal to the 1M block size) gives the strongest xz.
    local comp_args
    case "${SQUASHFS_COMPRESSION:-xz}" in
        zstd)  comp_args=(-comp zstd -Xcompression-level 19) ;;
        gzip)  comp_args=(-comp gzip -Xcompression-level 9) ;;
        lzo)   comp_args=(-comp lzo) ;;
        lz4)   comp_args=(-comp lz4) ;;
        xz|*)  comp_args=(-comp xz -Xdict-size 100%) ;;
    esac
    print_ok "Compressing the single root filesystem as /casper/filesystem.squashfs (${SQUASHFS_COMPRESSION:-xz})..."
    sudo mksquashfs new_building_os image/casper/filesystem.squashfs \
        -noappend -no-duplicates -no-recovery \
        -wildcards -b 1M \
        "${comp_args[@]}" \
        -e "var/cache/apt/archives/*" \
        -e "tmp/*" \
        -e "tmp/.*" \
        -e "boot/initrd.img" \
        -e "boot/initrd.img-*" \
        -e "swapfile"
    judge "Compress rootfs"

    print_ok "Generating filesystem.size on /casper/filesystem.size..."
    filesystem_size=$(sudo du -sx --block-size=1 new_building_os | cut -f1)
    printf '%s\n' "$filesystem_size" > image/casper/filesystem.size
    judge "Generate filesystem.size"
}

# Contract: the configured Ubuntu suite/architecture must provide signed shim,
# CD GRUB and MokManager. On success, image/isolinux/live-efi/ contains:
#   amd64: BOOTX64.EFI, grubx64.efi, mmx64.efi
#   arm64: BOOTAA64.EFI, grubaa64.efi, mmaa64.efi
# build_iso copies these files into efiboot.img; the staging folder is kept.
# official_ubuntu_os uses only Ubuntu sources; boot packages are downloaded and
# extracted, not installed. Neither this root nor its APT cache enters the ISO
# or the Live squashfs. No branded rootfs contents are required here.
function run_chroot_ubuntu() {
    local target_root="$SCRIPT_DIR/official_ubuntu_os"
    bootstrap_ubuntu_root "$target_root" ca-certificates "$APT_CACHE_DIR/boot"
    if [[ "${KEEP_DOWNLOADED_DEBS:-0}" == "1" ]]; then
        restore_deb_cache "$target_root" "$APT_CACHE_DIR/boot"
        print_ok "Restored cached .deb files into the bootloader root"
    fi
    configure_ubuntu_sources "$target_root"
    sudo chroot "$target_root" apt-get update
    download_live_efi \
        "$target_root" "$SCRIPT_DIR/image/isolinux/live-efi" \
        "$TARGET_ARCH"
    judge "Export official Ubuntu Live bootloaders"
}

function download_live_efi() (
    set -euo pipefail
    target_root=$(realpath "$1")
    output=$(realpath -m "$2")
    target_arch=$3
    case "$target_arch" in
        amd64) efi_suffix=x64; grub_platform=x86_64 ;;
        arm64) efi_suffix=aa64; grub_platform=arm64 ;;
        *) echo "Unsupported Live EFI architecture: $target_arch" >&2; exit 1 ;;
    esac
    scratch=$(mktemp -d "$target_root/tmp/ubuntu-live-efi.XXXXXX")

    # Use only target Ubuntu sources, as the build user rather than root.
    sudo --preserve-env=HOME chroot --userspec="$(id -u):$(id -g)" "$target_root" /bin/sh -ec '
        cd "$1"
        apt-get -o Dir::Etc::sourcelist=/etc/apt/sources.list.d/ubuntu.sources \
            -o Dir::Etc::sourceparts=- download \
            "grub-efi-$2-signed:$2" "shim-signed:$2"
    ' sh "/${scratch#"${target_root%/}/"}" "$target_arch"

    for deb in "$scratch"/*.deb; do
        dpkg-deb --extract "$deb" "$scratch/payload"
    done
    mkdir -p "$output"
    install -m 0644 "$scratch/payload/usr/lib/grub/$grub_platform-efi-signed/gcd$efi_suffix.efi.signed" "$output/grub$efi_suffix.efi"
    install -m 0644 "$scratch/payload/usr/lib/shim/shim$efi_suffix.efi.signed.latest" "$output/BOOT${efi_suffix^^}.EFI"
    install -m 0644 "$scratch/payload/usr/lib/shim/mm$efi_suffix.efi" "$output/mm$efi_suffix.efi"
)

function generate_live_grub_config() {
    local try_text="Try $TARGET_BUSINESS_NAME"
    # Ubuntu casper Live boot: no root=live: or dracut rd.live.* parameters.
    # boot=casper is explicit on EVERY entry, including Advanced Options, so
    # the casper initrd activates instead of dropping into a dracut shell.
    # Do NOT add iso-scan/filename=/$TARGET_NAME: that root file is only a
    # marker containing args.sh, not an ISO image. That option is only for
    # GRUB loopback booting an ISO stored on a hard disk and would break a
    # directly mounted ISO.
    # Kernel arguments stay before ---; `--` ends GRUB's option parsing and
    # the extra dash is the convention used by Ubuntu's desktop ISOs.

    cat <<EOF
search --set=root --file /$TARGET_NAME

# BIOS firmware can pick 640x480 for "auto" even when larger VBE modes work.
# Prefer a readable menu there, but retain auto for older BIOS implementations.
if [ "\$grub_platform" = "pc" ]; then
    set gfxmode=1024x768,800x600,auto
else
    set gfxmode=auto
fi
if [ "\$grub_platform" = "efi" ]; then
    insmod efi_gop
else
    insmod all_video
fi
insmod gfxterm
insmod font
if loadfont unicode ; then
    terminal_output gfxterm
elif loadfont /boot/grub/fonts/unicode-16.pf2 ; then
    terminal_output gfxterm
elif loadfont /isolinux/unicode-16.pf2 ; then
    terminal_output gfxterm
fi

set default="0"
set timeout=10

menuentry "$try_text" --class ubuntu {
    set gfxpayload=keep
    linux   /casper/vmlinuz boot=casper quiet splash ---
    initrd  /casper/initrd
}

submenu "Advanced Options..." --class recovery {
    menuentry "$try_text (Safe Graphics)" --class driver {
        set gfxpayload=keep
        linux   /casper/vmlinuz boot=casper nomodeset quiet splash ---
        initrd  /casper/initrd
    }
    menuentry "$try_text (Console Compatibility)" --class recovery {
        set gfxpayload=keep
        linux   /casper/vmlinuz boot=casper console=tty0 quiet splash ---
        initrd  /casper/initrd
    }
}

if [ "\$grub_platform" == "efi" ]; then
    menuentry "Boot from next volume" --class find.efi {
        exit 1
    }
    menuentry "UEFI Firmware Settings" --class efi {
        fwsetup
    }
fi
EOF
}

# Assemble the removable-media entry without requiring a local MOK or network.
function prepare_live_efi() (
    set -euo pipefail
    image=$(realpath "$1")
    loaders=$(realpath "$2")
    media_label=$3
    scratch=$(mktemp -d)
    printf 'search --no-floppy --label --set=ubuntu_iso %s\nset prefix=($ubuntu_iso)/boot/grub\nconfigfile $prefix/grub.cfg\n' \
        "$media_label" > "$scratch/grub.cfg"
    mmd -i "$image" ::/EFI ::/EFI/BOOT
    mcopy -i "$image" "$loaders"/* ::/EFI/BOOT/
    mcopy -i "$image" "$scratch/grub.cfg" ::/EFI/BOOT/grub.cfg
)

# Final gate before assembly: fail fast if the initrd about to be embedded is
# a dracut/hand-edited one instead of a verified casper initrd. The rebuild
# itself happens in enter_chroot_mode (after `exit`) and regenerate_iso_mode
# (before packaging); this only guards the payload at the last moment.
function verify_final_live_initrd() {
    local initrd="$SCRIPT_DIR/image/casper/initrd"
    if [[ ! -f "$initrd" ]]; then
        print_error "Missing $initrd; refusing to build the ISO"
        exit 1
    fi
    if ! lsinitramfs "$initrd" 2>/dev/null | grep -q 'scripts/casper'; then
        print_error "casper scripts missing from $initrd; refusing to build the ISO"
        exit 1
    fi
    if lsinitramfs "$initrd" 2>/dev/null | grep -q 'dracut'; then
        print_error "dracut files found in $initrd; refusing to build the ISO"
        exit 1
    fi
    if command -v file >/dev/null 2>&1; then
        print_ok "Final initrd format: $(file -b "$initrd" 2>/dev/null || true)"
    fi
    judge "Verify final Live initrd"
}

# Rebuild the casper initrd from the FINAL rootfs. The chroot must already be
# mounted by the caller: enter_chroot_mode keeps it mounted after `exit`, and
# regenerate_iso_mode remounts it explicitly. This is the safety net for a
# stale/dracut initrd left behind by a hand-installed desktop such as Cinnamon,
# whose initramfs-tools hook can overwrite mod 99's output.
function rebuild_casper_initrd_from_rootfs() {
    local staging="/root/casper-rebuild"
    local host_staging="$LIVE_ROOT$staging"

    print_ok "Rebuilding the casper Live initrd from the final rootfs..."
    sudo mkdir -p "$host_staging"
    sudo cp "$SCRIPT_DIR/shared.sh" "$host_staging/shared.sh"
    sudo cp "$SCRIPT_DIR/mods/99-casper-live-initrd/install.sh" "$host_staging/install.sh"

    if ! sudo chroot "$LIVE_ROOT" /bin/bash -c \
        ". $staging/shared.sh; . $staging/install.sh"; then
        sudo rm -rf "$host_staging" 2>/dev/null || true
        print_error "Failed to rebuild the casper initrd from the final rootfs"
        return 1
    fi
    sudo rm -rf "$host_staging" 2>/dev/null || true
    judge "Rebuild casper Live initrd from final rootfs"

    local initrd
    initrd=$(readlink -f "$LIVE_ROOT/boot/initrd.img" 2>/dev/null || true)
    if [[ ! -f "$initrd" ]]; then
        initrd=$(find "$LIVE_ROOT/boot" -maxdepth 1 -type f -name 'initrd.img-*' \
            2>/dev/null | sort -V | tail -n 1 || true)
    fi
    if [[ ! -f "$initrd" ]]; then
        print_error "No initrd found in the Live root after rebuild"
        return 1
    fi
    if ! lsinitramfs "$initrd" 2>/dev/null | grep -q 'scripts/casper'; then
        print_error "casper scripts missing from $initrd; refusing to continue"
        return 1
    fi
    if lsinitramfs "$initrd" 2>/dev/null | grep -q 'dracut'; then
        print_error "dracut files found in $initrd; refusing to continue"
        return 1
    fi
    if command -v file >/dev/null 2>&1; then
        print_ok "initrd format: $(file -b "$initrd" 2>/dev/null || true)"
    fi
}

function build_iso() {
    print_ok "Building ISO image..."

    verify_final_live_initrd

    print_ok "Generating grub.cfg..."
    touch "image/$TARGET_NAME"
    cp "$SCRIPT_DIR/args.sh" "image/$TARGET_NAME"
    judge "Copy build args to disk"

    generate_live_grub_config > image/isolinux/grub.cfg
    judge "Generate grub.cfg"


    print_ok "Generating README.diskdefines..."
    cat << EOF > image/README.diskdefines
#define DISKNAME  Try $TARGET_BUSINESS_NAME
#define TYPE  binary
#define TYPEbinary  1
#define ARCH  $TARGET_ARCH
#define ARCH${TARGET_ARCH}  1
#define DISKNUM  1
#define DISKNUM1  1
#define TOTALNUM  0
#define TOTALNUM0  1
EOF
    judge "Generate README.diskdefines"

    DATE=$(TZ="UTC" date +"%y%m%d%H%M")
    cat << EOF > image/README.md
# $TARGET_BUSINESS_NAME $TARGET_BUILD_VERSION

This is a minimal Ubuntu Live base intended for further customization with Cubic.

This image is built with the following configurations:

- **Version**: $TARGET_BUILD_VERSION
- **Date**: $DATE

## Licensing and source code

The image contains Ubuntu packages and optional packages from the configured
custom APT server. Each package keeps its own license; see
\`/usr/share/doc/<package>/copyright\` inside the Live system and
\`/usr/share/common-licenses/\` for common license texts.

The [package manifest](casper/filesystem.manifest) is generated automatically
from this image and lists its installed package names and versions.

## Please verify the checksum!!!

To verify the integrity of the image, calculate the md5sum of the image and
compare it with the value in \`md5sum.txt\`:

\`\`\`bash
md5sum -c md5sum.txt | grep -v 'OK'
\`\`\`

No output indicates that the image is correct.

## How to use

Press F12 to enter the boot menu when you start your computer. Select the USB drive to boot from.
EOF

    pushd image
    print_ok "Creating EFI boot image on /isolinux/efiboot.img..."
    (
        cd isolinux
        dd if=/dev/zero of=efiboot.img bs=1M count=10
        mkfs.vfat efiboot.img

        prepare_live_efi efiboot.img live-efi "$LIVE_MEDIA_LABEL"
    )
    judge "Create EFI boot image"

    # BIOS boot image — amd64-only.  ARM64 machines are pure UEFI.
    if [ "$TARGET_ARCH" = "amd64" ]; then
        print_ok "Creating BIOS boot image on /isolinux/bios.img..."
        grub-mkstandalone \
            --format=i386-pc \
            --output=isolinux/core.img \
            --install-modules="linux16 linux normal iso9660 biosdisk memdisk search tar ls font gfxterm gfxmenu png all_video configfile test regexp halt" \
            --modules="linux16 linux normal iso9660 biosdisk search font gfxterm gfxmenu png all_video configfile test regexp halt" \
            --locales="" \
            --fonts="" \
            "boot/grub/grub.cfg=isolinux/grub.cfg"
        judge "Create BIOS boot image"

        print_ok "Creating hybrid boot image on /isolinux/bios.img..."
        cat /usr/lib/grub/i386-pc/cdboot.img isolinux/core.img > isolinux/bios.img
        judge "Create hybrid boot image"
    fi

    print_ok "Creating .disk/info..."
    echo "$TARGET_BUSINESS_NAME $TARGET_BUILD_VERSION $TARGET_UBUNTU_VERSION - Release $TARGET_ARCH ($(date +%Y%m%d))" | sudo tee .disk/info
    judge "Create .disk/info"

    print_ok "Creating .disk/casper-uuid..."
    cat /proc/sys/kernel/random/uuid | sudo tee .disk/casper-uuid >/dev/null
    judge "Create .disk/casper-uuid"

    print_ok "Creating md5sum.txt..."
    # ISO-mode writers legitimately rewrite this config's volume references.
    # Hashing it here would falsely report corruption after a custom-label
    # rewrite, even with the namespace collision above fixed. Exclude only this
    # mutable config, not all .cfg files or any system payload. Kernel, initrd,
    # SquashFS and package manifest remain checked; whole-ISO/DD checks still
    # cover this config as well. This exception does not fix mangled boot keys:
    # mutable GRUB config, not the kernel, initrd or root filesystem.
    sudo /bin/bash -c 'find . -type f ! -name md5sum.txt ! -name bios.img ! -name efiboot.img ! -path ./isolinux/grub.cfg -print0 | xargs -0 md5sum > md5sum.txt'
    judge "Create md5sum.txt"

    print_ok "Creating iso image on $SCRIPT_DIR/$TARGET_NAME.iso (arch: $TARGET_ARCH)..."
    if [ "$TARGET_ARCH" = "amd64" ]; then
        # amd64: hybrid ISO with BIOS (El Torito) + UEFI
        sudo xorriso \
            -as mkisofs \
            -r -J \
            -iso-level 3 \
            -full-iso9660-filenames \
            -volid "$LIVE_MEDIA_LABEL" \
            -partition_offset 16 \
            -eltorito-boot boot/grub/bios.img \
                -no-emul-boot \
                -boot-load-size 4 \
                -boot-info-table \
                --eltorito-catalog boot/grub/boot.cat \
                --grub2-boot-info \
                --grub2-mbr /usr/lib/grub/i386-pc/boot_hybrid.img \
            -eltorito-alt-boot \
                -e EFI/efiboot.img \
                -no-emul-boot \
                -append_partition 2 0xef isolinux/efiboot.img \
            -output "$SCRIPT_DIR/$TARGET_NAME.iso" \
            -m "isolinux/efiboot.img" \
            -m "isolinux/bios.img" \
            -graft-points \
                "/EFI/efiboot.img=isolinux/efiboot.img" \
                "/boot/grub/grub.cfg=isolinux/grub.cfg" \
                "/boot/grub/bios.img=isolinux/bios.img" \
                "."
    else
        # arm64: UEFI-only ISO — no BIOS, no El Torito, no hybrid MBR
        sudo xorriso \
            -as mkisofs \
            -r -J \
            -iso-level 3 \
            -full-iso9660-filenames \
            -volid "$LIVE_MEDIA_LABEL" \
            -partition_offset 16 \
            -e EFI/efiboot.img \
            -no-emul-boot \
            -append_partition 2 0xef isolinux/efiboot.img \
            -appended_part_as_gpt \
            -output "$SCRIPT_DIR/$TARGET_NAME.iso" \
            -m "isolinux/efiboot.img" \
            -graft-points \
                "/EFI/efiboot.img=isolinux/efiboot.img" \
                "/boot/grub/grub.cfg=isolinux/grub.cfg" \
                "."
    fi

    judge "Create iso image"

    print_ok "Embedding the Ubuntu Live media checksum..."
    sudo implantisomd5 --force "$SCRIPT_DIR/$TARGET_NAME.iso"
    judge "Embed ISO media checksum"

    print_ok "Moving iso image to $SCRIPT_DIR/dist/$TARGET_BUSINESS_NAME-$TARGET_BUILD_VERSION-$DATE.iso..."
    mkdir -p "$SCRIPT_DIR/dist"
    mv "$SCRIPT_DIR/$TARGET_NAME.iso" "$SCRIPT_DIR/dist/$TARGET_BUSINESS_NAME-$TARGET_BUILD_VERSION-$DATE-$TARGET_ARCH.iso"
    judge "Move iso image"

    print_ok "Generating sha256 checksum..."
    HASH=$(sha256sum "$SCRIPT_DIR/dist/$TARGET_BUSINESS_NAME-$TARGET_BUILD_VERSION-$DATE-$TARGET_ARCH.iso" | cut -d ' ' -f 1)
    echo "SHA256: $HASH" > "$SCRIPT_DIR/dist/$TARGET_BUSINESS_NAME-$TARGET_BUILD_VERSION-$DATE-$TARGET_ARCH.sha256"
    judge "Generate sha256 checksum"

    popd
}

function umount_on_exit() {
    sleep 2
    print_ok "Unmounting filesystems before exit..."
    local mp rc=0
    umount_deb_cache "$SCRIPT_DIR/new_building_os"
    for mp in sys proc dev run; do
        local target="$SCRIPT_DIR/new_building_os/$mp"
        mountpoint -q "$target" 2>/dev/null || continue
        # A plain umount often reports "target is busy" when the chroot is
        # still winding down; hide that and try lazy/force unmount. Only a
        # real failure of the final attempt should be surfaced.
        if sudo umount "$target" 2>/dev/null || sudo umount -lf "$target"; then
            continue
        fi
        print_warn "Could not unmount $target (still busy)"
        rc=1
    done
    if [[ $rc -eq 0 ]]; then
        print_ok "Unmount filesystems before exit succeeded"
    else
        print_error "Unmount filesystems before exit failed"
    fi
    # The EXIT trap must not change the original exit status of the build.
    return 0
}

function find_stale_mounts() {
    local root sub
    for root in new_building_os official_ubuntu_os; do
        for sub in var/cache/apt/archives sys proc dev/pts dev run; do
            if [[ -e "$root/$sub" ]] && mountpoint -q "$root/$sub" 2>/dev/null; then
                printf '%s\n' "$root/$sub"
            fi
        done
    done
}

function prompt_startup_cleanup() {
    local mounts message reply
    mounts=$(find_stale_mounts)
    if [[ -n "$mounts" ]]; then
        message="$DIALOG_KEYS_HINT\n\nStale build mounts detected:\n\n$mounts\n\nContinue with the build anyway?"
    else
        message="$DIALOG_KEYS_HINT\n\nNo stale build mounts were found. Continue with the build?"
    fi

    if [[ -t 0 && -z "${CI:-}" ]] && command -v whiptail >/dev/null 2>&1; then
        if ! whiptail --title "Build cleanup" --yesno "$message" 18 76; then
            print_error "Cancelled by user."
            exit 1
        fi
    elif [[ -t 0 && -z "${CI:-}" ]]; then
        printf '%b\n' "$message"
        read -r -p "Continue? [Y/n] " reply
        if [[ "$reply" =~ ^[Nn] ]]; then
            print_error "Cancelled by user."
            exit 1
        fi
    else
        print_ok "Non-interactive build: continuing with the build."
    fi
}

#============================
# Manual customization helpers (`make chroot` / `make iso`)
# `make iso` reuses the artifacts of an existing build. `make chroot` enters the
# Live root, building the system (without an ISO) first when it is missing, so
# hand-made changes survive.
#============================
LIVE_ROOT="$SCRIPT_DIR/new_building_os"

function build_from_scratch() {
    local mode="${1:-}"
    local export_payload=1
    # `make chroot` with no prebuilt rootfs: build the system only. Skipping
    # the payload export avoids a wasted squashfs compression that `make iso`
    # would immediately redo from the customized rootfs anyway.
    if [[ "$mode" == "--no-iso" ]]; then
        export_payload=0
    fi
    prompt_startup_cleanup
    bind_signal
    prepare_iso_directory
    run_chroot_live "$export_payload"
    run_chroot_ubuntu
    if [[ "$export_payload" == "0" ]]; then
        echo "$0 - System built; no payload compressed and no ISO generated. Run 'make iso' after customization."
        return 0
    fi
    build_iso
    echo "$0 - Build completed."
}

function check_live_root() {
    if [[ ! -d "$LIVE_ROOT" || ! -d "$LIVE_ROOT/etc" ]]; then
        if [[ "${1:-}" != "-q" ]]; then
            print_error "Built Live root not found at $LIVE_ROOT"
            echo "Run 'make' once to build the system before using this target." >&2
        fi
        return 1
    fi
}

# Quiet version of the build's EXIT cleanup: stale mounts must not be captured
# into a new squashfs or bind-mounted on top of by a second chroot session.
function unmount_live_root() {
    local mp target
    # Release the deb cache on every chroot/iso exit path.
    umount_deb_cache "$LIVE_ROOT"
    # dev/pts must go before dev, otherwise dev may stay busy.
    for mp in dev/pts sys proc dev run; do
        target="$LIVE_ROOT/$mp"
        mountpoint -q "$target" 2>/dev/null || continue
        sudo umount "$target" 2>/dev/null || sudo umount -lf "$target" 2>/dev/null || true
    done
}

function enter_chroot_mode() {
    if ! check_live_root -q; then
        print_warn "No built Live root found; building the system from scratch first..."
        build_from_scratch --no-iso || exit 1
        check_live_root || exit 1
    fi
    unmount_live_root

    print_ok "Mounting /dev /run /proc /sys /dev/pts for manual chroot..."
    sudo mount --bind /dev "$LIVE_ROOT/dev"
    sudo mount --bind /run "$LIVE_ROOT/run"
    sudo chroot "$LIVE_ROOT" mount none -t proc /proc
    sudo chroot "$LIVE_ROOT" mount none -t sysfs /sys
    sudo chroot "$LIVE_ROOT" mount none -t devpts /dev/pts
    judge "Mount chroot filesystems"
    # Everything apt downloads during the manual session goes straight into
    # apt-cache, and is released with the other mounts on exit.
    mount_deb_cache "$LIVE_ROOT" "$APT_CACHE_DIR/live"

    # Unmount even if the shell is killed or exits with an error.
    trap unmount_live_root EXIT

    local shell=/bin/bash shell_args=(--login)
    if [[ ! -x "$LIVE_ROOT/bin/bash" ]]; then
        shell=/bin/sh
        shell_args=()
    fi

    echo
    print_ok "Entering the Live root chroot. Type 'exit' or press Ctrl-D to return."
    print_warn "Changes stay in $LIVE_ROOT; run 'make iso' to rebuild the initrd and ISO."
    sudo chroot "$LIVE_ROOT" "$shell" "${shell_args[@]}" || true

    # The chroot is still mounted here; the EXIT trap unmounts it later.
    # The initrd is intentionally NOT rebuilt here. `make iso` is the single
    # rebuild point: it regenerates the casper initrd from the FINAL rootfs
    # before export_live_payload recompresses the squashfs.

    # No cache copy needed: the bind mount already stored every download in
    # apt-cache. The EXIT trap releases it together with the other mounts.
    print_ok "Chroot session finished; filesystems are being unmounted."
}

# The signed-loader staging folder is kept after a build, so build_iso() can be
# reused without a second network download. If it is missing, restore it from
# the existing FAT image.
function restore_live_efi_staging() {
    local out="$SCRIPT_DIR/image/isolinux/live-efi"
    local efi_img="$SCRIPT_DIR/image/isolinux/efiboot.img"

    if compgen -G "$out/*" >/dev/null 2>&1; then
        return 0
    fi
    if [[ ! -f "$efi_img" ]]; then
        print_error "EFI boot image not found: $efi_img"
        echo "Run 'make' once before 'make iso'." >&2
        return 1
    fi
    print_ok "Restoring signed EFI bootloaders from the existing efiboot.img..."
    mkdir -p "$out"
    mcopy -i "$efi_img" '::/EFI/BOOT/*' "$out/"
    if ! compgen -G "$out/*" >/dev/null 2>&1; then
        print_error "Could not extract EFI bootloaders from efiboot.img"
        return 1
    fi
}

function regenerate_iso_mode() {
    check_live_root || exit 1
    if [[ ! -d "$SCRIPT_DIR/image/casper" ]]; then
        print_error "Previous build tree (image/) not found"
        echo "Run 'make' once before 'make iso'." >&2
        exit 1
    fi

    unmount_live_root
    bind_signal

    # The single initrd rebuild point: remount and regenerate the casper initrd
    # from the FINAL rootfs BEFORE export_live_payload recompresses squashfs.
    # Intentionally not done on `make chroot` exit; run `make iso` after any
    # manual change. This also catches edits made without `make chroot`.
    # If a hand-installed desktop removed casper/initramfs-tools, mod 99
    # self-heals them here (refreshing APT lists first), so the boot image is
    # repaired instead of just reporting an error.
    print_ok "Mounting chroot for the final initrd rebuild..."
    sudo mount --bind /dev "$LIVE_ROOT/dev"
    sudo mount --bind /run "$LIVE_ROOT/run"
    sudo chroot "$LIVE_ROOT" mount none -t proc /proc
    sudo chroot "$LIVE_ROOT" mount none -t sysfs /sys
    sudo chroot "$LIVE_ROOT" mount none -t devpts /dev/pts
    # mod 99 can install casper/initramfs-tools; route those downloads into
    # apt-cache instead of leaving them in the rootfs for the squashfs.
    mount_deb_cache "$LIVE_ROOT" "$APT_CACHE_DIR/live"
    if ! rebuild_casper_initrd_from_rootfs; then
        unmount_live_root
        exit 1
    fi
    unmount_live_root

    # Trim AFTER the rebuild: mod 99 may have run `apt-get update` to repair a
    # desktop-broken initrd, and its freshly downloaded package indexes must
    # not be shipped inside the squashfs. Also backs up every downloaded .deb
    # so packages installed in a manual chroot survive a later make clean.
    cleanup_live_image

    print_ok "Refreshing the Live payload from the customized rootfs..."
    prepare_live_grub_font
    export_live_payload
    restore_live_efi_staging || exit 1

    build_iso
    print_ok "ISO rebuilt from the customized Live root."
}

# Business call tree (in execution order; shell commands and logging omitted):
# main
# ├── prompt_startup_cleanup [warns about stale mounts before the build]
# ├── bind_signal
# │   └── umount_on_exit [registered EXIT callback, runs on exit]
# ├── prepare_iso_directory
# ├── run_chroot_live [export_payload: 1 for full build / 0 for --no-iso]
# │   ├── download_base_system
# │   │   ├── bootstrap_ubuntu_root -> new_building_os/ [--cache-dir=apt-cache/live]
# │   │   └── restore_deb_cache -> apt-cache/live into chroot archives [before apt]
# │   ├── mount_folders [also bind-mounts apt-cache/live onto archives]
# │   ├── setup_apt
# │   │   └── configure_ubuntu_sources
# │   ├── apply_mods
# │   │   └── /root/mods/install_all_mods.sh [inside Live chroot]
# │   ├── umount_folders [releases the deb cache before cleanup/export]
# │   ├── cleanup_live_image [backup .deb, then trim builder-only files]
# │   ├── prepare_live_grub_font
# │   └── export_live_payload [SKIPPED under --no-iso: no squashfs compression]
# │       -> squashfs, kernel, initrd, manifest, size
# ├── run_chroot_ubuntu -> image/isolinux/live-efi/ official signed bootloaders
# │   ├── bootstrap_ubuntu_root -> official_ubuntu_os/ [--cache-dir=apt-cache/boot]
# │   ├── restore_deb_cache -> apt-cache/boot into chroot archives [before apt]
# │   ├── configure_ubuntu_sources
# │   └── download_live_efi
# └── build_iso -> dist/*.iso + *.sha256
#     ├── generate_live_grub_config
#     └── prepare_live_efi -> efiboot.img
#
# Optional modes:
# --chroot -> if no built root exists, build the rootfs first with payload
#             export disabled (NO squashfs compression, no ISO); then
#             unmount_live_root -> bind mounts incl. deb cache -> interactive
#             shell -> unmount_live_root on exit
#             (NO initrd rebuild here; run --iso after manual changes, which
#              rebuilds initrd and is the ONLY path that compresses squashfs
#              after a chroot-only build)
# --iso    -> unmount_live_root -> cleanup_live_image [backup .deb, then trim]
#             -> bind mounts incl. deb cache -> rebuild_casper_initrd_from_rootfs
#             -> unmount_live_root before export/squashfs
#             -> prepare_live_grub_font -> export_live_payload [squashfs]
#             -> restore_live_efi_staging -> build_iso
# =============   main  ================
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    cd "$SCRIPT_DIR"
    case "${1:-}" in
        --chroot)
            enter_chroot_mode
            ;;
        --iso)
            regenerate_iso_mode
            ;;
        "")
            build_from_scratch
            ;;
        *)
            print_error "Unknown option: $1"
            echo "Usage: $0 [--chroot|--iso]" >&2
            exit 1
            ;;
    esac
fi
