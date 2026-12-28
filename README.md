# Minimal Ubuntu Base Builder

> Language / 语言: English | [中文](docs/README.zh-CN.md)

Derived from **AnduinOS-2**, this project aims to let ordinary users generate a **minimal, bootable Ubuntu Live ISO** with as few commands as possible. It is a clean base for later customization with [Cubic](https://cubic-wizard.github.io/) or by hand in chroot, and is especially useful for users who want to build their own Linux and generate an installable ISO for batch deployment. All AnduinOS package names, branding repos, themes, installer, Live hooks and persistence logic have been removed.

If you prefer to customize Fedora or an Arch/Manjaro system, see my other two projects [fedora-Mini](https://github.com/mayloglog/fedora-Mini) or [arch-mini](https://github.com/mayloglog/arch-mini).

### Common commands

```bash
make            # full build from scratch
make cfg        # (alias of make customize) set name, version, Ubuntu codename, APT server, deb cache
make menuconfig # full terminal config menu
make chroot     # build if missing, enter Live root (no initrd rebuild)
make iso        # rebuild initrd from final rootfs, then repack ISO + verify
make clean      # remove build artifacts and stale mounts
make bootstrap  # check environment and install missing dependencies
make fix-perms  # restore executable bits and Unix line endings
```

Outputs go to dist/ (ISO and matching .sha256).

### Customizing a built system by hand

The recommended workflow is: `make cfg` to set system parameters → `make chroot` to build the minimal base and enter the chroot environment → install your own desktop environment and packages in the chroot, configure your own system settings and working environment → exit the `chroot`, then use `make iso` to pack it into an ISO.

Running `make` directly produces a complete minimal ISO in a single step.

Boot the ISO from dist/ to verify it, or open it with Cubic to continue customizing.

The rootfs stays in new_building_os/. `make chroot` builds it from scratch first if missing, then opens an interactive `root shell` (it binds /dev, /run, /proc, /sys, /dev/pts and unmounts them on exit). After changing packages or files, make iso re-exports /casper/vmlinuz, initrd, filesystem.manifest, filesystem.squashfs and filesystem.size, reuses the signed EFI bootloaders from the first build, and writes a fresh ISO. It does not rerun debootstrap, apt upgrade or mods/, so manual changes survive. When the system is missing, make chroot builds it together with the boot assets and image/, but generates no ISO.

All apt packages downloaded during the build are kept in the apt-cache directory and reused on every build — this avoids re-downloading when the network is unstable or a build fails, and makes repeated build testing convenient.

make iso is the single initrd rebuild point for a customized root: it remounts the rootfs and regenerates the casper initrd from the FINAL rootfs BEFORE export_live_payload recompresses the squashfs. make chroot deliberately does not rebuild anything on exit, so run make iso after any manual change. A plain make still runs mods/99-casper-live-initrd at the end of its mod phase. build_iso() refuses to embed an initrd that lacks scripts/casper or contains dracut files. This matters because a hand-installed desktop (notably Cinnamon) hard-depends on initramfs-tools, whose hook can overwrite the initrd and leave a stale/dracut one that drops into an emergency shell. Module 99 runs last, so the initrd always matches the final rootfs regardless of which desktop is installed. If the rootfs came from an older build and contains only dracut, module 99 installs casper and initramfs-tools automatically before rebuilding (removing dracut if apt cannot resolve the conflict).

> **Cinnamon version warning**: do not build the initial rootfs directly on a very new Ubuntu release if you plan to add Cinnamon. Recent releases (e.g. 27.04 tenacious) satisfy the cinnamon dependency with the Ubuntu Cinnamon flavour metapackage (ubuntucinnamon-desktop), which pulls in dracut and conflicts with the casper/initramfs-tools Live stack. If you need a higher-version Ubuntu base, first install Cinnamon on a lower/corresponding Ubuntu base, then edit the apt sources by hand to the higher codename and run apt-get update && apt-get dist-upgrade to upgrade in place. Always run make iso afterwards so module 99 and the final initrd check catch any dracut regression.

Do not add iso-scan/filename=/$TARGET_NAME to the kernel arguments: that root marker file only contains args.sh, not an ISO image. The option is meant for GRUB loopback booting an ISO stored on a hard disk and would break a directly mounted ISO. Every GRUB entry, including Advanced Options, passes boot=casper.

### Directory layout

- args.sh — build configuration.
- customize.sh / menuconfig.sh — config dialogs and TUI.
- build.sh — main flow: debootstrap, chroot, Live payload, ISO packaging, mount cleanup, deb cache.
- mods/ — ordered chroot modules (generic Ubuntu payload only).
- keys/ — auto-imported signing keys; apt-cache/ — optional .deb cache.

### Requirements

- Ubuntu, Debian, Tuxedo or a derivative (e.g. Linux Mint, Pop!_OS). Run as a normal user with working sudo; unsupported systems are detected and the build aborts.
- By default the target codename must match the host's Ubuntu base (UBUNTU_CODENAME in /etc/os-release, also present on Mint). Set ALLOW_CROSS_VERSION_BUILD=yes in make customize to allow a mismatch (warning only); upgrade debootstrap first with sudo apt update && sudo apt install --upgrade debootstrap.
- Windows-edited files are fixed automatically: every make target runs fix-perms (chmod +x, strip \r).

### What the image contains

- Minimal Ubuntu rootfs from debootstrap --variant=minbase, with kernel, initramfs-tools/casper, network/apt/GPG tools and basic hardware discovery.
- Standard Ubuntu Live initrd (/casper/initrd) and official signed shim/GRUB files (BIOS + UEFI). Dracut is deliberately absent; every boot entry uses /casper/vmlinuz boot=casper ... --- with no root=live:, rd.live.* or iso-scan/filename arguments.
- Correct Ubuntu identity in /etc/os-release, /etc/lsb-release, /etc/issue* (ID=ubuntu, ID_LIKE=debian, UBUNTU_CODENAME).
- Optional packages and signing key from a user-supplied APT server.

No desktop, display manager, installer, branded theme, language packs or persistent overlay by default. Look up codenames at https://launchpad.net/ubuntu/.

### Configuration

make customize asks for 9 values (input boxes, no dialog-only --form); make menuconfig is a full TUI. Both write args.sh.

| Field                | Variable                       | Notes                                                                                                                |
| -------------------- | ------------------------------ | -------------------------------------------------------------------------------------------------------------------- |
| System name          | TARGET_NAME                    | Lowercase letters/digits/./_/-; hostname, ISO search file, default repo path.                                        |
| Display name         | TARGET_BUSINESS_NAME           | Human-readable name in ISO metadata and boot menu.                                                                   |
| Version              | TARGET_BUILD_VERSION           | e.g. 1.0.0, 2.0.0-beta1.                                                                                             |
| Ubuntu codename      | TARGET_UBUNTU_VERSION          | debootstrap suite, e.g. tenacious; a wrong value breaks apt.                                                         |
| Target architecture  | TARGET_ARCH                    | amd64 or arm64 (default: host architecture); arm64 uses Ubuntu Ports and produces a UEFI-only ISO.                    |
| APT server           | APT_SOURCE / CUSTOM_APT_SERVER | Empty = Ubuntu repos only. Otherwise choose Ubuntu mirror (no key needed) or custom signed repo (key auto-imported). |
| Keep downloaded .deb | KEEP_DOWNLOADED_DEBS           | yes/no; reuses apt packages after an interrupted build.                                                              |
| Cross-version build  | ALLOW_CROSS_VERSION_BUILD      | yes/no; allow target codename to differ from host.                                                                   |
| SquashFS compression | SQUASHFS_COMPRESSION           | xz (default), zstd, gzip, lzo, lz4.                                                                                  |

**Target architecture**: `make customize` (and `make menuconfig` → **Build Options**) offers `amd64` and `arm64` and writes `TARGET_ARCH` (default: the build host's architecture). Ubuntu's official repositories are split by architecture, so `build.sh` automatically selects `http://archive.ubuntu.com/ubuntu/` for amd64 and `http://ports.ubuntu.com/ubuntu-ports/` for arm64; both `make customize` and `make menuconfig` keep `APT_SOURCE` in sync when switching. A custom mirror must follow the matching layout (`.../ubuntu-ports` for arm64). arm64 ISOs are UEFI-only (no BIOS/El Torito image) and use `BOOTAA64.EFI`, `grubaa64.efi` and `mmaa64.efi`; building on a non-arm64 host needs `qemu-user-binfmt`, which `make bootstrap` installs automatically when host and target architectures differ.

**APT server**: a mirror replaces system sources and uses Ubuntu's official keyring, without probing for custom keys. A custom signed repo is written to CUSTOM_APT_SERVER; the script probes common key URLs and saves the key to keys/custom-archive-keyring.gpg, then adds a deb822 source at <server>/artifacts/<name>/ (suite <codename>-addon, component main). Override via make menuconfig → **Repositories** or edit CUSTOM_APT_KEY_URL, CUSTOM_APT_REPO_PATH, CUSTOM_APT_SUITE, CUSTOM_APT_COMPONENTS in args.sh.

**Deb cache**: with KEEP_DOWNLOADED_DEBS=yes, apt-cache/live/ is bind-mounted directly onto the Live root's /var/cache/apt/archives/ during make and make chroot (the bootloader root still uses the older copy-back path via apt-cache/boot/). Every .deb downloaded by apt lands in the persistent cache immediately, so there is no copy-out or restore step. The mount is released before cleanup_live_image/export_live_payload, keeping host packages out of the squashfs, and again on every chroot exit or build failure. Builder-only leftovers (apt lists, logs, temporary files, build-time SSH keys) are trimmed before export; chroot files stay until make clean. Only complete .deb files are reused, with no duplicate copies or overwrites, and apt update still needs network. This feature targets repeated build testing or unreliable networks.

### Startup cleanup prompt

Every make first checks for stale mounts under new_building_os/ or official_ubuntu_os/; **Enter** continues the build and **Esc** cancels. Builds keep the chroot trees and cached packages until make clean; only builder-only leftovers are trimmed before export. Non-interactive environments (CI set or no TTY) continue automatically. An EXIT trap retries unmounting on exit or failure.

### SquashFS compression

The rootfs is packed into image/casper/filesystem.squashfs (Ubuntu casper layout, readable by Cubic). Compression is set via make customize or make menuconfig → **Build Options**:

| Method       | Args                              | Notes                                                                                                    |
| ------------ | --------------------------------- | -------------------------------------------------------------------------------------------------------- |
| xz (default) | -comp xz -Xdict-size 100%         | Smallest image, slowest; largest dictionary gives strongest xz. xz does not support -Xcompression-level. |
| zstd         | -comp zstd -Xcompression-level 19 | Close to xz's ratio, much faster.                                                                        |
| gzip         | -comp gzip -Xcompression-level 9  | Widest compatibility.                                                                                    |
| lzo / lz4    | -comp lzo / -comp lz4             | Fastest, but noticeably larger image.                                                                    |

Older squashfs-tools may lack zstd/lz4 or -Xdict-size; upgrade it on unknown compression errors.

### License

GNU General Public License; see [LICENSE](LICENSE). Ubuntu packages keep their own licenses (/usr/share/doc/<package>/copyright in the image).
