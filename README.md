# Quickgui Pro

一台 `30 GiB` 内存的 Arch Linux 主机上，同时养着三台异构虚拟机，日子久了全乱套。Windows 11 跑在 `libvirt` 里，macOS Tahoe 26.7 靠 `reims-vgpu` 驱动 Metal 3 加速，OpenHarmony 7.0 走自带的 `run.sh` 脚本。三套工具互不相认，`virt-manager` 认不出 `reims-vgpu` 私有显卡，每次切环境都要翻三组命令。

最要命的是内存账本。`mac` 启动时自带 `prealloc=on`，一开机直接锁死 `12 GiB` 共享内存。Windows 再分走 `8 GiB`，两台同开，宿主机的 `4.9 GiB` Swap 直接被挤到只剩 `148 KiB`，核显还得从同一份主内存里划走显存，整台机器卡到鼠标掉帧。

折腾几轮以后，我干脆把桌面端卸了 `virt-manager`，拉来上游 `Quickemu` 和 `Quickgui` 源码做了一遍二次开发。新改出来的这版叫 **Quickgui Pro**，在一个粉红顶栏的桌面窗口里同时管起 `libvirt`、`reims-ctl`、`OpenHarmony` 和原生 `Quickemu` 镜像，顺手把四套宿主机控制脚本也塞进了右键菜单。

![Quickgui Pro 界面实拍](docs/quickgui-pro.png)

## 改了哪些地方，踩过哪些坑

原版 `Quickgui` 做得很轻巧，但在每天真要挂着多台虚拟机干活时，总差那么几口气。这次动手改代码，挑的都是自己刚踩完的真坑。

第一刀砍在统一调度层 [quickemu-pro-lib.sh](quickemu/quickemu-pro-lib.sh)。原版脚本只认它自己生成的磁盘目录，我在 `quickemu` 入口加上了后端分发器，按 `.conf` 里的 `backend` 字段自动分流到 `virsh`、`reims-ctl`、`OpenHarmony` 启动器或原版流程，又加了一个 `quickemu --list-json` 子命令，每 4 秒扫一次 `/proc/meminfo`、`/proc/loadavg` 和各台 QEMU 进程的实时 `CPU %` 与 `RSS` 内存。现在打开主界面一眼能看见宿主机还剩多少内存，可用内存跌破 `4 GiB` 时卡片上方直接亮橙色提示，省得再手滑多开一台触发 OOM。

OpenHarmony 7.0 在 COSMIC 的 Wayland 桌面上折腾得最久。用 QEMU 11.1 的 SDL 后端直接黑屏；切到 GTK 以后随手传了一个 `400x800`，系统内部偏偏算成 `401x800` 的奇数宽度，导致 `virtio-gpu-pci` 拒绝激活，窗口黑底白字挂着一句 `Display output is not active.`；好不容易出了画面，系统每过 `600000ms` 又自己休眠成 `INACTIVE`。最后我在启动脚本里写死 `GDK_BACKEND=x11` 配 `360x720` 标准分辨率，拉起后自动等 `hdc` 就绪，再跑一段每 300 秒唤醒一次屏幕的保活循环，顺手帮你上滑解锁进桌面。

macOS 那边顺手接进了 `virbr0` 网桥，又加了硬件级操控脚本 `mac-vm-ctl` 和桌面无障碍脚本 `mac-desktop`。之前 macOS 用 QEMU 默认的用户态 NAT 叠宿主机代理时，`akd` 登录进程死活要在 UDP 443 QUIC 上卡满 `60000ms` 超时。改走 `virbr0` 并把配置压到 `4` 核 `8 GiB`、`1440x900` 分辨率，再关掉 Spotlight 索引和系统透明动效后，待机实时 CPU 降到了 `42.9%`。现在无论是关机状态下直接在界面弹窗改核数和内存，还是开机卡在 FileVault 锁屏时点一下菜单里的“唤醒 / 一键解锁”，都能直接应付。

前端界面顺带补全了全套简体中文翻译文件 [zh_CN.po](quickgui/assets/i18n/zh_CN.po)，修掉了原版浅色模式下左侧菜单文字发灰看不清的问题，还给终端按钮加上了 `cosmic-term`、`kitty`、`foot`、`wezterm` 探测。至于受保护的生产虚拟机，只要在配置文件里标上 `protected="true"`，界面里的删除按钮默认锁死，手滑点不到。

## 四端支持与扩展能力对照

