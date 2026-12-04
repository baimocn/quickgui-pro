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
| **Android-x86 9.0** | `android` | VNC / `scrcpy` | `android-ctl`（adb + uiautomator2） | 启动、关机、画面（scrcpy 实时操控）、截图、配置编辑 |
| 常规 Linux 与其他镜像 | `quickemu` | SPICE / GTK | SSH 端口探测 | `quickget` 在线拉取、启停、终端连接、磁盘管理 |

## 仓库目录结构

```text
quickgui-pro/
├── quickemu/          # 扩展多后端引擎、--list-json 遥测与 quickget OpenHarmony 支持
├── quickgui/          # Flutter 3.22 桌面端源码（含简体中文翻译与一体化控制台）
├── host-ctl/          # 五端宿主机自动化与无障碍操控桥接工具（含 android-vm / android-ctl）
├── examples/          # 脱敏后的四类异构虚拟机 .conf 配置模板（含 android）
├── docs/              # 界面实拍截图
├── install.sh         # 一键部署脚本
└── LICENSE            # MIT 开源协议
```

## 快速安装

### 方式一 使用预编译 Release 发行包（推荐）

从仓库右侧 Releases 下载最新的 `quickgui-pro-v*-linux-x64.tar.gz`，解压后执行安装脚本即可把 `quickemu`、`quickget`、`quickgui`、六个 `host-ctl` 工具以及桌面菜单图标装进 `~/.local/`。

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

## 从零搭建一台 Android 虚拟机（完整教程）

这一节把 Quickgui Pro 里 `android` 后端的搭建过程从头写一遍。按顺序做完，你就能在 Linux 上用 KVM 跑一台完整的 Android-x86 9.0，并用 `scrcpy`、`uiautomator2`、`adb` 三层工具完全操控它。

> **为什么不用 Waydroid？** Waydroid 是 LXC 容器，和宿主共享内核，不是完整虚拟机。这里要的是真 QEMU 虚拟机：独立内核、独立系统、可快照可关机。也不要找 Bliss OS，官方公共镜像已停止发布（`blissos.org` 状态页写着 "paused with the public releases"）。

### 第 0 步：宿主机前置条件

```bash
# KVM 可用
ls -l /dev/kvm                      # 应显示 crw-rw-rw-
qemu-system-x86_64 --version        # 本项目在 QEMU 11.1.3 上验证

# 磁盘：16 GB 起（qcow2 稀疏，实际占 1.5 GB 左右）
df -h ~

# scrcpy（画面操控）与 adb
sudo pacman -S scrcpy android-tools
```

`scrcpy` 也可以免 sudo 用官方静态包，见第 6 步。

### 第 1 步：下载 Android-x86 9.0-r2 镜像

```bash
mkdir -p ~/vm/android && cd ~/vm/android
curl -C - -o android-x86_64-9.0-r2.iso \
  https://mirrors.gigenet.com/OSDN/android-x86/71931/android-x86_64-9.0-r2.iso
```

- 体积 `965,738,496` 字节（921 MB）
- SHA-256 `f7eb8fc56f29ad5432335dc054183acf086c539f3990f0b6e9ff58bd6df4604e`
- 校验：`file android-x86_64-9.0-r2.iso` 应显示 `ISO 9660 CD-ROM filesystem data ... 'Android-x86 9.0-r2 (x86_64)' (bootable)`

也可以直接用 `quickget`（它会自动找镜像地址并生成配置）：

```bash
quickget android 9.0 x86_64
```

### 第 2 步：创建磁盘并全自动安装

关键是把安装参数写进内核命令行，跳过所有交互菜单：

