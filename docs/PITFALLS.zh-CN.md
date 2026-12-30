# Ubuntu-Mini 开发与构建避坑指南（中文）

> 适用对象：在多台机器上继续推进本项目的自己 / 协作者。
> 本文只记录**实际踩过的坑**与**当前代码中已固化的对策**，不重复 README 的用法说明。
> 对应代码状态：HEAD `ae3990c`（2026-12-13），与 `origin/master` 同步；`ae4b016`（12-11）之后只改了 README，构建脚本未变。构建脚本 `build.sh`。

---

## 快速索引

| 现象 / 需求 | 原因归类 | 章节 |
|---|---|---|
| git 缺失、克隆/推送报 429、502、TLS 中断 | 环境与网络 | [A1](#a1-环境与网络) |
| 推送被拒 "远端有本地没有的提交" | 协作 | [A2](#a2-远端分叉与推送) |
| 令牌（token）怎么处理 | 协作 | [A3](#a3-令牌使用) |
| `git status` 一堆文件"被修改"但内容没变 | 权限位 | [B1](#b1-权限位噪音) |
| 误提交了构建产物目录 | 目录管理 | [B2](#b2-禁止提交的目录与临时文件) |
| 装 `lsb-release-minimal` 报 `Unable to locate package` | 包名 | [B3](#b3-包名是-lsb-release-不是-lsb-release-minimal) |
| TUI 看不清、按钮没有选中提示 | whiptail/newt | [C1](#c1-whiptailnewt-可读性与按钮) |
| 列表选中行/复选框看不出焦点 | newt 配色键 | [C3](#c3-newt-无效配色键导致选中行无提示) |
| y/n 选项用左右键选不直观 | TUI | [C2](#c2-布尔配置改为-yn-输入框) |
| `make markiso` 找不到 | 命令改名 | [D1](#d1-make-markiso-已改名为-make-iso) |
| `make chroot` 后没生成 ISO，或改动被覆盖 | 命令语义 | [D2](#d2-chroot-与-iso-的职责边界) |
| ISO 启动掉进 `(initramfs)` / emergency shell | 启动链 | [E1](#e1-启动落入-initramfs-的根因链) |
| GRUB 里加了 `iso-scan/filename` 反而启动失败 | 启动链 | [E2](#e2-不要加-iso-scanfilename) |
| Hyper-V / VMware / VirtualBox / QEMU / Xen 下卡在找 ISO | 虚拟机 initrd 驱动 | [E3](#e3-虚拟机启动hyper-v-与其他-hypervisor-的存储驱动) |
| 装了 Cinnamon 后 initrd 被覆盖、启动失败 | dracut 冲突 | [G1](#g1-cinnamon--dracut-与-casper-冲突) |
| 系统装好后桌面版本对不上 | 跨版本 | [G2](#g2-跨版本构建的依赖陷阱) |
| apt-cache 只有几十 MB，但构建显示下载 1GB | apt 缓存 | [F1](#f1-apt-install-会删除下载的-deb) |
| `make iso` 后 deb 没进 `/apt-cache` | apt 缓存 | [F2](#f2-keep_downloaded_debs-是总开关) |
| 缓存里 deb 被重复复制 / 相互覆盖 | apt 缓存 | [F3](#f3-增量复制用-cp--a--n) |
| 清理把 deb 删掉了 | 清理策略 | [F4](#f4-清理只在导出前、且先备份-deb) |
| Secure Boot / TPM 2.0 机器启动是否有问题 | 固件 | [H1](#h1-secure-boot--tpm-20) |
| 上游提交要不要合并进来 | 上游关系 | [I1](#i1-与上游-anduinos-2-的关系) |
| 本机没 Ubuntu 构建机 / Cubic 认不出 ISO / `whiptail` 报错等本机特有坑 | 本机历史 | [J. 本机开发踩坑补充](#j-本机开发踩坑补充windows-宿主) |
| 新机器接手先做什么 | 交接 | [交接检查清单](#交接检查清单) |

---

## A. Git 协作与网络

### A1. 环境与网络

- **git 不存在**：构建机上先 `sudo apt install git`，不要试图用 Python 库（如 dulwich）代替——用户已明确要求**直接用 git 命令**，避免浪费 token 和时间。
- **克隆/推送偶发失败**：见过 429（限流）、502、TLS 连接中断。这些都是暂时性的，**直接重试**即可，重试前不需要改代码。
- 克隆地址：`https://github.com/mayloglog/Ubuntu-Mini`，分支 `master`。

### A2. 远端分叉与推送

- 曾出现远端有独立提交（`092e14a`）而本地也有改动，直接 push 被拒。
- 处理方式（保留本地改动、不产生合并提交）：

  ```bash
  git fetch origin
  git reset --soft origin/master
  git commit -m "说明本次改动"
  git push origin master
  ```

- 同步其他机器推进的代码时，先确认本地是否有改动：

  ```bash
  git status --short
  git fetch origin
  git rev-list --left-right --count HEAD...origin/master   # 左=本地领先，右=远程领先
  git pull --ff-only origin master
  ```

- 用 `--ff-only` 可防止意外产生合并提交；若因本地工作区脏而失败，先按 [B1](#b1-权限位噪音) 恢复。

### A3. 令牌使用

- token 只在 `git push` 时输入，**不要写入仓库配置或任何文件**，避免泄露。
- token 失效/过期时换新再推；推送成功后本地与 `origin/master` 应为 0/0。

---

## B. 工作区与文件管理

### B1. 权限位噪音

- 高频问题：多个 `.sh` 文件出现 `644 → 755` 变化，`git status` 显示"已修改"但 `git diff` 无内容。
- 来源：不同机器/编辑器/挂载方式保留了可执行位；Windows 编辑还可能引入 `\r`。
- 对策：
  - 同步前用 `git checkout -- .` 恢复噪音（确认没有真实内容改动后）。
  - 每个 make 目标都会先跑 `fix-perms`（`chmod +x`、去 `\r`），所以**仓库里的权限位不必手工修**。
  - 注意：`mods/99-casper-live-initrd/install.sh` 在仓库里是 `100644`，但 `mods/install_all_mods.sh` 用 `bash "$mod/install.sh"` 调用，不依赖可执行位，不影响构建。

### B2. 禁止提交的目录与临时文件

- `.gitignore` 已排除：`new_building_os/`、`official_ubuntu_os/`、`image/`、`dist/`、`apt-cache/`、`keys/`、`test-results/`、`__pycache__/`、`*.iso`、`.customize-*`。
- 提交前务必检查，不要把这些目录带进提交（用户多次强调）。
- 根目录曾残留 `.customize-args.44792` 临时文件（被 `.customize-*` 忽略），可安全删除。

### B3. 包名是 `lsb-release` 不是 `lsb-release-minimal`

- 12-04 另一台机器上构建时报 `Unable to locate package lsb-release-minimal`。
- 源码包名虽然叫 `lsb-release-minimal`，但 Ubuntu 里**可安装的二进制包名是 `lsb-release`**；`mods/01` 已改为 `lsb-release`。
- 身份生成并不严格依赖它（`distro-info-data` + codename 回退表才是权威），但装包失败会中断构建，所以这个坑必须避开。别看到源码包名就往 `apt install` 里填。

---

## C. TUI / 交互

### C1. whiptail/newt 可读性与按钮

- **配色**：默认 newt 配色对比度差，已在 `shared.sh` 改为高对比 `NEWT_COLORS`。
- **按钮焦点无视觉提示**：`NEWT_COLORS` 无法设置确认/取消按钮的焦点色——libnewt **没有 `actcompactbutton` 键**，所谓"焦点高亮"改法无效。
- 最终方案（已固化）：把按钮背景设成同色**隐藏按钮**，改用键盘约定，并在每个向导首个弹框顶部通过 `DIALOG_KEYS_HINT` 写明：

  ```
  Enter = confirm, Esc = exit
  ```

- 中文界面相应提示：`回车 = 确认，Esc = 退出`。

### C2. 布尔配置改为 y/n 输入框

- `Downloaded Package Cache`、`Cross-version Build`、menuconfig 的缓存项，原本是 yes/no 按钮，操作不直观。
- 已改为**通用输入框**：预填 `y`，接受 `y/yes/n/no`，说明文字写明 `Enter y or n (default: y)`。
- 好处：不依赖 dialog 专有的 `--form`，跨终端一致性更好。

### C3. newt 无效配色键导致选中行无提示

- 12-04 另一台机器上有人反馈：列表项"选中/未选中"看起来完全一样。
- 根因：`listboxselected`、`checkselected` **不是合法的 newt 调色板键**，会被静默忽略；`boldwhite` 这类前缀也不支持。
- 已改用真实存在的键：`actlistbox`、`sellistbox`、`actsellistbox`、`actcheckbox`、`actbutton`，焦点用蓝色、当前行/按钮用青色（当前代码里焦点色是 `black,yellow`）。
- 排查配色问题时先确认键名是否在 libnewt 支持的集合里，不要凭字面猜；改完 `shared.sh` 用 `bash -n` 验证。

---

## D. 构建流程与命令语义

### D1. `make markiso` 已改名为 `make iso`

- 早期新增的目标叫 `make markiso`，后来统一改为 `make iso`（内部参数 `--iso`）。
- 旧文档/旧笔记里的 `markiso` 都是过时说法，实际命令以 `makefile` 的 `.PHONY` 为准：`current clean bootstrap menuconfig customize fix-perms buildtorrent chroot iso help`。

### D2. chroot 与 iso 的职责边界

- `make chroot`：
  - 若 `new_building_os/` 不存在，会**先从头构建**到 chroot 阶段，但用 `build_from_scratch --no-iso` **跳过 squashfs 压缩和 ISO 生成**。
  - 挂载 `/dev`、`/run`、`/proc`、`/sys`、`/dev/pts`，退出时自动卸载。
  - **退出时不重建 initrd**——这是刻意设计，避免覆盖手工修改。
- `make iso`：
  - 是定制根系统后**唯一的 initrd 重建点**：重新挂载根文件系统，基于**最终** rootfs 重建 casper initrd，然后重新导出 `/casper/vmlinuz`、`initrd`、`filesystem.manifest`、`filesystem.squashfs`、`filesystem.size`，复用首次构建的已签名 EFI 引导文件并生成新 ISO。
  - 不会重跑 debootstrap / apt upgrade / mods/，手工修改不会被覆盖。
- 结论：**chroot 改完必须执行 `make iso`**，否则改动不会进 ISO；只跑 `make chroot` 不会更新 ISO。

---

## E. 启动链（Casper）

### E1. 启动落入 `(initramfs)` 的根因链

排查过程中确认了两层原因，都已在代码中修复：

1. **符号链接解析错误（关键）**：`export_live_payload` 原先在宿主机执行 `readlink -f new_building_os/vmlinuz`。由于 `/vmlinuz` 是**绝对符号链接**，宿主机上的 `readlink -f` 会把它解析到**宿主机的 `/boot`**，导致导出的内核/引导文件指向错误位置。
   - 修复：改成**在 chroot 内解析**：

     ```bash
     vmlinuz_link=$(sudo chroot new_building_os readlink -f /vmlinuz)
     initrd_link=$(sudo chroot new_building_os readlink -f /boot/initrd.img)
     ```

   - 另外加了**内核与 initrd 版本一致性检查**，避免两者版本不匹配。
2. **GRUB 参数顺序与关键字**：修正 `---` 位置，并确保**每条**启动项（含 Advanced Options）都显式带 `boot=casper`：

   ```
   linux /casper/vmlinuz boot=casper quiet splash ---
   ```

   Casper initrd 只认 `boot=casper`，靠自动探测定位 `/casper/filesystem.squashfs`；写成上游 Dracut 那套（`root=live:` / `rd.live.*`）就会掉进 initramfs shell。

### E2. 不要加 `iso-scan/filename=/$TARGET_NAME`

- `iso-scan/filename` 只适用于"ISO 放硬盘上用 GRUB loopback 启动"的场景。
- 本项目的 `/$TARGET_NAME` 标记文件只包含 `args.sh`，**不是 ISO 镜像**；直接挂载 ISO 时加这个参数反而会导致启动失败。
- `build_iso()` 最后还会拒绝封装**缺少 `scripts/casper`** 或**含 dracut 文件**的 initrd，作为最后一道防线。

### E3. 虚拟机启动：Hyper-V 与其他 Hypervisor 的存储驱动

> 来源：对照 [arch-mini 的 Hyper-V 坑](../arch-mini/docs/PITFALLS.zh-CN.md) 自查后加固；**尚未在各虚拟机实机启动验证**，下面记录的是配置层面的风险与当前固化对策。

- **arch-mini 的症状**：同一 ISO 在 VirtualBox 能启动，在 Hyper-V Gen 2（虚拟 DVD 走合成 SCSI）却卡在 `Waiting 10 seconds for device /dev/disk/by-uuid/<ISO_UUID>`，随后落入 `rootfs ~#` 救援 shell；`tdx: TDX not supported by the host platform` 只是无关提示。根因是 `mkinitcpio` 的 `autodetect` 只看到构建宿主的设备，initramfs 缺少 `hv_vmbus` / `hv_storvsc`。
- **本项目的差异与风险**：这里用的是 initramfs-tools + casper，`/etc/initramfs-tools/initramfs.conf` 固定 `MODULES=most`（不是 `autodetect`），因此**不存在必然失败的根因**；但 `mods/99-casper-live-initrd/install.sh` 用 `: > /etc/initramfs-tools/modules` 清空重写显式清单，原先只列了 `loop squashfs overlay isofs vfat sd_mod sr_mod cdrom ata_piix ahci libahci virtio_* usb_storage vboxvideo`，**完全没有 `hv_*`**，也没有构建期校验。一旦 `MODULES=most` 行为变化或有人改成 `MODULES=dep`、又或在 chroot 里手工追加过 `hv_*` 被清空重写，Hyper-V Gen 2 就会复现同样症状（casper 找不到 ISO/squashfs → `(initramfs)` shell）；`tdx` 提示同样可忽略。
- **当前对策**：显式清单已补 `hv_vmbus hv_storvsc hv_netvsc`（`hv_vmbus` 排最前，其余 `hv_*` 依赖它），并一并补上 VMware（`vmw_pvscsi mptspi mptsas vmxnet3`）、QEMU/KVM（`virtio_net nvme`）、Xen（`xen_blkfront xen_netfront`）及 `e1000e`。清单里的每个模块都会先按 `/lib/modules/$kernel_version` 过滤 `.ko*`，内核没编译的模块自动跳过，因此 amd64/arm64 都不会因缺模块而中断 `update-initramfs`；**不要加入内核未编译的 `hv_blkvsc`**（Hyper-V 合成 DVD/磁盘实际由 `hv_storvsc` 提供）。
- **构建期验证**：`mods/99` 在生成 initrd 后会用 `lsinitramfs` 打印实际进入镜像的 `hv_*` / `vmw_pvscsi` / `virtio_blk` / `xen_blkfront` / `nvme` / `sd_mod` / `sr_mod`，可直接从构建日志确认，不必先启动 ISO。启动时若仍卡在找设备，GRUB 进入 Advanced Options → Safe Graphics（`nomodeset`）不改变存储驱动，应改查 initrd 内容与虚拟机控制器类型（Hyper-V Gen 2 DVD 需在 SCSI 控制器下）。
- **引导封装自查**：amd64 由 `xorriso` 生成 BIOS（El Torito `boot/grub/bios.img`）+ UEFI（`EFI/efiboot.img` 内官方签名 `BOOTX64.EFI`）混合 ISO，覆盖 VirtualBox/VMware/Hyper-V Gen 1/Gen 2；arm64 是纯 UEFI（`BOOTAA64.EFI`），Hyper-V Gen 2 on ARM 同样需要上述 `hv_*` 驱动。

---

## F. apt 与 deb 缓存

### F1. `apt install` 会删除下载的 deb

- 现象：构建日志显示下载约 1GB，但 `/apt-cache` 只有约 60MB。
- 根因：mods 里用了 `apt install`，而 Ubuntu 的 apt 默认装完就删 `/var/cache/apt/archives/` 里的 `.deb`。缓存里只剩 debootstrap 的 base 包（live 97 + boot 84），1GB 中绝大部分其实是 `apt update` 的索引文件（`Contents-amd64` 等）。
- 修复（已固化）：
  - 脚本内所有 `apt` 命令改为 `apt-get`：`apt-get update`、`apt-get -y upgrade`、`apt-get install`。
  - 在 `setup_apt()` 写入配置，覆盖手工 chroot 里可能用到的 `apt install`：

    ```bash
    sudo tee "$root/etc/apt/apt.conf.d/99-keep-downloaded-debs" > /dev/null <<'EOF'
    Binary::apt::APT::Keep-Downloaded-Packages "true";
    EOF
    ```

- 改动提交：`4cf5edf`。

### F2. `KEEP_DOWNLOADED_DEBS` 是总开关

- `args.sh` 中 `KEEP_DOWNLOADED_DEBS="1"` 是**缓存功能的总闸**。
- 曾因恢复 `args.sh` 测试改动，默认值回到 `0`，导致 `preserve_deb_cache` 首行直接 `return`，`make iso` 后 deb 完全没复制。
- 修复提交：`b57f042`，把仓库默认值改为 `1`。
- **规则**：任何机器上若发现 deb 没进缓存，第一个检查的就是这个开关。

### F3. 增量复制用 `cp -a -n`

- `preserve_deb_cache` 和 `clean_all.sh` 都用 `cp -a -n`（`-n` = 不覆盖已存在文件）。
- 好处：缓存中已有的 `.deb` 直接跳过，多次构建不会重复复制或覆盖；也支持多机共享同一份缓存。
- 补充（12-08 改动）：构建与手工 chroot 会话期间，`mount_deb_cache()` 会把宿主 `apt-cache` **bind mount** 到 chroot 的 `/var/cache/apt/archives`，下载直接落进缓存、无需事后搬运；退出时 `umount_deb_cache()` 卸载。`clean_all.sh` 会先卸载再删 `new_building_os/`，否则会顺着挂载删掉宿主缓存。

### F4. 清理只在导出前、且先备份 deb

- 构建链中的清理命令已全部删除，**只保留 `make clean`** 作为显式清理入口。
- 保留 `cleanup_live_image()`：在 squashfs 导出前调用，顺序固定为：
  1. 先备份 live 与 boot 两个根的 `.deb`（`preserve_deb_cache` → `cp -a -n`）；
  2. 再清理 apt lists、pkgcache、日志、`/tmp`、root 缓存与 bash history、SSH host key、timezone、`usr-is-merged`。
- chroot 会话退出时也会执行一次备份（live 与 boot 两个根），确保 `make clean` 前缓存已落盘。
- **顺序不能反**：先清理会导致 deb 永久丢失。

---

## G. 桌面定制与 dracut 冲突

### G1. Cinnamon → dracut 与 Casper 冲突

- 高版本 Ubuntu（如 27.04 tenacious）的 Cinnamon 风味元包 `ubuntucinnamon-desktop` 会拉入 **dracut**，与 `casper/initramfs-tools` 的 Live 启动栈**互斥**（APT 层面 Conflicts）。
- 症状：桌面装完后 initrd 被 dracut 钩子覆盖，启动时掉进 emergency shell / initramfs。
- 已固化对策：
  - `mods/80-casper-live-initrd` 已重命名为 **`mods/99-casper-live-initrd`**，改为**最后执行**，无论装哪个桌面，最终 initrd 都与最终 rootfs 一致。
  - `make iso` 会在导出前基于最终 rootfs 重建 initrd（唯一重建点）；`build_iso()` 会拒绝含 dracut 文件或缺 `scripts/casper` 的 initrd。
  - 若根文件系统来自旧版脚本、里面只有 dracut，模块 99 会在重建前自动安装 `casper` 和 `initramfs-tools`（apt 无法自动解冲突时会移除 dracut）。
- 建议：如果确实要高版本底座 + Cinnamon，先在**较低版本**底座上装好 Cinnamon，再把 apt 源改为高版本代号，`apt-get update && apt-get dist-upgrade` 就地升级，最后**务必执行 `make iso`**。

### G2. 跨版本构建的依赖陷阱

- 默认要求目标代号与构建机 Ubuntu 基础版本一致（读取 `/etc/os-release` 的 `UBUNTU_CODENAME`，Mint 也带该字段）。
- 确实要跨版本时：
  - 在 `make customize` 中把 `ALLOW_CROSS_VERSION_BUILD` 设为 `yes`（只降为警告）；
  - 先执行 `sudo apt update && sudo apt install --upgrade debootstrap`。
- 构建机要求：Ubuntu、Debian、Tuxedo 及其衍生版（Mint、Pop!_OS 等），普通用户 + 可用 sudo；不支持系统会提示后终止。

---

## H. 安全启动与固件

### H1. Secure Boot / TPM 2.0

- **TPM 2.0 对 Live 启动没有影响**：TPM 只在磁盘加密、平台度量、BitLocker 等场景介入，Live ISO 不读 TPM。上游新增的 Windows BootNext + TPM 测试是"装好系统后与 Windows 双启动"的验收，与本项目的 Live 底版无关。
- 本项目从 Ubuntu 官方仓库现取**签名 shim、签名 GRUB、MokManager**（`shim-signed`、`grub-efi-*-signed`），内核是官方 `linux-image-generic`，与官方 Ubuntu Live USB 同源。
- **2026 年证书过渡**：`Microsoft Corporation UEFI CA 2011` 于 2026-06-26/27 过期，转向 `Microsoft UEFI CA 2023`。证书过期本身不使已有 shim 失效（固件只查签名是否在 `db`、不在 `dbx`），风险在于 shim 签名 CA 与固件信任库错配：
  - 2011-only shim + 只信任 2023 的新机 → 失败；
  - 2023-only shim + 只信任 2011 的旧机 → 失败；
  - **双签名 shim** → 通常都能启动。
- 现取官方签名引导程序的构建方式会自然跟随官方双签名更新，比冻结旧 shim 更安全。
- 验证命令：

  ```bash
  sbverify --list image/isolinux/live-efi/BOOTX64.EFI   # 看是否同时列出 2011 与 2023 CA
  mokutil --sb-state
  mokutil --db | grep -i 'Microsoft.*UEFI CA'
  ```

- 不要手动删除固件里的 2011 CA——微软明确警告这会让现有启动路径失效。
- 升级 shim / 签名 GRUB / 内核版本后，需重新验证 ISO 的 Secure Boot 兼容性。

---

## I. 与上游 AnduinOS-2 的关系

### I1. 哪些上游改动能拿来用

- 本项目从 AnduinOS-2 分叉，最后共享提交 `0811091`（12-02）。上游后来全面转向 **Dracut**，本项目为适配 Cubic **刻意保留 Casper**——这是产品定位差异，不是技术代差，不要试图"追平"启动栈。
- 判断标准：**凡依赖 `rd.live.*` / `rd.anduinos.*` / Dracut hook / 原生安装器 / `tests/` 的上游改动，一律不可移植**（本项目已删除整个 `tests/` 目录）。
- 可比对的通用经验只有：
  - SquashFS `-b 1M` 块的基准结论（小块收益 <1%，却让镜像增大 34–73MiB、USB 校验变慢）——反向印证本项目 `-b 1M` 的选择正确。
  - apt 保留 deb 缓存的思路（已落地，见 [F](#f-apt-与-deb-缓存)）。
- 佐证：Linux Mint 官方 ISO 在 2026 年仍用 `casper` + `boot=casper`，说明 Casper 对"可定制 Live 底版"是主流且稳健的选择。

---

## J. 本机开发踩坑补充（Windows 宿主）

> 本章由**本机 2026-12-03～12-08 的开发日志**补充。A～I 由另一台机器在 12-13 整理，已覆盖 git、TUI、缓存、启动链、dracut 冲突等主要坑；这里只收录本机特有、正文尚未成段记录的部分。
> 本机代码状态：`HEAD 476caa3`，与 `origin/master` 同步（0/0），下文涉及的修复均已提交推送。文档开头标注的 `ae3990c` 是 A～I 作者写文档时的状态，之后本仓库又有 README 修正和两次 `Add files via upload`，不必按它回退。

### J0. 本机最大的限制：没有 Ubuntu 构建机

本机是 **Windows + Git Bash**，工作区在 `D:\GitHub\AnduinOS-2`，跑不了 `debootstrap`、`apt`、`mksquashfs`、chroot mount，`make` 无法完整执行。因此：

- 本机 AI 能做的验证只有静态项：`bash -n`、`make -n` 目标展开、stub 模拟（dialog 输入、缓存复制、配色、GRUB 配置）、call-tree 检查。
- **实际 ISO 构建、VirtualBox 启动、Cubic 导入都由用户在 Ubuntu 构建机上完成**。不要声称"已验证构建成功"；验证到哪一步就如实说到哪一步。
- `.gitignore` 已排除构建产物，但 `.workbuddy/`（本项目数据目录）**不要删除、也不要提交**；本机日志就放在里面，提交前用 `git status --short` 逐项确认。

### J1. Cubic 认不出 ISO：`casper/` 布局 vs `LiveOS/`（本项目立身之本）

本项目是给 **Cubic** 定制用的最小 Ubuntu Live 底版。第一次构建成功后 Cubic 卡在 "Analyze source disk"，日志报 `casper directory Empty` / `squashfs file name Empty`，根因是 ISO 用了 dracut 风格的 `LiveOS/rootfs.squashfs`，而 Cubic 硬找 Ubuntu 标准的 `casper/filesystem.squashfs`（`filesystem.manifest`、`filesystem.size` 它认得，所以只有 squashfs 报空）。

- 修复：整个 Live payload 改为 Ubuntu 标准 `casper/` 布局 —— `image/casper/filesystem.squashfs`、`vmlinuz`、`initrd`、`filesystem.manifest`、`filesystem.size`、`README.diskdefines` 全部对齐；dracut 引导参数用 `rd.live.dir=casper rd.live.squashimg=filesystem.squashfs` 定位。当前 `build.sh` 中的 mksquashfs 目标已是 `image/casper/filesystem.squashfs`。
- 这是**布局改名**，squashfs 内容/压缩/启动流程没变；改完必须重新构建 ISO，Cubic 才会认。
- 关联坑：同一批构建还出现 ISO 被识别成 Debian/Ubuntu hybrid（`/etc/os-release` 是 Debian 底 + dracut Live initrd）。已加 `mods/03-ubuntu-identity-mod` 规范化 `ID=ubuntu`、`ID_LIKE=debian`、`UBUNTU_CODENAME`、`/etc/lsb-release`、`/etc/issue`，发行号用 `distro-info-data` + codename 回退表。别指望 debootstrap 出来的 os-release 天然是 Ubuntu。
- 早期还试过 dracut 的 `dmsquash-live-autooverlay` 模块，`check()` 失败（`Module 'dmsquash-live-autooverlay' cannot be installed`）；后来整体切回 casper + initramfs-tools，这个模块已不在代码里，不用再碰。

### J2. `whiptail` 的三个交互报错（本机逐个撞出来）

1. **`--form: 未知的选项`**：`make customize` 在目标机上直接失败，因为 **whiptail 不支持 `--form`**（那是 dialog 专有的）。已改成每个字段一个 `--inputbox`、缓存项用 `--yesno`；正文 C2 记了结果，这里补的是触发原因（whiptail 无 `--form`）。
2. **镜像 URL 被误判成签名仓库，报 7 个 curl 404**：用户填 `http://mirrors.aliyun.com/ubuntu`，旧脚本把任何 URL 都当"自定义签名仓库"去找 key，找不到就硬失败。已改为先用 `--menu` 让用户选 `Ubuntu mirror` 还是 `Custom signed repository`：mirror 模式只校验 `<server>/dists/<suite>/Release`、清空 `CUSTOM_APT_*`、不需要 key；custom 模式才探测 key，且 404 静默。另注意 whiptail/dialog 的 `--menu` 选择写 stderr，脚本里做了 `3>&1 1>&2 2>&3` 交换流。
3. **codename 用陈旧值导致校验错**：新增 `Ubuntu codename` 输入框（`TARGET_UBUNTU_VERSION`）时，mirror 校验必须用**刚输入的** codename，不能用 args.sh 里的旧值；`CUSTOM_APT_SUITE` 也要在 codename 写入之后派生。跨版本开关 `ALLOW_CROSS_VERSION_BUILD` 是第 7 个字段，专门解决老服务器 args.sh 没有该键导致的严格 codename 报错——`set_val` 会为旧文件**追加**缺失键。

### J3. OS 检测：从 `lsb_release -i` 迁移到 `/etc/os-release`

- 本机构建机是 Linux Mint，旧的 `lsb_release -i | grep Ubuntu|Debian|Tuxedo` 误判。已改为读 `/etc/os-release` 的 `ID` / `ID_LIKE`，Mint、Pop!_OS 等衍生版都能过；不支持的系统弹 whiptail `--msgbox` 并打印原因后退出。
- 宿主 codename 取值顺序固定为 `UBUNTU_CODENAME` → `VERSION_CODENAME` → `lsb_release -cs`，避免 Mint 自己的 codename 造成假性版本不匹配。
- 相关包名坑见正文 [B3](#b3-包名是-lsb-release-不是-lsb-release-minimal)：`lsb-release-minimal` 是源码包名，可安装的二进制包是 `lsb-release`。

### J4. apt/deb 缓存的四层防护与"删错 restore"事故

正文 F 已记缓存策略，这里补本机踩出来的具体事故与教训：

- **`apt install` 装完即删 deb**：1GB 下载只剩 ~60MB 缓存，绝大部分其实是 `apt update` 索引（`Contents-amd64`）。脚本内 apt 全部改 `apt-get`，并写 `99-keep-downloaded-debs` 覆盖手工 chroot 的 `apt install`（见正文 F1）。
- **`mods/85` 无条件删 archives**：`find /var/cache/apt/archives -mindepth 1 -delete` 在每次构建末尾清空 deb，而 mksquashfs 本来就排除该目录，删除毫无收益。已改为 `KEEP_DOWNLOADED_DEBS!=1` 才删、开启时只清 `lock`/`partial`。
- **`--cache-dir` 与 `restore_deb_cache` 是两个不同阶段，缺一不可**：`debootstrap --cache-dir` 只缓存 debootstrap 自己拉的少量 base 包（ca-certificates/wget/dbus-bin），**不会**把 ~1GB 的 `.deb` 喂进新 chroot 的 `/var/cache/apt/archives/` 供后续 `apply_mods` apt-install 用。本机曾误以为二者重复、删掉了 `restore_deb_cache`，导致 chroot 启动时缓存不被复制——已恢复，两者并存（current `build.sh` call-tree 同时列出 `--cache-dir=apt-cache/live` 与 `restore_deb_cache`）。
- **`clean_all.sh` 删 chroot 前必须先备份 deb**，否则 `make clean` 丢缓存；`cp -a -n` 跳过已有文件，支持多机共享。

### J5. `set -e` 下的两个"非致命却中断构建"

- **`systemctl disable ssh.service ssh.socket` 失败**：最小根里没有 openssh，`set -e` 下 `Failed to disable unit: Unit ... does not exist` 直接中止。已改为遍历 `/etc/systemd/system`、`/run/systemd/system`、`/lib/systemd/system`、`/usr/lib/systemd/system`，只 disable 确实存在的 unit 并 `|| true`（chroot 里 systemd 不是 PID 1，不能直接问它）。
- **locale 时序**：`args.sh` 早期把 `LC_ALL=en_US.UTF-8`，但 mod 82 才生成该 locale，之前的 dracut 步骤刷 `setlocale` 警告。已改用**始终存在**的 `C.UTF-8`（当前 `args.sh` 为 `LC_ALL=C.UTF-8` / `LANG=C.UTF-8`），镜像里仍由 mod 82 生成 `en_US.UTF-8`。

### J6. 压缩与 README 的两个本机约定

- **`mksquashfs` 的 xz 不支持 `-Xcompression-level`**：早期设 `xz -Xcompression-level 9` 报 `Unrecognised compressor option`；只有 zstd/gzip 支持该选项。xz 分支改为 `-comp xz -Xdict-size 100%`（字典=1M 块大小，压缩率最高），zstd/gzip/lzo/lz4 分支不变（见正文 quick ref 的压缩项）。
- **README 不用行内反引号**：用户明确 GitHub 上行尾的行内 `code` 渲染难看，已剥掉全部成对反引号（保留 fenced code block）。新增 README 内容时沿用这一风格；双语 README 顶部有语言切换行，中文在 `docs/README.zh-CN.md`（LICENSE 相对路径要写 `../LICENSE`）。
- **去品牌化残留**：本项目已从 AnduinOS 分叉为最小 Ubuntu 底版，曾集中清掉 APKG/APT 配置变量、`anduinos.sources`、GRUB 主题/品牌参数/29 地区菜单、AnduinOS initrd 路径、`tests/` 目录、`OSS.md`、`logo.svg` 等。看到上游品牌字样不要"恢复"，按正文 [I1](#i1-与上游-anduinos-2-的关系) 的定位判断。

---

## 交接检查清单

在新机器上接手时，按顺序确认：

1. `git status --short` 干净；`git rev-list --left-right --count HEAD...origin/master` 为 `0 0`。
2. 有权限位噪音时先 `git checkout -- .`（确认无真实内容改动）。
3. 确认 `args.sh`：
   - `KEEP_DOWNLOADED_DEBS="1"`（缓存总闸）；
   - `TARGET_UBUNTU_VERSION` 与构建机基础版本一致，或已开启 `ALLOW_CROSS_VERSION_BUILD`。
4. 确认 `makefile` 有 `chroot`、`iso` 目标，且 `fix-perms` 在每个目标前执行。
5. 确认 `mods/99-casper-live-initrd/install.sh` 存在且最后执行；没有 `mods/80-casper-live-initrd`。
6. 确认 `build.sh` 中：
   - `setup_apt` 写入 `99-keep-downloaded-debs`；
   - `export_live_payload` 在 **chroot 内**解析 `/vmlinuz`、`/boot/initrd.img`；
   - GRUB 每条启动项都带 `boot=casper`，且**没有** `iso-scan/filename`；
   - `cleanup_live_image` 先备份 deb 再清理；
   - `build_iso` 会校验 initrd 含 `scripts/casper` 且不含 dracut。
7. 所有 apt 命令均为 `apt-get`（`grep -nE '\bapt (install|update|upgrade)' build.sh mods` 应无输出）；`mods/01` 用 `lsb-release` 而非 `lsb-release-minimal`。
8. `shared.sh` 的 newt 配色只用合法键（`actlistbox`/`sellistbox`/`actsellistbox`/`actcheckbox`），不含 `listboxselected`/`checkselected`/`boldwhite`。
9. 提交前避开 `apt-cache/`、`dist/`、`new_building_os/`、`official_ubuntu_os/`、`image/` 等目录。
10. 构建后若要在新机（尤其 2026 年预装 Win11）上用，用 `sbverify --list` 检查 shim 双签名，并实测一次启动。
11. 定制完 rootfs 后一定执行 `make iso`；只跑 `make chroot` 不会更新 ISO。

---

## 附：关键命令速查

```bash
# 同步远端（先看状态，再快进）
git status --short
git fetch origin
git rev-list --left-right --count HEAD...origin/master
git pull --ff-only origin master

# 恢复权限位噪音
git checkout -- .

# 构建与定制
make bootstrap     # 检查依赖
make customize     # 配置 args.sh
make menuconfig    # 完整 TUI
make               # 从头完整构建（含 ISO）
make chroot        # 进入 Live 根；缺失时先构建但不生成 ISO
make iso           # 基于最终 rootfs 重建 initrd 并生成 ISO（改完必做）
make clean         # 唯一显式清理入口
make fix-perms     # 恢复可执行位与 Unix 行尾

# 缓存与启动检查
grep -n 'KEEP_DOWNLOADED_DEBS' args.sh
grep -n 'boot=casper' build.sh
sbverify --list image/isolinux/live-efi/BOOTX64.EFI
```
