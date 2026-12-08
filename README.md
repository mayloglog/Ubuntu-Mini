# Minimal Ubuntu Base Builder (AnduinOS-2 fork)

> Language / 语言: [English](#english) | [中文](#中文)

<a id="english"></a>

## English

A fork of AnduinOS-2 that now builds a **minimal, bootable Ubuntu Live ISO** as a clean base for [Cubic](https://cubic-wizard.github.io/) or manual chroot customization. All AnduinOS package names, branding repos, themes, installer, Live hooks and persistence logic have been removed.

### Common commands

```bash
make            # full build from scratch
make customize  # set name, version, Ubuntu codename, APT server, deb cache
make menuconfig # full terminal config menu
make chroot     # build if missing, enter Live root (no initrd rebuild)
make iso        # rebuild initrd from final rootfs, then repack ISO + verify
make clean      # remove build artifacts and stale mounts
make bootstrap  # check environment and install missing dependencies
make fix-perms  # restore executable bits and Unix line endings
```

Outputs go to dist/ (ISO and matching .sha256).

### Customizing a built system by hand

The rootfs stays in new_building_os/. make chroot builds it from scratch first if missing, then opens an interactive root shell (it binds /dev, /run, /proc, /sys, /dev/pts and unmounts them on exit). After changing packages or files, make iso re-exports /casper/vmlinuz, initrd, filesystem.manifest, filesystem.squashfs and filesystem.size, reuses the signed EFI bootloaders from the first build, and writes a fresh ISO. It does not rerun debootstrap, apt upgrade or mods/, so manual changes survive. When the system is missing, make chroot builds it together with the boot assets and image/, but generates no ISO.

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

make customize asks for 8 values (input boxes, no dialog-only --form); make menuconfig is a full TUI. Both write args.sh.

| Field                | Variable                       | Notes                                                                                                                |
| -------------------- | ------------------------------ | -------------------------------------------------------------------------------------------------------------------- |
| System name          | TARGET_NAME                    | Lowercase letters/digits/./_/-; hostname, ISO search file, default repo path.                                        |
| Display name         | TARGET_BUSINESS_NAME           | Human-readable name in ISO metadata and boot menu.                                                                   |
| Version              | TARGET_BUILD_VERSION           | e.g. 1.0.0, 2.0.0-beta1.                                                                                             |
| Ubuntu codename      | TARGET_UBUNTU_VERSION          | debootstrap suite, e.g. tenacious; a wrong value breaks apt.                                                         |
| APT server           | APT_SOURCE / CUSTOM_APT_SERVER | Empty = Ubuntu repos only. Otherwise choose Ubuntu mirror (no key needed) or custom signed repo (key auto-imported). |
| Keep downloaded .deb | KEEP_DOWNLOADED_DEBS           | yes/no; reuses apt packages after an interrupted build.                                                              |
| Cross-version build  | ALLOW_CROSS_VERSION_BUILD      | yes/no; allow target codename to differ from host.                                                                   |
| SquashFS compression | SQUASHFS_COMPRESSION           | xz (default), zstd, gzip, lzo, lz4.                                                                                  |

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

---

<a id="中文"></a>

## 中文

本项目从 **AnduinOS-2** 分支而来，现在用于生成一个**最小、可引导的 Ubuntu Live ISO**，作为后续用 [Cubic](https://cubic-wizard.github.io/) 或者手工chroo定制的干净底座。AnduinOS 的包名、品牌仓库、主题、安装器、Live hook 与持久化逻辑均已移除。

### 常用命令

```bash
make            # 从头完整构建
make customize  # 设置系统名、版本、Ubuntu 代号、APT 服务器、deb 缓存
make menuconfig # 完整终端配置菜单
make chroot     # 缺失时先构建，进入 Live 根（退出时不重建 initrd）
make iso        # 基于最终根系统重建 initrd，再压缩并生成 ISO + 最终校验
make clean      # 清理构建产物与残留挂载
make bootstrap  # 检查环境并安装缺失依赖
make fix-perms  # 恢复可执行位与 Unix 行尾
```

产物位于 dist/：ISO 与同名 .sha256 校验文件。

### 手动定制已构建的系统

根文件系统保留在 new_building_os/。make chroot 在目录不存在时会先从头构建，再打开交互式 root shell（挂载 /dev、/run、/proc、/sys、/dev/pts，退出时自动卸载）。修改完成后，make iso 会重新导出 /casper/vmlinuz、initrd、filesystem.manifest、filesystem.squashfs、filesystem.size，复用首次构建的已签名 EFI 引导文件并生成新 ISO。它不会重跑 debootstrap、apt upgrade 或 mods/，手动修改不会被覆盖；系统不存在时，make chroot 会连同引导资源和 image/ 一起构建，但不会生成 ISO。

make iso 是定制根系统唯一的 initrd 重建点：它重新挂载根文件系统，在 export_live_payload 重新压缩 squashfs **之前**，基于**最终**根文件系统重建 casper initrd。make chroot 在退出时故意不做任何重建，因此手动修改后必须执行 make iso。直接运行 make 时，仍会在 mod 阶段最后执行 mods/99-casper-live-initrd。build_iso() 最后还会拒绝封装缺少 scripts/casper 或含 dracut 文件的 initrd。这一点很关键：手动安装的桌面（尤其是肉桂 Cinnamon）硬依赖 initramfs-tools，其构建钩子会覆盖 initrd，留下过期或 dracut 版本，导致启动时掉进 emergency shell。模块 99 最后执行，因此无论安装哪个桌面，initrd 都与最终根文件系统一致。如果根文件系统来自旧版脚本、里面只有 dracut，模块 99 会在重建前自动安装 casper 和 initramfs-tools（apt 无法自动解决冲突时会移除 dracut）。

> **肉桂桌面版本提醒**：如果要定制肉桂（Cinnamon）桌面，初始 Ubuntu 底座的版本不要太高。较新的 Ubuntu 版本（如 27.04 tenacious）会用 Ubuntu Cinnamon 风味元包（ubuntucinnamon-desktop）来满足 cinnamon 依赖，而它会拉入 dracut，与 casper/initramfs-tools 的 Live 启动栈冲突。如果确实需要更高版本的 Ubuntu 底座，请先在较低（或对应）版本的 Ubuntu 底座上安装好肉桂桌面，再手动把 apt 源改为高版本代号，执行 apt-get update && apt-get dist-upgrade 就地升级。之后务必执行 make iso，让模块 99 与最终 initrd 校验拦住可能重新引入的 dracut。

不要给内核参数添加 iso-scan/filename=/$TARGET_NAME：该根目录下的标记文件只包含 args.sh，并不是 ISO 镜像。这个参数只适用于把 ISO 放在硬盘上用 GRUB loopback 启动的场景，直接挂载 ISO 时加了反而会导致启动失败。所有 GRUB 启动项（包括 Advanced Options）都带 boot=casper。

### 目录结构

- args.sh — 构建配置。
- customize.sh / menuconfig.sh — 配置弹窗与 TUI。
- build.sh — 主流程：debootstrap、chroot、Live 载荷、ISO 封装、挂载清理与 deb 缓存。
- mods/ — 按序执行的 chroot 模块（仅通用 Ubuntu 载荷）。
- keys/ — 自动导入的签名 key；apt-cache/ — 可选的 .deb 缓存。

### 构建要求

- 构建机需为 Ubuntu、Debian、Tuxedo 及其衍生版（如 Linux Mint、Pop!_OS）。以普通用户运行并确保 sudo 可用；不支持的系统会提示后终止。
- 默认情况下目标代号必须与构建机的 Ubuntu 基础版本一致（读取 /etc/os-release 的 UBUNTU_CODENAME，Mint 也带该字段）。在 make customize 中把 ALLOW_CROSS_VERSION_BUILD 设为 yes 可放开校验（仅警告）；跨版本前请先执行 sudo apt update && sudo apt install --upgrade debootstrap。
- Windows 上编辑过的文件会自动修复：每个 make 目标都会运行 fix-perms（chmod +x、去除 \r）。

### 镜像内容

- 由 debootstrap --variant=minbase 生成的最小 Ubuntu 根文件系统，包含内核、initramfs-tools/casper、网络/apt/GPG 工具与基础硬件探测工具。
- 标准 Ubuntu Live initrd（/casper/initrd）与官方签名 shim/GRUB 引导文件（BIOS + UEFI）。故意不安装 Dracut；所有启动项使用 /casper/vmlinuz boot=casper ... ---，不带 root=live:、rd.live.* 或 iso-scan/filename 参数。
- /etc/os-release、/etc/lsb-release、/etc/issue* 中写明 ID=ubuntu、ID_LIKE=debian、UBUNTU_CODENAME。
- 可选：来自自定义 APT 服务器的软件包与签名 key。

默认不含桌面环境、显示管理器、安装器、品牌主题、语言包或持久化 overlay。版本代号请在这里查看 https://launchpad.net/ubuntu/。

### 配置

make customize 依次询问 8 项（通用输入框，不依赖 dialog 专有的 --form）；make menuconfig 是完整 TUI。两者都写入 args.sh。

| 项目          | 变量                             | 说明                                                          |
| ----------- | ------------------------------ | ----------------------------------------------------------- |
| 系统名         | TARGET_NAME                    | 小写字母/数字/./_/-；用作主机名、ISO 搜索文件、默认仓库路径。                        |
| 显示名         | TARGET_BUSINESS_NAME           | ISO 元数据与启动菜单中的可读名称。                                         |
| 系统版本        | TARGET_BUILD_VERSION           | 例如 1.0.0、2.0.0-beta1。                                       |
| Ubuntu 代号   | TARGET_UBUNTU_VERSION          | debootstrap 使用的 suite，例如 tenacious；填错会导致 apt 失败。            |
| APT 服务器     | APT_SOURCE / CUSTOM_APT_SERVER | 留空则只使用 Ubuntu 官方源；否则选择 Ubuntu 镜像（无需 key）或自定义签名仓库（自动导入 key）。 |
| 保留 deb 包    | KEEP_DOWNLOADED_DEBS           | yes/no；选择yes则中断后可复用已下载的 apt 包。                              |
| 跨版本构建       | ALLOW_CROSS_VERSION_BUILD      | yes/no；选择yes则允许目标代号与构建机不同。                                  |
| SquashFS 压缩 | SQUASHFS_COMPRESSION           | xz（默认）、zstd、gzip、lzo、lz4。                                   |

**APT 服务器**：镜像会替换系统源并使用 Ubuntu 官方 keyring，不探测自定义 key；自定义签名仓库写入 CUSTOM_APT_SERVER，脚本探测常见 key 地址并保存到keys/custom-archive-keyring.gpg，生成 deb822 源 <服务器>/artifacts/<系统名>/（suite <代号>-addon，组件 main）。布局不同时可在 make menuconfig 的 **Repositories** 或修改 args.sh 中的 CUSTOM_APT_KEY_URL、CUSTOM_APT_REPO_PATH、CUSTOM_APT_SUITE、CUSTOM_APT_COMPONENTS。

**deb 缓存**：当 KEEP_DOWNLOADED_DEBS=yes 时，make 与 make chroot 会把 apt-cache/live/ 直接 bind mount 到 Live 根的 /var/cache/apt/archives/（引导根 apt-cache/boot/ 仍沿用拷回方式）。apt 下载的任何 .deb 会实时落入缓存，不再需要装包后复制或装包前放回。挂载会在 cleanup_live_image/export_live_payload 之前卸载，宿主缓存不会进入 squashfs；每次退出 chroot 或构建失败时也会自动卸载。导出前仅清理构建残留（apt lists、日志、临时文件、构建时 SSH 密钥），chroot 文件保留到 make clean。只复用完整的 .deb，不会重复复制或覆盖；apt update 仍需联网。本功能应对重复构建测试或网络不稳定场景。

### 启动时的挂载清理提示

每次 make 都会先检查 new_building_os/ 或 official_ubuntu_os/ 下是否有残留挂载。**回车**继续构建，**Esc** 取消。构建过程保留 chroot 与缓存包直到 make clean，导出前仅清理构建残留。非交互环境（设置了 CI 或无 TTY）会自动继续。EXIT trap 会在退出或失败时尝试卸载挂载。

### SquashFS 压缩方法

根文件系统打包为 image/casper/filesystem.squashfs（Ubuntu casper 布局，Cubic 可直接识别）。压缩方法通过 make customize 或 make menuconfig 的 **Build Options** 设置：

| 方法        | 参数                                | 特点                                            |
| --------- | --------------------------------- | --------------------------------------------- |
| xz（默认）    | -comp xz -Xdict-size 100%         | 镜像最小但最慢；最大字典压缩率最高。xz 不支持 -Xcompression-level。 |
| zstd      | -comp zstd -Xcompression-level 19 | 压缩率接近 xz，速度快很多。                               |
| gzip      | -comp gzip -Xcompression-level 9  | 兼容性最好。                                        |
| lzo / lz4 | -comp lzo / -comp lz4             | 最快，但镜像明显更大。                                   |

低版本 squashfs-tools 可能不支持 zstd/lz4 或 -Xdict-size，遇到 unknown compression 请先升级。

### 许可证

GNU General Public License，详见 [LICENSE](LICENSE)。镜像中的 Ubuntu 软件包保留各自许可证（镜像内 /usr/share/doc/<package>/copyright）。