```bash
cd ~/vm/android
qemu-img create -f qcow2 android.qcow2 16G

# 从 ISO 里取出 kernel / initrd（安装模式要直接引导）
mkdir -p /tmp/iso-extract
xorriso -osirrox on -indev android-x86_64-9.0-r2.iso \
  -extract /kernel /tmp/iso-extract/kernel \
  -extract /initrd.img /tmp/iso-extract/initrd.img

qemu-system-x86_64 \
  -enable-kvm -m 3072 -smp 2 -cpu host \
  -drive file=android.qcow2,if=virtio,format=qcow2 \
  -cdrom android-x86_64-9.0-r2.iso \
  -kernel /tmp/iso-extract/kernel -initrd /tmp/iso-extract/initrd.img \
  -append "root=/dev/ram0 SRC=/ INSTALL=1 AUTO_INSTALL=force SETUPWIZARD=0" \
  -display none -vnc 127.0.0.1:5906 \
  -monitor unix:/tmp/android-mon.sock,server,nowait
```

三个参数缺一不可：

| 参数 | 作用 |
|---|---|
| `AUTO_INSTALL=force` | 自动分区、格式化、写入，不再弹「确认擦除整块磁盘」 |
| `INSTALL=1` | 走安装流程而不是 Live CD |
| `SETUPWIZARD=0` | **跳过 Android 首次开机向导**（那个 "Hi there / START" 欢迎页），否则装完还得用鼠标点一遍 |

装到 `Congratulations! Android-x86 is installed successfully.` 出现即可（约 1–2 分钟）。用 QEMU monitor 看进度：

```bash
printf 'screendump /tmp/install.ppm\n' | socat - unix-connect:/tmp/android-mon.sock
```

### 第 3 步：从磁盘启动

```bash
qemu-system-x86_64 -enable-kvm -m 3072 -smp 2 -cpu host \
  -drive file=~/vm/android/android.qcow2,if=virtio,format=qcow2 \
  -boot c -display none -vnc 127.0.0.1:5906 \
  -monitor unix:/tmp/android-mon.sock,server,nowait \
  -netdev user,id=net0,hostfwd=tcp:127.0.0.1:15555-:5555 \
  -device e1000,netdev=net0 \
  -rtc base=localtime
```

**两个必须注意的点**：

1. **网卡模型必须 `e1000`**。Android-x86 9 对 `virtio-net` 支持不好，网络起不来。e1000 模拟的 Intel 网卡是它的兼容路径。
2. **宿主 adb 端口用 15555，不要用 5555**。adb 客户端会把 `127.0.0.1:5555` 当成 `emulator-5554` 走模拟器专用协议，结果永远是 `offline`。改成 15555（guest 内 adbd 仍是 5555）。

### 第 4 步：打通网络与 adb（三个必做配置）

Android-x86 开机后默认网络不通、adb 也没开。在 Android 里按 `Ctrl+Alt+F1` 进 root console（提示符 `console:/ #`），依次执行：

```bash
# ① 网卡改名：Android 的 EthernetTracker 只认 `eth` 加数字，而它默认叫 wifi_eth
ip link set wifi_eth down
ip link set wifi_eth name eth0
ip link set eth0 up
ifconfig eth0 10.0.2.15 netmask 255.255.255.0 up

# ② 策略路由：Android 的 ip rule 会把普通流量丢进空表，导致 ping 不通
ip rule add pref 11000 from all lookup main
ip route add default via 10.0.2.2 dev eth0

# ③ netd 网络 + DNS：Android 的 DNS 不走 /etc/resolv.conf
ndc network create 100
ndc network interface add 100 eth0
ndc network route add 100 eth0 0.0.0.0/0 10.0.2.2
ndc resolver setnetdns 100 '' 223.5.5.5 119.29.29.29
ndc network default set 100

# ④ 开 adb TCP
setprop service.adb.tcp.port 5555
stop adbd
start adbd
```

验证：`ping -c 2 www.baidu.com` 能解析并收到回复。宿主侧：

```bash
adb connect 127.0.0.1:15555
adb devices          # 应显示 127.0.0.1:15555  device
```

### 第 5 步：改中文

Android-x86 默认 `ro.product.locale=en-US`，但系统 `framework-res.apk` 里有 `zh-rCN` 资源，可以直接切：

```bash
adb -s 127.0.0.1:15555 shell "setprop persist.sys.locale zh-CN"
adb -s 127.0.0.1:15555 shell "setprop persist.sys.language zh"
adb -s 127.0.0.1:15555 shell "setprop persist.sys.country CN"
# 关键：persist 属性不会热生效，必须重启 framework
adb -s 127.0.0.1:15555 shell "stop; start"
```

