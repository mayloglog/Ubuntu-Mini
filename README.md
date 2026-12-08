# Minimal Ubuntu Base Builder (AnduinOS-2 fork)

> Language / 语言: [English](#english) | [中文](#中文)

<a id="english"></a>

## English

This project is forked from **AnduinOS-2**, but its goal has changed: it no longer builds AnduinOS. Instead it produces a **minimal, bootable Ubuntu Live ISO** — a clean base for further customization with [Cubic](https://cubic-wizard.github.io/).

All AnduinOS package names, branded repositories, themes, native installer, Live hooks and persistence logic have been removed from the current build chain.

### What the generated image contains

- A minimal Ubuntu root filesystem built with `debootstrap --variant=minbase`.
- A small set of generic Ubuntu components: kernel, `initramfs-tools`/`casper`, network tools, apt/GPG tools, basic hardware discovery tools.
- A standard Ubuntu Live initrd built by `update-initramfs` with the casper scripts and exported as `/casper/initrd`. Dracut is deliberately not installed: it conflicts with `initramfs-tools` and its `root=live:CDLABEL=` / `rd.live.*` boot flow is not Ubuntu's standard Live flow.
- Canonical Ubuntu identity markers in `/etc/os-release`, `/etc/lsb-release`, `/etc/issue` and `/etc/issue.net` (`ID=ubuntu`, `ID_LIKE=debian`, `UBUNTU_CODENAME`), so the image is not detected as a Debian hybrid.
- Ubuntu's officially signed shim / GRUB boot files (BIOS and UEFI).
- Optionally: packages from a user-supplied APT server and its signing key.

By default it does **not** include a desktop environment, display manager, AnduinOS installer, branded GRUB theme, language-pack bundle, or persistent overlay.

The GRUB entries use Ubuntu casper boot: `/casper/vmlinuz boot=casper --- quiet splash` and `/casper/initrd`, with no `root=live:` or dracut-specific arguments. Do not add `iso-scan/filename=/<TARGET_NAME>`: that root file is only a marker containing `args.sh`, not an ISO image, and the option is for GRUB loopback booting an ISO stored on a hard disk. The casper initrd finds `/casper/filesystem.squashfs` automatically, and `.disk/casper-uuid` is generated for media identification. The initrd is rebuilt last, after every desktop-install mod, and verified to contain casper scripts but no dracut files.

Look up the Ubuntu release codename at https://launchpad.net/ubuntu/ (the "Codename" field on each release page). The `make customize` dialog also shows this address.

### Customizing the build

Run the terminal dialog before building:

```bash
make customize
```

The dialog uses input widgets supported by both `whiptail` and `dialog`, and does not rely on the `dialog`-only `--form`.

There are 8 fields:

| Field | Variable | Description |
| --- | --- | --- |
| System name | `TARGET_NAME` | Lowercase letters/digits/dot/underscore/hyphen. Used as hostname, ISO search file and default custom-repo path. |
| Display name | `TARGET_BUSINESS_NAME` | Human-readable name in ISO metadata and the Live boot menu; may contain spaces. |
| Version | `TARGET_BUILD_VERSION` | Written to ISO metadata, e.g. `1.0.0`, `2.0.0-beta1`. |
| Ubuntu codename | `TARGET_UBUNTU_VERSION` | The debootstrap suite, e.g. `tenacious`. Codename changes every release; the dialog points to https://launchpad.net/ubuntu/. A wrong value breaks the mirror check or apt update. |
| APT server | `APT_SOURCE` / `CUSTOM_APT_SERVER` | Optional; empty means Ubuntu repositories only. When set, choose the purpose: Ubuntu mirror (replaces system sources, no key needed) or custom signed repository (auto-detects and imports a key). |
| Keep downloaded .deb files | `KEEP_DOWNLOADED_DEBS` | `yes`/`no`. `yes` avoids re-downloading apt packages after an interrupted build. |
| Allow cross-version build | `ALLOW_CROSS_VERSION_BUILD` | `yes`/`no`. `yes` allows the target codename to differ from the build host (use `yes` when building a newer ISO on an older Mint). The dialog shows the host codename for comparison. |
| SquashFS compression | `SQUASHFS_COMPRESSION` | `xz` / `zstd` / `gzip` / `lzo` / `lz4`. Default `xz` (largest dictionary): smallest image but slowest; pick `zstd` for speed. |

#### APT server: mirror or custom repository

After entering the APT server URL, a second prompt asks for the purpose:

- **Ubuntu mirror** (e.g. `http://mirrors.aliyun.com/ubuntu`): the script checks `<server>/dists/<codename>/Release`, then writes the URL to `APT_SOURCE` as the system source for debootstrap and the Live root. Ubuntu's official keyring is still used; no custom signing key is probed.
- **Custom signed repository** (e.g. an internal artifacts server): the script writes the URL to `CUSTOM_APT_SERVER` and auto-detects the signing key.

When "custom signed repository" is selected, the script tries these key URLs in order, downloads the first valid key and saves a dearmored copy to `keys/custom-archive-keyring.gpg`:

```text
<server>/artifacts/certs/<system name>
<server>/artifacts/certs/<system name>.asc
<server>/artifacts/certs/custom
<server>/apt-key.gpg
<server>/public.key
<server>/gpg.key
<server>/key.asc
```

During the build the key is copied into the chroot and a deb822 source is generated for:

```text
<server>/artifacts/<system name>/   suite: <codename>-addon   component: main
```

If your server layout differs, edit these under `make menuconfig` → **Repositories**, or edit `args.sh` directly:

- `CUSTOM_APT_KEY_URL`
- `CUSTOM_APT_REPO_PATH`
- `CUSTOM_APT_SUITE`
- `CUSTOM_APT_COMPONENTS`

`make menuconfig` → **Build Options** can also toggle "keep downloaded .deb files".

#### Keeping downloaded .deb files

With `KEEP_DOWNLOADED_DEBS=yes`, the cache is protected at five levels:

1. **debootstrap stage**: pass `--cache-dir=apt-cache/live` (boot root: `apt-cache/boot`) to debootstrap. It checks the cache before downloading, reuses hits and writes new downloads there. This covers only the base packages debootstrap fetches itself (ca-certificates, wget, dbus-bin, etc.).
2. **After debootstrap, before apt installs**: copy `*.deb` from `apt-cache/live/` (boot root: `apt-cache/boot/`) into the new chroot's `/var/cache/apt/archives/`. **This is the key step that lets the later `apply_mods` `apt install` reuse the cache** — `--cache-dir` only covers debootstrap's base packages, not the bulk installed by apt later; without this step, ~1GB is re-downloaded every build.
3. **apt install stage**: right after `apply_mods`, snapshot `new_building_os/var/cache/apt/archives/*.deb` into `apt-cache/live/`. This does not wait for the next cleanup, so packages survive an interrupted build.
4. **Cleanup mod**: with caching on, `85-cleanup-mod` no longer deletes `.deb` in archives (only `lock`/`partial` temp files). mksquashfs already excludes `var/cache/apt/archives/*`, so keeping them does not enlarge the ISO.
5. **Manual cleanup**: `make clean` saves the cache before deleting the chroots, so a failed build followed by `make clean` does not lose downloaded packages.

Cache directories:

```text
apt-cache/live/   # packages downloaded for the Live root
apt-cache/boot/   # bootloader-related packages
```

On the next build, after debootstrap, these `.deb` files are placed back into the new chroot's `/var/cache/apt/archives/` (step 2 above) and apt reuses them.

Notes:

- Only complete `.deb` files are reused; partially downloaded temp files must be fetched again.
- `apt update` still needs network access; this option reduces repeated package downloads, not offline builds.
- With `no`, `85-cleanup-mod` empties archives and the next build deletes `apt-cache/`.
- If `Restored cached .deb files into the Live root` does not appear at build start, the restore step did not run: confirm the uploaded `build.sh` contains `restore_deb_cache` and that caching was selected in the dialog.
- If `apt-cache/live/` is much smaller than the actual download, an old script is likely in use: `85-cleanup-mod` empties archives unconditionally and debootstrap lacks `--cache-dir`. Confirm the fixes are uploaded and caching was selected.
- If a corrupt cached .deb breaks debootstrap/apt, clear `apt-cache/` and rebuild.
- A minimal base may not have openssh installed; `85-cleanup-mod` skips disabling `ssh.service`/`ssh.socket` in that case and no longer aborts the build.

### Startup mount-cleanup prompt

Every `make` (i.e. `./build.sh`) first shows a whiptail prompt:

- If stale `sys`, `proc`, `dev`, `dev/pts`, `run` mounts remain under `new_building_os/` or `official_ubuntu_os/`, they are listed and you are asked whether to continue cleaning.
- **Yes**: unmount those stale mounts, delete the previous build directories, then start a fresh build.
- **No**: cancel the build; it does not continue with mounts still in place.
- With no stale mounts, it still prompts once to say there is nothing to clean.
- In non-interactive environments (no TTY or `CI` set), it does not wait and cleans automatically.

The build script also registers an `EXIT` trap: on normal exit or failure, it tries again to unmount mounts created by the build.

### Building

The build machine needs Ubuntu, Debian, Tuxedo or a derivative (e.g. Linux Mint, Pop!_OS). `make` checks the distribution via `ID` and `ID_LIKE` in `/etc/os-release`; unsupported systems show a dialog, print the reason to the terminal and abort. Run as a normal user with working `sudo`.

By default the target codename must match the build host's Ubuntu base. `make` prefers `UBUNTU_CODENAME` from `/etc/os-release` (also present on Linux Mint), so Mint is not misjudged by its own codename; a mismatch with `TARGET_UBUNTU_VERSION` in `args.sh` aborts the build.

To **build a newer ISO on an older Mint** (e.g. a `noble`-based Mint producing `tenacious`), select `yes` for "Allow cross-version build" in `make customize` (`ALLOW_CROSS_VERSION_BUILD=1`; you can also edit `args.sh`). A mismatch then only prints a warning. Upgrade debootstrap first, or it may not recognize the target suite:

```bash
sudo apt update && sudo apt install --upgrade debootstrap
```

Only `TARGET_UBUNTU_VERSION` decides the target system version (debootstrap suite and apt sources both use it); the host version only affects the check above, so nothing else needs changing.

### SquashFS compression

The Live root is packed into `image/casper/filesystem.squashfs` using the Ubuntu-standard casper layout, so the generated ISO can be opened, extracted and re-customized directly by Cubic. Its boot entries use `/casper/vmlinuz boot=casper --- quiet splash` + `/casper/initrd`, without `root=live:` or dracut `rd.live.*` arguments. Compression is set by `SQUASHFS_COMPRESSION`, selectable in `make customize` or `make menuconfig` → **Build Options → SquashFS compression**:

| Method | Args | Notes |
| --- | --- | --- |
| `xz` (default) | `-comp xz -Xdict-size 100%` | Highest ratio, smallest image, slowest and most memory-hungry. xz does not support `-Xcompression-level`; the largest dictionary (equal to the 1M block size) gives the strongest xz. |
| `zstd` | `-comp zstd -Xcompression-level 19` | Ratio close to xz, much faster. |
| `gzip` | `-comp gzip -Xcompression-level 9` | Best compatibility. |
| `lzo` / `lz4` | `-comp lzo` / `-comp lz4` | Fastest, but noticeably larger image. |

Default is xz with the largest dictionary (`-Xdict-size 100%`, highest compression). If the build machine lacks memory or packing is too slow, choose `zstd`. Notes:

- xz does **not** support `-Xcompression-level` (only `zstd`/`gzip` do); passing it yields `Unrecognised compressor option`. The script generates the correct args per compressor.
- Older `squashfs-tools` may not support `zstd`/`lz4` or `-Xdict-size`. On `unknown compression` or unrecognized options, upgrade `squashfs-tools` or temporarily try `-comp xz` without `-Xdict-size`.

```bash
cd /path/to/AnduinOS-2
make customize
make
```

Artifacts are written to `dist/`: the ISO and a matching `.sha256` file.

Files edited on Windows may lose the executable bit and gain CRLF endings. Every `make` target first runs `fix-perms` to `chmod +x` and strip `\r`; `build.sh`, `customize.sh` and `menuconfig.sh` also apply the same fix at startup, so `make` works even after uploading without execute permissions.

Common commands:

```bash
make customize   # system name, display name, version, Ubuntu codename, APT server, deb cache
make menuconfig  # full terminal config menu
make chroot      # enter the Live chroot by hand; rebuilds the casper initrd on exit
make iso         # repackage the customized chroot; rebuilds initrd again + final check
make clean       # clean build artifacts and stale mounts
make bootstrap   # check the build environment and install missing dependencies
make fix-perms   # restore executable bits and Unix line endings
```

### Customizing inside the chroot

If you add a desktop or other packages by hand, use `make chroot` instead of entering the chroot yourself. It mounts the filesystems, drops you into a shell, and after you type `exit` it automatically rebuilds the standard Ubuntu casper initrd from the final root filesystem and verifies that it contains `scripts/casper` and no dracut files. It also refreshes `image/casper/initrd` if a build tree already exists. This avoids the classic failure where a hand-installed desktop (for example Cinnamon) triggers an initramfs hook that leaves a stale or dracut initrd in the ISO.

A final check runs again in `build_iso()`, so an initrd without casper scripts or with dracut files aborts the ISO build instead of producing an unbootable image. `exit` itself cannot be hooked reliably inside the chroot (it is a shell builtin), which is why the rebuild lives in the wrapper script.

For a two-step workflow, run a full `make` once first, then:

```bash
make chroot   # install Cinnamon / other packages, then type exit
make iso      # repackage from that customized rootfs
```

`make iso` deliberately skips `clean`, `debootstrap` and the mods phase, so your chroot changes are preserved. It remounts the rootfs, rebuilds the casper initrd from the FINAL rootfs, re-exports the payload (so newly installed packages really enter `filesystem.squashfs`), and only then calls `build_iso()` with its final casper/no-dracut gate. Do **not** use plain `make` after `make chroot` — that starts a full rebuild and discards your customization.

### Directory layout

- `args.sh` — build configuration read by the scripts.
- `customize.sh` — whiptail dialog for the 8 settings above.
- `build.sh` — main flow: debootstrap, chroot, Live payload, ISO packaging, mount cleanup and deb cache.
- `enter-chroot.sh` — enter the chroot for manual customization and rebuild the casper initrd on exit.
- `menuconfig.sh` — full TUI config menu.
- `mods/` — ordered chroot modules; only generic Ubuntu payload remains.
- `keys/` — auto-imported signing keys for custom repositories.
- `apt-cache/` — optional persistent `.deb` cache.

The original AnduinOS acceptance tests, branding docs and logo/screenshot assets have been removed from this fork; only files needed to produce a minimal Ubuntu base remain.

### License

This project uses the GNU General Public License; see [LICENSE](LICENSE). Ubuntu packages in the image keep their own licenses, viewable at `/usr/share/doc/<package>/copyright` inside the image.

---

<a id="中文"></a>

## 中文

本项目从 **AnduinOS-2** 分支而来，但目标已经改变：它不再生成 AnduinOS，而是生成一个**最小、可引导的 Ubuntu Live ISO**，作为后续用 [Cubic](https://cubic-wizard.github.io/) 自由定制的干净底座。

所有 AnduinOS 相关包名、品牌仓库、主题、原生安装器、Live hook 与持久化逻辑都已从当前构建链路中移除。

### 生成的镜像包含什么

- 通过 `debootstrap --variant=minbase` 生成的最小 Ubuntu 根文件系统。
- 少量通用 Ubuntu 组件：内核、`initramfs-tools`/`casper`、网络工具、apt/GPG 工具、基础硬件探测工具。
- 标准 Ubuntu Live initrd：由 `update-initramfs` 配合 casper 脚本生成，导出为 `/casper/initrd`。故意不安装 Dracut：它与 `initramfs-tools` 互斥，而且 `root=live:CDLABEL=` / `rd.live.*` 也不是 Ubuntu 标准 Live 引导方式。
- 规范的 Ubuntu 身份标识：`/etc/os-release`、`/etc/lsb-release`、`/etc/issue` 与 `/etc/issue.net` 均写明 `ID=ubuntu`、`ID_LIKE=debian`、`UBUNTU_CODENAME`，不会被识别成 Debian 混合体。
- Ubuntu 官方签名的 shim / GRUB 引导文件（BIOS 与 UEFI）。
- 可选：来自用户自定义 APT 服务器及其签名 key 的软件包。

默认**不包含**桌面环境、显示管理器、AnduinOS 安装器、品牌 GRUB 主题、语言包集合或持久化 overlay。

GRUB 启动项采用 Ubuntu casper 引导：`/casper/vmlinuz boot=casper --- quiet splash` 加 `/casper/initrd`，不带 `root=live:` 或 dracut 专用参数。不要添加 `iso-scan/filename=/<TARGET_NAME>`：根目录下那个文件只是包含 `args.sh` 的标记文件，不是 ISO 镜像；该参数只用于从硬盘上的 ISO 文件做 GRUB loopback 启动。casper initrd 会自动查找 `/casper/filesystem.squashfs`，同时生成 `.disk/casper-uuid` 用于识别介质。initrd 会在所有桌面安装模块之后最后重建，并校验其中含有 casper 脚本且不含 dracut 文件。

Ubuntu 版本代号请到 https://launchpad.net/ubuntu/ 查询（每个版本页的 “Codename”），`make customize` 弹窗内也会提示该地址。

### 自定义配置

构建前运行终端弹窗：

```bash
make customize
```

弹窗使用 `whiptail` / `dialog` 都支持的通用输入框逐项询问，不依赖 `dialog` 专有的 `--form`。

弹窗包含 8 项：

| 项目 | 对应变量 | 说明 |
| --- | --- | --- |
| 系统名 | `TARGET_NAME` | 小写字母/数字/点/下划线/连字符。用作主机名、ISO 搜索文件和自定义仓库默认路径。 |
| 显示名 | `TARGET_BUSINESS_NAME` | 出现在 ISO 元数据和 Live 启动菜单中的可读名称，可含空格。 |
| 系统版本 | `TARGET_BUILD_VERSION` | 写入 ISO 元数据，例如 `1.0.0`、`2.0.0-beta1`。 |
| Ubuntu 版本代号 | `TARGET_UBUNTU_VERSION` | debootstrap 使用的 suite，例如 `tenacious`。版本代号每版都变，弹窗内会提示到 https://launchpad.net/ubuntu/ 查询；填错会导致镜像检查或 apt 更新失败。 |
| APT 服务器 | `APT_SOURCE` / `CUSTOM_APT_SERVER` | 可选。留空则只使用 Ubuntu 官方源。填写后需要选择用途：Ubuntu 镜像（替换系统源，无需 key）或自定义签名仓库（自动探测并导入 key）。 |
| 保留已下载 deb 包 | `KEEP_DOWNLOADED_DEBS` | `yes`/`no`。设为 `yes` 可让中断后的构建不再重新下载 apt 包。 |
| 允许跨版本构建 | `ALLOW_CROSS_VERSION_BUILD` | `yes`/`no`。设为 `yes` 后，目标 Ubuntu 代号可与构建机不一致（低版本 Mint 构建高版本 ISO 时选 `yes`）。弹窗会显示构建机当前代号供对照。 |
| SquashFS 压缩方法 | `SQUASHFS_COMPRESSION` | `xz` / `zstd` / `gzip` / `lzo` / `lz4`。默认 `xz`（最大字典），压缩率最高、镜像最小但最慢；追求构建速度可选 `zstd`。 |

#### APT 服务器：镜像还是自定义仓库

填写 APT 服务器 URL 后会再弹出一个选择：

- **Ubuntu 镜像**（例如 `http://mirrors.aliyun.com/ubuntu`）：脚本检查 `<服务器>/dists/<Ubuntu codename>/Release` 是否可访问，然后把该 URL 写入 `APT_SOURCE` 作为 debootstrap 与 Live 根文件系统的系统源。仍使用 Ubuntu 官方 keyring，**不会**探测自定义签名 key。
- **自定义签名仓库**（例如内部 artifacts 服务器）：脚本把 URL 写入 `CUSTOM_APT_SERVER`，并自动探测签名 key。

选择“自定义签名仓库”后，脚本会依次尝试以下 key 地址，下载第一个有效 key，并把 dearmor 后的副本保存到 `keys/custom-archive-keyring.gpg`：

```text
<服务器>/artifacts/certs/<系统名>
<服务器>/artifacts/certs/<系统名>.asc
<服务器>/artifacts/certs/custom
<服务器>/apt-key.gpg
<服务器>/public.key
<服务器>/gpg.key
<服务器>/key.asc
```

构建时该 key 会被复制进 chroot，并生成指向以下位置的 deb822 源：

```text
<服务器>/artifacts/<系统名>/   suite: <Ubuntu codename>-addon   component: main
```

如果服务器布局不同，可在 `make menuconfig` 的 **Repositories** 中，或直接编辑 `args.sh`，修改：

- `CUSTOM_APT_KEY_URL`
- `CUSTOM_APT_REPO_PATH`
- `CUSTOM_APT_SUITE`
- `CUSTOM_APT_COMPONENTS`

`make menuconfig` 的 **Build Options** 也可以单独切换“保留已下载 deb 包”。

#### 保留已下载 deb 包

`KEEP_DOWNLOADED_DEBS=yes` 时，缓存会在五个层面被保护：

1. **debootstrap 阶段**：给 debootstrap 传入 `--cache-dir=apt-cache/live`（引导根对应 `apt-cache/boot`）。它在下载前先查缓存、命中则直接复用，新下载的包也会写入缓存。这只覆盖 debootstrap 自己拉取的基础包（ca-certificates、wget、dbus-bin 等）。
2. **debootstrap 之后、apt 装包之前**：把 `apt-cache/live/`（引导根为 `apt-cache/boot/`）里的 `*.deb` 拷进新 chroot 的 `/var/cache/apt/archives/`。**这一步才是让后续 `apply_mods` 的 `apt install` 复用缓存的关键**——`--cache-dir` 只管 debootstrap 的基础包，管不到 apt 后续安装的大批量包；缺了这一步，每轮构建都会重新下载约 1GB。
3. **apt 装包阶段**：`apply_mods` 结束后，立即把 `new_building_os/var/cache/apt/archives/` 中的 `*.deb` 快照到 `apt-cache/live/`。这一步不等到下一轮清理，所以即使构建中途失败，已下载的包也不会丢。
4. **清理模块末尾**：`85-cleanup-mod` 在开启缓存时**不再删除** archives 里的 `.deb`（只清掉 `lock`、`partial` 等临时文件）。镜像打包本来就通过 mksquashfs 的 `-e "var/cache/apt/archives/*"` 排除该目录，所以保留这些包不会让 ISO 变大。
5. **手动清理时**：`make clean` 在删除 chroot 前也会先保存缓存，因此构建失败后执行 `make clean` 不会丢掉已下载的包。

缓存目录：

```text
apt-cache/live/   # Live 根文件系统下载的包
apt-cache/boot/   # 引导加载器相关包
```

下一次构建完成 `debootstrap` 后，这些 `.deb` 会被放回新 chroot 的 `/var/cache/apt/archives/`（即上面第 2 步），apt 会直接复用它们。

注意：

- 只复用完整的 `.deb` 文件，断点处未下载完的临时文件仍然需要重新获取。
- `apt update` 仍需要网络；该选项减少的是软件包重复下载，不是完全离线构建。
- 设为 `no` 时，`85-cleanup-mod` 会清空 archives，下一次构建也会删除 `apt-cache/`。
- 如果构建开头没有出现 `Restored cached .deb files into the Live root`，说明恢复步骤没执行：确认已上传新版 `build.sh`（含 `restore_deb_cache`），且弹窗里确实选择了保留缓存。
- 如果某次构建结束后 `apt-cache/live/` 的体积远小于实际下载量，通常是用了旧版脚本：`85-cleanup-mod` 会无条件清空 archives，且 debootstrap 没用 `--cache-dir`。确认这些改动已上传，且弹窗里确实选择了保留缓存。
- 如果缓存里的 deb 疑似损坏导致 debootstrap/apt 报错，手动清空 `apt-cache/` 后重建即可。
- 最小化底座可能没有安装 openssh，此时 `85-cleanup-mod` 会跳过禁用 `ssh.service`/`ssh.socket`，不会再让构建中断。

### 启动时的挂载清理提示

每次执行 `make`（即运行 `./build.sh`）时，都会先弹出 whiptail 提示：

- 若发现 `new_building_os/` 或 `official_ubuntu_os/` 下残留的 `sys`、`proc`、`dev`、`dev/pts`、`run` 挂载，会逐条列出，并询问是否继续清理。
- 选择 **Yes**：卸载这些残留挂载，删除上一轮的构建目录，然后开始新构建。
- 选择 **No**：取消本次构建，不会试图在挂载未清理的状态下继续。
- 没有残留挂载时也会提示一次，说明没有需要清理的挂载。
- 非交互环境（无 TTY 或 `CI` 已设置）下不会等待输入，会自动继续清理。

此外，构建脚本注册了 `EXIT` trap：无论正常结束还是中途失败退出，都会再次尝试卸载本次构建创建的挂载。

### 构建

构建机需要 Ubuntu、Debian、Tuxedo 及其衍生版（例如 Linux Mint、Pop!_OS）。`make` 会读取 `/etc/os-release` 的 `ID` 与 `ID_LIKE` 判断发行版；如果是不支持的系统，会弹出提示框并在终端打印原因，然后终止构建。请以普通用户运行，并确保 `sudo` 可用。

目标版本代号默认必须与构建机的 Ubuntu 基础版本一致。`make` 优先读取 `/etc/os-release` 中的 `UBUNTU_CODENAME`（Linux Mint 也带这个字段），所以 Mint 不会用自身代号误判；若与 `args.sh` 里的 `TARGET_UBUNTU_VERSION` 不一致，会报错退出。

如果要**用低版本 Mint 构建高版本 ISO**（例如基于 `noble` 的 Mint 生成 `tenacious` 镜像），在 `make customize` 弹窗的「允许跨版本构建」中选择 `yes`（即 `ALLOW_CROSS_VERSION_BUILD=1`；也可直接编辑 `args.sh`）。此时版本不一致只会打印一条警告，不再终止。跨版本时请先把构建机上的 debootstrap 升到较新版本，否则它可能不认识目标 suite：

```bash
sudo apt update && sudo apt install --upgrade debootstrap
```

构建过程中真正决定目标系统版本的是 `TARGET_UBUNTU_VERSION`（debootstrap 的 suite 与 apt 源都用它），构建机自身的版本只影响上面这道校验，所以放开后不需要改其它脚本。

### SquashFS 压缩方法

Live 根文件系统会被打包成 `image/casper/filesystem.squashfs`，采用 Ubuntu 标准 casper 布局，因此生成的 ISO 可以直接被 Cubic 识别、解压和再定制。启动项使用 `/casper/vmlinuz boot=casper --- quiet splash` 加 `/casper/initrd`，不带 `root=live:` 或 dracut 的 `rd.live.*` 参数。压缩方法由 `SQUASHFS_COMPRESSION` 决定，可在 `make customize` 弹窗或 `make menuconfig` 的 **Build Options → SquashFS compression** 中选择：

| 方法 | 参数 | 特点 |
| --- | --- | --- |
| `xz`（默认） | `-comp xz -Xdict-size 100%` | 压缩率最高、镜像最小，但打包最慢、占用内存最多。xz 压缩器不支持 `-Xcompression-level`，改用最大字典（等于 1M 块大小）达到最高压缩。 |
| `zstd` | `-comp zstd -Xcompression-level 19` | 压缩率接近 xz，速度快很多。 |
| `gzip` | `-comp gzip -Xcompression-level 9` | 兼容性最好。 |
| `lzo` / `lz4` | `-comp lzo` / `-comp lz4` | 最快，但镜像明显更大。 |

默认是 xz 的最大字典（`-Xdict-size 100%`，最高压缩格式）。如果构建机内存不足或嫌打包太慢，可改选 `zstd`。注意：

- xz 压缩器**不支持** `-Xcompression-level`（只有 `zstd`/`gzip` 支持），传入会报 `Unrecognised compressor option`。脚本已针对各压缩器分别生成正确参数。
- 低版本 `squashfs-tools` 可能不支持 `zstd`/`lz4` 或 `-Xdict-size`，遇到 `unknown compression` 或未识别选项时请先升级 `squashfs-tools`，或临时改用 `-comp xz`（不带 `-Xdict-size`）验证。

```bash
cd /path/to/AnduinOS-2
make customize
make
```

产物位于 `dist/`：ISO 文件与同名 `.sha256` 校验文件。

如果文件是在 Windows 上编辑后上传的，可能丢失可执行位并带上 CRLF 行尾。`make` 的每个目标都会先执行 `fix-perms`，自动 `chmod +x` 并去除 `\r`；`build.sh`、`customize.sh`、`menuconfig.sh` 启动时也会调用同一修复逻辑。因此即使上传后没有执行权限，也可以直接用 `make` 驱动。

常用命令：

```bash
make customize   # 系统名、显示名、版本、Ubuntu 代号、APT 服务器、deb 缓存选项
make menuconfig  # 完整终端配置菜单
make chroot      # 手动进入 Live chroot，退出时自动重建 casper initrd
make iso         # 从定制后的 chroot 重新打包，并再次重建 + 最终校验 initrd
make clean       # 清理构建产物与残留挂载
make bootstrap   # 检查构建环境并安装缺失依赖
make fix-perms   # 恢复可执行位与 Unix 行尾
```

### 在 chroot 内手动定制

如果要手动安装桌面或其它软件包，请用 `make chroot`，不要自己直接 chroot 进去。它会挂载所需文件系统、进入 shell，当你输入 `exit` 后，自动基于**最终**根文件系统重建标准 Ubuntu casper initrd，并校验其中含有 `scripts/casper`、且不含任何 dracut 文件；如果已有构建目录，还会刷新 `image/casper/initrd`。这样可避免一个常见故障：手动装的桌面（例如肉桂 Cinnamon）触发 initramfs 钩子，把过期或 dracut 版本的 initrd 遗留在 ISO 中导致无法启动。

`build_iso()` 里还会再做一次最终校验——缺少 casper 脚本或含 dracut 文件的 initrd 会直接终止打包，不会产出不可启动的镜像。`exit` 本身无法在 chroot 内可靠挂钩（它是 shell 内建命令），因此重建逻辑放在包装脚本中。

分两步定制时，先完整跑一次 `make`，之后：

```bash
make chroot   # 安装肉桂等软件包，完成后输入 exit
make iso      # 基于定制后的根文件系统重新打包
```

`make iso` 会刻意跳过 `clean`、`debootstrap` 和 mods 阶段，因此 chroot 里的改动不会被丢弃。它会重新挂载根文件系统、基于**最终**根文件系统重建 casper initrd、重新导出载荷（让新装的软件包真正进入 `filesystem.squashfs`），最后才调用带 casper/无 dracut 终检的 `build_iso()`。请勿在 `make chroot` 之后直接运行普通 `make`——那会从头完整重建并清掉你的定制内容。

### 目录结构

- `args.sh` — 构建配置，由各脚本读取。
- `customize.sh` — 上述 8 项配置的 whiptail 弹窗。
- `build.sh` — 主流程：debootstrap、chroot、Live 载荷、ISO 封装、挂载清理与 deb 缓存。
- `enter-chroot.sh` — 进入 chroot 手动定制，退出时重建 casper initrd。
- `menuconfig.sh` — 完整 TUI 配置菜单。
- `mods/` — 按序执行的 chroot 模块，只保留通用 Ubuntu 载荷。
- `keys/` — 自动导入的自定义仓库签名 key。
- `apt-cache/` — 可选保留的 `.deb` 缓存。

原 AnduinOS 验收测试、品牌文档与 Logo/截图资源已从本分支移除；本工程只保留生成最小 Ubuntu 底座所需的文件。

### 许可证

本项目沿用 GNU General Public License，详见 [LICENSE](LICENSE)。镜像中包含的 Ubuntu 软件包保留各自许可证，可在镜像内 `/usr/share/doc/<package>/copyright` 查看。