| 虚拟机类型 | 配置文件 `backend` | 画面显示方式 | 宿主机命令行操控桥接 | 已接入 GUI 动作 |
|---|---|---|---|---|
| Windows 11 | `libvirt` | SPICE (`spicy`) | `ego-desktop` | 启动、安全关机、强杀、截图、Agent 状态、配置编辑 |
| macOS Tahoe | `reims` | `reims-vgpu` (Metal 3) | `mac-desktop` 与 `mac-vm-ctl` | 启动、关机、窗口置前、一键解锁、截图、SSH 终端、硬件调参 |
| OpenHarmony 7.0 | `openharmony` | `Virtio-GPU` (`GDK_BACKEND=x11`) | `ohos-ctl` (`hdc` Root) | 启动、自动唤醒保活、关机、窗口置前、一键解锁、截图、HDC Shell |
| 常规 Linux 与其他镜像 | `quickemu` | SPICE / GTK | SSH 端口探测 | `quickget` 在线拉取、启停、终端连接、磁盘管理 |

## 仓库目录结构

```text
quickgui-pro/
├── quickemu/          # 扩展多后端引擎、--list-json 遥测与 quickget OpenHarmony 支持
├── quickgui/          # Flutter 3.22 桌面端源码（含简体中文翻译与一体化控制台）
├── host-ctl/          # 四端宿主机自动化与无障碍操控桥接工具
├── examples/          # 脱敏后的三类异构虚拟机 .conf 配置模板
├── docs/              # 界面实拍截图
├── install.sh         # 一键部署脚本
└── LICENSE            # MIT 开源协议
```

## 快速安装

### 方式一 使用预编译 Release 发行包（推荐）

从仓库右侧 Releases 下载最新的 `quickgui-pro-v*-linux-x64.tar.gz`，解压后执行安装脚本即可把 `quickemu`、`quickget`、`quickgui`、四个 `host-ctl` 工具以及桌面菜单图标装进 `~/.local/`。

```bash
tar -xzf quickgui-pro-v1.0.0-linux-x64.tar.gz
cd quickgui-pro-v1.0.0-linux-x64
./install.sh
quickgui
```

### 方式二 从源码编译构建

宿主机预先装好 QEMU、GTK3 开发库、`socat`、`cdrtools`、`spicy`（`spice-gtk`）以及 `Flutter 3.22.0` SDK 后，在仓库根目录直接跑安装脚本。脚本检测到缺少预编译 `bundle/` 目录时会自动拉起 `flutter build linux --release`。

```bash
git clone https://github.com/baimocn/quickgui-pro.git
cd quickgui-pro
./install.sh
```

## 纳管现有虚拟机

默认工作目录读取环境变量 `QUICKEMU_VM_DIR`，未设置时自动查找 `~/vm`。把 [examples](examples) 目录里对应的模板拷进你的虚拟机目录并改好文件名与路径，刷新一下 `Quickgui` 界面就能直接接管。

以 macOS 模板 [macos-tahoe-reims.conf.example](examples/macos-tahoe-reims.conf.example) 为例，只要填对 `reims_vm`、内网 IP 和 SSH 密钥路径，不删原虚拟机任何一块磁盘就能并进统一面板里。

## `quickemu` 新增扩展参数

除了保留上游 `quickemu` 全部原有命令，这次改造在 CLI 层多加了六个常用动作，方便终端党和自动化脚本直接调用。

```bash
quickemu --list-json [目录]
quickemu --vm ~/vm/macos-tahoe.conf --shutdown
quickemu --vm ~/vm/macos-tahoe.conf --focus-display
quickemu --vm ~/vm/macos-tahoe.conf --unlock
quickemu --vm ~/vm/windows-11-ego.conf --screenshot ~/vm/shots/win.png
quickemu --vm ~/vm/macos-tahoe.conf --set-config --cpus 4 --ram 8G --resolution 1440x900
```

想拉取开源鸿蒙测试镜像，也可以直接用自带的 `quickget` 下回来跑。

```bash
quickget openharmony 7.0.4
```

## 鸣谢与许可

本项目基于 [quickemu-project/quickemu](https://github.com/quickemu-project/quickemu) 与 [quickemu-project/quickgui](https://github.com/quickemu-project/quickgui) 二次开发，OpenHarmony 7.0 模拟器镜像来自 [eclipse-oniro4openharmony/device_board_oniro](https://github.com/eclipse-oniro4openharmony/device_board_oniro)，macOS GPU 加速依赖 `reims-vgpu`。全部新增与修改代码继续沿用 MIT 协议开源，见 [LICENSE](LICENSE)。