等约 25 秒（`getprop sys.boot_completed` 返回 1），界面即变中文：设置页显示「网络和互联网」「已连接的设备」「应用和通知」「显示」「声音」「安卓X86设置」，状态栏时间变「下午11:56 / 2026/12/3」。

> **坑**：系统已经在运行时只改属性，界面不会立刻变——必须 `stop; start` 重启 framework。
>
> **如果属性是开机前就写好的**（比如用本项目的 `android-vm start`，它在启动流程里会用 adb 设好这三个属性），框架首次启动就会读取，不需要额外重启。

### 第 6 步：装 scrcpy（图形实时操控）

免 sudo 用官方静态包：

```bash
mkdir -p ~/opt/scrcpy && cd ~/opt/scrcpy
curl -L -o scrcpy.tar.gz \
  https://github.com/Genymobile/scrcpy/releases/download/v5.0.1/scrcpy-linux-x86_64-v5.0.1.tar.gz
tar xzf scrcpy.tar.gz
ln -sf ~/opt/scrcpy/scrcpy-linux-x86_64-v5.0.1/scrcpy ~/.local/bin/scrcpy
scrcpy --version
```

用法：

```bash
scrcpy --serial 127.0.0.1:15555            # 打开实时操控窗口
scrcpy --serial 127.0.0.1:15555 --no-playback --record out.mp4   # 只录屏
```

### 第 7 步：装 uiautomator2（元素级自动化）

```bash
python3 -m venv ~/opt/uia-env
~/opt/uia-env/bin/pip install uiautomator2
```

验证：

```bash
~/opt/uia-env/bin/python -c "
import uiautomator2 as u2
d = u2.connect('127.0.0.1:15555')
print(d.info)
"
```

返回里应看到 `'sdkInt': 28`、`'displayWidth': 1024`、`'displayHeight': 768`。

### 第 8 步：接入 Quickgui Pro

把示例配置拷进虚拟机目录：

```bash
cp examples/android-x86-9.conf.example ~/vm/android-x86-9.conf
```

编辑 `~/vm/android-x86-9.conf`：

```ini
guest_os="android"
backend="android"
title="Android-x86 9.0 (Pie, x86_64)"
cpu_cores="2"
ram="3G"
resolution="1024x768"
android_adb_port="15555"
android_vnc_port="5906"
agent_cli="$HOME/.local/bin/android-ctl"
ctl_cli="$HOME/.local/bin/android-vm"
```

然后 `install.sh` 会把 `android-vm` 和 `android-ctl` 装进 `~/.local/bin`。打开 Quickgui 就能看到 Android 卡片。

### 日常使用（装好之后）

```bash
android-vm start                # 一键启动（自动配网络 + adb + 中文），约 40 秒
android-vm stop                 # 停止
android-vm status               # 查看状态

android-ctl screen              # scrcpy 图形窗口，鼠标键盘直接操控
android-ctl screenshot a.png    # 截图
android-ctl dump ui.xml         # UI 层级
android-ctl click 500 400       # 坐标点击
android-ctl element click 'text="设置"'    # 元素级点击（推荐，不用算坐标）
android-ctl element find 'text="网络和互联网"'
android-ctl install app.apk     # 安装 APK
android-ctl shell "am start -a android.settings.SETTINGS"
```

### 性能优化对照（2026-12-04 实测）

所有虚拟机都以 `ego-win` 的配置为基准做了对齐。`ego-win` 是这台机器上最流畅的一台，它的成功配置是：

```
磁盘: VirtIO + io_uring + iothread + 4 多队列 + cache=none + discard=unmap
CPU:  host-passthrough + 拓扑匹配物理核（8 vCPU = 1 插槽 / 4 核 / 2 线程）
内存: memory-backend-memfd 显式指定（VirtIOFS 必需）
```

