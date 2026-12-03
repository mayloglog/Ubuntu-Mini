# Ubuntu 最小底座构建器（AnduinOS-2 分支）

本项目从 **AnduinOS-2** 分支而来，但目标已经改变：它不再生成 AnduinOS，而是生成一个**最小、可引导的 Ubuntu Live ISO**，作为后续用 [Cubic](https://cubic-wizard.github.io/) 自由定制的干净底座。

所有 AnduinOS 相关包名、品牌仓库、主题、原生安装器、Live hook 与持久化逻辑都已从当前构建链路中移除。

## 生成的镜像包含什么

- 通过 `debootstrap --variant=minbase` 生成的最小 Ubuntu 根文件系统。
- 少量通用 Ubuntu 组件：内核、Dracut、网络工具、apt/GPG 工具、基础硬件探测工具。
- 通用 Live initrd：`/boot/live-initrd.img`，由 Dracut 生成。Live 系统只装 Dracut；`initramfs-tools` 与 `dracut` 互斥（`Conflicts`），所以不会同时安装，否则 apt 会报依赖冲突。
- Ubuntu 官方签名的 shim / GRUB 引导文件（BIOS 与 UEFI）。
- 可选：来自用户自定义 APT 服务器及其签名 key 的软件包。

默认**不包含**桌面环境、显示管理器、AnduinOS 安装器、品牌 GRUB 主题、语言包集合或持久化 overlay。

Live initrd 只启用 `dmsquash-live` 与 `overlayfs` 模块，不包含负责持久化 overlay 的 `dmsquash-live-autooverlay`：后者在部分新版 Dracut 上会因 `check()` 失败而中断 initrd 生成。Live 启动参数中的 `rd.live.overlay` 由 `dmsquash-live` 自身提供（内存中的临时可写层，重启即丢弃），与持久化无关，因此保留。

Ubuntu 版本代号请到 https://launchpad.net/ubuntu/ 查询（每个版本页的 “Codename”），`make customize` 弹窗内也会提示该地址。

## 自定义配置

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

### APT 服务器：镜像还是自定义仓库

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

### 保留已下载 deb 包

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

## 启动时的挂载清理提示

每次执行 `make`（即运行 `./build.sh`）时，都会先弹出 whiptail 提示：

- 若发现 `new_building_os/` 或 `official_ubuntu_os/` 下残留的 `sys`、`proc`、`dev`、`dev/pts`、`run` 挂载，会逐条列出，并询问是否继续清理。
- 选择 **Yes**：卸载这些残留挂载，删除上一轮的构建目录，然后开始新构建。
- 选择 **No**：取消本次构建，不会试图在挂载未清理的状态下继续。
- 没有残留挂载时也会提示一次，说明没有需要清理的挂载。
- 非交互环境（无 TTY 或 `CI` 已设置）下不会等待输入，会自动继续清理。

此外，构建脚本注册了 `EXIT` trap：无论正常结束还是中途失败退出，都会再次尝试卸载本次构建创建的挂载。

## 构建

构建机需要 Ubuntu、Debian、Tuxedo 及其衍生版（例如 Linux Mint、Pop!_OS）。`make` 会读取 `/etc/os-release` 的 `ID` 与 `ID_LIKE` 判断发行版；如果是不支持的系统，会弹出提示框并在终端打印原因，然后终止构建。请以普通用户运行，并确保 `sudo` 可用。

目标版本代号默认必须与构建机的 Ubuntu 基础版本一致。`make` 优先读取 `/etc/os-release` 中的 `UBUNTU_CODENAME`（Linux Mint 也带这个字段），所以 Mint 不会用自身代号误判；若与 `args.sh` 里的 `TARGET_UBUNTU_VERSION` 不一致，会报错退出。

如果要**用低版本 Mint 构建高版本 ISO**（例如基于 `noble` 的 Mint 生成 `tenacious` 镜像），在 `make customize` 弹窗的「允许跨版本构建」中选择 `yes`（即 `ALLOW_CROSS_VERSION_BUILD=1`；也可直接编辑 `args.sh`）。此时版本不一致只会打印一条警告，不再终止。跨版本时请先把构建机上的 debootstrap 升到较新版本，否则它可能不认识目标 suite：

```bash
sudo apt update && sudo apt install --upgrade debootstrap
```

构建过程中真正决定目标系统版本的是 `TARGET_UBUNTU_VERSION`（debootstrap 的 suite 与 apt 源都用它），构建机自身的版本只影响上面这道校验，所以放开后不需要改其它脚本。

## SquashFS 压缩方法

Live 根文件系统会被打包成 `image/casper/filesystem.squashfs`，采用 Ubuntu 标准 casper 布局，因此生成的 ISO 可以直接被 Cubic 识别、解压和再定制。引导参数相应使用 `rd.live.dir=casper rd.live.squashimg=filesystem.squashfs`，由 Dracut 从这个路径加载根文件系统。压缩方法由 `SQUASHFS_COMPRESSION` 决定，可在 `make customize` 弹窗或 `make menuconfig` 的 **Build Options → SquashFS compression** 中选择：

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
make clean       # 清理构建产物与残留挂载
make bootstrap   # 检查构建环境并安装缺失依赖
```

## 目录结构

- `args.sh` — 构建配置，由各脚本读取。
- `customize.sh` — 上述 8 项配置的 whiptail 弹窗。
- `build.sh` — 主流程：debootstrap、chroot、Live 载荷、ISO 封装、挂载清理与 deb 缓存。
- `menuconfig.sh` — 完整 TUI 配置菜单。
- `mods/` — 按序执行的 chroot 模块，只保留通用 Ubuntu 载荷。
- `keys/` — 自动导入的自定义仓库签名 key。
- `apt-cache/` — 可选保留的 `.deb` 缓存。

原 AnduinOS 验收测试、品牌文档与 Logo/截图资源已从本分支移除；本工程只保留生成最小 Ubuntu 底座所需的文件。

## 许可证

本项目沿用 GNU General Public License，详见 [LICENSE](LICENSE)。镜像中包含的 Ubuntu 软件包保留各自许可证，可在镜像内 `/usr/share/doc/<package>/copyright` 查看。