| 虚拟机 | 优化项 | 效果 |
|---|---|---|
| **Windows 11** | 基准配置（VirtIO + io_uring + iothread + 4 队列 + CPU 拓扑） | 参考基准 |
| **Android-x86** | ① 磁盘 `io_uring + iothread + num-queues=4 + cache.direct`<br>② CPU `host-passthrough + hv-* 加固`，拓扑 1 插槽 / 2 核 / 2 线程<br>③ 内存 `memory-backend-memfd,share=on`<br>④ 加 `virtio-balloon`（OOM 时自动回收）<br>⑤ 启动命令从 14 条键盘注入合并为 3 条 | **启动 272 秒 → 87 秒（提升 68%）** |
| **macOS Tahoe** | 尝试 `ahci → nvme`（SATA 500MB/s → NVMe 2-3GB/s），**但 macOS 无法从 NVMe 引导，已回滚** | 保持 ahci；CPU 拓扑已是 1 插槽 / 4 核 / 1 线程，无需调整 |
| **OpenHarmony** | 磁盘已是 raw + virtio-blk（无 qcow2 元数据开销），4 核 / 3GB，优化空间有限 | 保持现状 |

> **macOS 的教训**：`reims-ctl set mac --disk-controller nvme` 会让 macOS 无法启动（OpenCore 引导链不认 NVMe）。切换后窗口一闪即关，日志显示 `window "Reims vGPU" closed`。已回滚到 ahci。

### 统一控制体系（2026-12-04 新增）

四台虚拟机原本各有一套 CLI，现在补了四个跨后端工具：

#### 1. `vm-bridge` —— 统一 MCP server（18 个工具）

给 AI Agent 用的标准 MCP 协议封装，一次接入四台通用：

```bash
# 在任意 MCP 客户端配置（stdio 传输）
{
  "mcpServers": {
    "vm-bridge": { "command": "/home/baimo/.local/bin/vm-bridge" }
  }
}
```

| 工具 | 说明 |
|---|---|
| `vm_list` | 列出四台及状态 |
| `vm_start` / `vm_stop` | 启停 |
| `vm_screenshot` | 截图（返回本地路径；自动唤醒屏幕） |
| `vm_shell` | 执行命令（Windows→PowerShell，macOS→SSH，其他→各自 shell） |
| `vm_ui_dump` | 导出无障碍树（Windows/macOS 为 agent-desktop snapshot JSON，Android 为 uiautomator XML，OHOS 为 ArkUI JSON） |
| `vm_ui_find` / `vm_ui_click` | **元素级查找/点击**（不猜坐标；Windows/macOS 走 agent-desktop `@ref`） |
| `vm_click` / `vm_swipe` / `vm_type` / `vm_key` | 坐标级兜底 |
| `vm_snapshot_list/create/restore` | 快照 |
| `vm_batch` | **多台并行执行命令**，返回结构化结果 |
| `vm_file_push` / `vm_file_pull` | 文件传输 |

> **实现注意**：`vm-bridge` 的子进程必须 `stdin=DEVNULL`——否则 ssh/agent-desktop 会继承 MCP 的 stdin 并吞掉后续 JSON-RPC 请求，表现为 server 静默退出。Windows 在后台无焦点窗口时，agent-desktop 需要显式 `--window-id`（从 `list-windows` 取）才能 snapshot/find。

#### 2. `vm-snapshot` —— 四台统一快照

```bash
vm-snapshot info                        # 查看各后端能力差异
vm-snapshot create windows before-upgrade   # libvirt 快照（运行中也可）
vm-snapshot create android clean-install    # qemu-img 内部快照（需停机）
vm-snapshot list mac
vm-snapshot restore android clean-install
```

后端差异：libvirt 用 `virsh snapshot`（可在线）、reims/android 用 `qemu-img snapshot`（需停机）、OpenHarmony 是 raw 磁盘只能整盘 `cp`。

#### 3. `win-qmp` —— Windows 底层兜底通道

当 Windows 里 `ego-agentd` / RDP 全挂时，仍能操作：

```bash
win-qmp status                     # VM 状态
win-qmp screenshot out.png         # 截 framebuffer（不依赖 guest 服务）
win-qmp key ctrl-alt-delete        # 发送组合键
win-qmp pause / resume             # 冻结/恢复 CPU
win-qmp poweroff                   # 强制断电（等同拔电源）
```

走 libvirt 的 `qemu-monitor-command`，不需要 guest 内任何服务。**这是最后一道兜底**。

#### 4. `vm-clip` —— 跨虚拟机剪贴板

```bash
vm-clip get android                  # 读取剪贴板
vm-clip set android "要粘贴的文字"     # 写入剪贴板
vm-clip copy windows android         # 从 Windows 复制到 Android
vm-clip matrix                       # 查看各台能力
```

| 虚拟机 | 实现 | 能力 |
|---|---|---|
| Windows | PowerShell `Get/Set-Clipboard` | ✅ 读写 |
| macOS | `pbcopy` / `pbpaste`（SSH） | ✅ 读写 |
| Android | uiautomator2 写 / IClipboard 读 | ⚠️ **写可以，读受系统限制**（Android 10+ active-owner 校验） |
| OpenHarmony | `/data/local/tmp` 文件中转 | ⚠️ 无系统剪贴板 API |

#### 5. `vm-batch` —— 批量并行编排

```bash
vm-batch status                        # 四台状态
vm-batch info                          # 平台自适应系统信息（Windows 走 PowerShell，Linux/macOS 走 uname）
vm-batch run "uname -a"                # 所有运行中的 VM 并行执行
vm-batch run "df -h" --vms android,openharmony --json
vm-batch screenshot                    # 并行截图到 ~/vm/shots/batch-*（会先自动唤醒屏幕）
```

实测：四台并行 `vm-batch info` 全部返回各自平台信息（Windows 11 26300 / macOS 26.7.3 / Android 9 / OpenHarmony 7.0.0.39）；四台并行截图均出有效画面，互不阻塞。截图前自动唤醒（Windows 发 shift、Android 发 KEYCODE_WAKEUP、OHOS 调 power-shell wakeup），避免锁屏黑图。

### 图形通道现状（重要）

| 虚拟机 | 图形通道 | 实时交互 | 说明 |
|---|---|---|---|
| **Windows** | FreeRDP（`ego-workspace`） | ✅ 完整 | AVC444 硬件加速 + 剪贴板 + 音频 |
| **macOS** | SDL 窗口 + **QMP**（`mac-vm-ctl`） | ✅ 完整 | QMP 支持绝对坐标/按键/截图，guest 卡死也能操作 |
| **Android** | **scrcpy 5.0.1** | ✅ 完整 | 实时画面 + 鼠标键盘直控 + 录屏 |
| **OpenHarmony** | hdc 截图轮询（GTK 窗口） | ⚠️ **无实时流** | `-vga none` + virtio-gpu 导致 VNC 黑屏（已实测确认），只能截图轮询 |

> **OpenHarmony VNC 为什么不行**：`run.sh` 用 `-vga none -device virtio-gpu-pci` + `-display vnc=0.0.0.0:7`，QEMU 的 VNC 服务绑定在 VGA 设备上，而 VirtIO-GPU 不输出到 VNC framebuffer。实测 VNC 截图恒为全黑（834 字节），hdc 截图正常。除非改 run.sh 加 `-vga std`（会失去 virtio-gpu 加速），否则无解。

### 常见问题

| 现象 | 原因 | 解决 |
|---|---|---|
| `adb devices` 显示 `offline` | 宿主端口用了 5555，被当成 emulator-5554 | 宿主改 15555 |
| `ping 10.0.2.2` 报 Network unreachable | Android 策略路由把流量丢进空表 | `ip rule add pref 11000 from all lookup main` |
| `ping www.baidu.com` 报 unknown host | DNS 没配（Android 走 netd） | 第 4 步的 `ndc resolver` 那组命令 |
| 界面还是英文 | persist 属性改了但框架没重读 | `adb shell "stop; start"` |
| Quickgui 里 Android 显示「已关机」但实际在跑 | 用了旧的 `quickemu` 副本 | 确认 `~/vm/quickemu` 指向仓库（`readlink -f`），或跑 `install.sh` |
| 首次开机卡在 "Hi there / START" | 安装时没加 `SETUPWIZARD=0` | 重装，加上该参数 |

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
