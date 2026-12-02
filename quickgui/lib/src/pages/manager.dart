import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gettext_i18n/gettext_i18n.dart';
import 'package:path/path.dart' as path;
import 'package:process_run/shell.dart';

import '../globals.dart';
import '../mixins/preferences_mixin.dart';
import '../model/osicons.dart';
import '../model/vminfo.dart';

/// Standalone Manager route (kept for compatibility with MainMenu/navigation).
class Manager extends StatelessWidget {
  const Manager({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('Manager')),
      ),
      body: const ManagerBody(),
    );
  }
}

/// Unified VM control center body with host telemetry and multi-backend actions.
class ManagerBody extends StatefulWidget {
  const ManagerBody({super.key});

  @override
  State<ManagerBody> createState() => ManagerBodyState();
}

class ManagerBodyState extends State<ManagerBody> with PreferencesMixin {
  HostStats? _hostStats;
  List<VmInfo> _vms = [];
  bool _spicy = false;
  bool _loading = true;
  final Set<String> _busyVms = {};
  String? _terminalEmulator;
  final List<String> _supportedTerminalEmulators = [
    if (Platform.isMacOS) 'osascript',
    'cosmic-term',
    'kitty',
    'foot',
    'wezterm',
    'alacritty',
    'gnome-terminal',
    'konsole',
    'xfce4-terminal',
    'terminator',
    'tilix',
    'lxterminal',
    'xterm',
  ];
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _getTerminalEmulator();
    _detectSpice();
    getPreference<String>(prefWorkingDirectory).then((pref) {
      final dir = (pref != null && Directory(pref).existsSync())
          ? pref
          : defaultVmDirectory();
      if (Directory(dir).existsSync()) {
        Directory.current = dir;
      }
      refreshNow();
    });
    _refreshTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      refreshNow(silent: true);
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _getTerminalEmulator() async {
    String result = whichSync('x-terminal-emulator') ?? '';
    if (result.isNotEmpty) {
      try {
        String resolved = await File(result).resolveSymbolicLinks();
        String base = path.basenameWithoutExtension(resolved);
        if (_supportedTerminalEmulators.contains(base)) {
          if (mounted) setState(() => _terminalEmulator = base);
          return;
        }
      } catch (_) {}
    }
    for (String terminal in _supportedTerminalEmulators) {
      if (whichSync(terminal) != null) {
        if (mounted) setState(() => _terminalEmulator = terminal);
        return;
      }
    }
  }

  void _detectSpice() {
    var result = whichSync('spicy') ?? '';
    if (mounted) setState(() => _spicy = result.isNotEmpty);
  }

  Future<void> pickWorkingDirectory() async {
    var folder =
        await FilePicker.platform.getDirectoryPath(dialogTitle: "选择虚拟机目录");
    if (folder != null && Directory(folder).existsSync()) {
      Directory.current = folder;
      savePreference(prefWorkingDirectory, Directory.current.path);
      await refreshNow();
    }
  }

  Future<void> refreshNow({bool silent = false}) async {
    if (!silent && mounted && _vms.isEmpty) {
      setState(() => _loading = true);
    }
    try {
      final res = await Process.run(
        'quickemu',
        ['--list-json', Directory.current.path],
      );
      if (res.exitCode == 0) {
        final raw = res.stdout.toString().trim();
        if (raw.isNotEmpty) {
          final parsed = jsonDecode(raw) as Map<String, dynamic>;
          final hostJson = parsed['host'] as Map<String, dynamic>?;
          final vmsJson = (parsed['vms'] as List<dynamic>?) ?? [];
          if (mounted) {
            setState(() {
              _hostStats =
                  hostJson != null ? HostStats.fromJson(hostJson) : null;
              _vms = vmsJson
                  .map((e) => VmInfo.fromJson(e as Map<String, dynamic>))
                  .toList();
              _loading = false;
            });
          }
          return;
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red.shade700 : null,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _runVmAction(VmInfo vm, List<String> extraArgs,
      {String? doneMessage, bool refreshAfter = true}) async {
    setState(() => _busyVms.add(vm.name));
    try {
      final res = await Process.run(
        'quickemu',
        ['--vm', vm.confPath, ...extraArgs],
      );
      if (res.exitCode != 0) {
        final err = res.stderr.toString().trim();
        _showSnack(err.isNotEmpty ? err : '操作失败 (${res.exitCode})',
            isError: true);
      } else if (doneMessage != null) {
        final out = res.stdout.toString().trim();
        _showSnack(out.isNotEmpty ? '$doneMessage: $out' : doneMessage);
      }
    } catch (e) {
      _showSnack('执行异常: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyVms.remove(vm.name));
      if (refreshAfter) {
        await Future.delayed(const Duration(milliseconds: 500));
        await refreshNow(silent: true);
      }
    }
  }

  Future<void> _openTerminal(VmInfo vm) async {
    if (_terminalEmulator == null) {
      _showSnack('未检测到支持的终端模拟器（如 cosmic-term / kitty / xterm）',
          isError: true);
      return;
    }

    String targetCmd = '';
    if (vm.backend == 'openharmony') {
      targetCmd = '${Platform.environment['HOME']}/.local/bin/ohos-ctl shell';
    } else if (vm.ip.isNotEmpty && vm.sshUser.isNotEmpty) {
      final keyPart = vm.sshKey.isNotEmpty ? '-i ${vm.sshKey} ' : '';
      final portPart =
          (vm.sshPort != null && vm.sshPort!.isNotEmpty) ? '-p ${vm.sshPort} ' : '';
      targetCmd = 'ssh $keyPart$portPart${vm.sshUser}@${vm.ip}';
    } else if (vm.sshPort != null && vm.sshPort!.isNotEmpty) {
      final user = await _promptSshUser(vm.title);
      if (user == null || user.isEmpty) return;
      targetCmd = 'ssh $user@localhost -p ${vm.sshPort}';
    } else {
      _showSnack('该虚拟机未配置 SSH/HDC 终端入口', isError: true);
      return;
    }

    if (_terminalEmulator == 'cosmic-term') {
      // cosmic-term doesn't take -e reliably across versions; launch interactive terminal
      // and copy command or launch via bash if supported, fallback to -w.
      await Process.start('cosmic-term', ['-w', Directory.current.path],
          mode: ProcessStartMode.detached);
      _showSnack('已打开 cosmic-term，可执行：$targetCmd');
      return;
    }

    List<String> args;
    switch (_terminalEmulator) {
      case 'terminator':
      case 'xfce4-terminal':
        args = ['-x', 'bash', '-lc', targetCmd];
        break;
      case 'kitty':
      case 'alacritty':
      case 'foot':
      case 'wezterm':
        args = ['-e', 'bash', '-lc', targetCmd];
        break;
      default:
        args = ['-e', 'bash', '-lc', targetCmd];
    }
    await Process.start(_terminalEmulator!, args,
        mode: ProcessStartMode.detached);
  }

  Future<String?> _promptSshUser(String vmTitle) async {
    final controller = TextEditingController(text: 'baimo');
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('连接 $vmTitle 终端'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(hintText: '输入 SSH 用户名'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, controller.text.trim()),
              child: const Text('连接')),
        ],
      ),
    );
  }

  Future<void> _showStopDialog(VmInfo vm) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('停止虚拟机：${vm.title}'),
        content: const Text('推荐优先使用“安全关机”让系统正常保存状态；仅在卡死无响应时使用“强制断电”。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'kill'),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('强制断电'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'shutdown'),
            child: const Text('安全关机'),
          ),
        ],
      ),
    );
    if (choice == 'shutdown') {
      await _runVmAction(vm, ['--shutdown'], doneMessage: '已发送安全关机信号');
    } else if (choice == 'kill') {
      await _runVmAction(vm, ['--kill'], doneMessage: '已强制断电');
    }
  }

  Future<void> _showEditConfigDialog(VmInfo vm) async {
    final cpuCtrl = TextEditingController(text: vm.cpuCores);
    final ramCtrl = TextEditingController(text: vm.ram);
    final resCtrl = TextEditingController(text: vm.resolution);
    final brCtrl = TextEditingController(text: vm.bridge);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('硬件与显示配置 · ${vm.title}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (vm.active)
                Container(
                  padding: const EdgeInsets.all(8),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.amber.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    '提示：虚拟机当前正在运行，修改将在下次启动时生效。',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              TextField(
                controller: cpuCtrl,
                decoration: const InputDecoration(labelText: 'CPU 核数（如 4 / 8）'),
              ),
              TextField(
                controller: ramCtrl,
                decoration:
                    const InputDecoration(labelText: '内存大小（如 4096M / 8G）'),
              ),
              TextField(
                controller: resCtrl,
                decoration:
                    const InputDecoration(labelText: '分辨率（如 1440x900 / 360x720）'),
              ),
              TextField(
                controller: brCtrl,
                decoration:
                    const InputDecoration(labelText: '网络模式（如 virbr0 / user）'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('保存配置')),
        ],
      ),
    );
    if (ok == true) {
      final args = ['--set-config'];
      if (cpuCtrl.text.trim().isNotEmpty) {
        args.addAll(['--cpus', cpuCtrl.text.trim()]);
      }
      if (ramCtrl.text.trim().isNotEmpty) {
        args.addAll(['--ram', ramCtrl.text.trim()]);
      }
      if (resCtrl.text.trim().isNotEmpty) {
        args.addAll(['--resolution', resCtrl.text.trim()]);
      }
      if (brCtrl.text.trim().isNotEmpty) {
        args.addAll(['--bridge', brCtrl.text.trim()]);
      }
      await _runVmAction(vm, args, doneMessage: '配置已保存');
    }
  }

  Future<void> _checkAgentStatus(VmInfo vm) async {
    if (vm.agentCli.isEmpty) {
      _showSnack('该虚拟机未绑定桌面控制 CLI', isError: true);
      return;
    }
    setState(() => _busyVms.add(vm.name));
    String output = '';
    try {
      final res = await Process.run(vm.agentCli, ['status']);
      output = '${res.stdout}\n${res.stderr}'.trim();
    } catch (e) {
      output = '调用失败: $e';
    } finally {
      if (mounted) setState(() => _busyVms.remove(vm.name));
    }
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Agent 控制状态 · ${vm.title}'),
        content: SingleChildScrollView(
          child: SelectableText(
            output.isEmpty ? '(无输出)' : output,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
  }

  Widget _buildHostBanner() {
    final h = _hostStats;
    if (h == null || h.ramTotalMib == 0) {
      return const SizedBox.shrink();
    }
    final usedGiB = (h.ramUsedMib / 1024.0).toStringAsFixed(1);
    final totalGiB = (h.ramTotalMib / 1024.0).toStringAsFixed(1);
    final availGiB = (h.ramAvailMib / 1024.0).toStringAsFixed(1);
    final ratio = (h.ramUsedMib / h.ramTotalMib).clamp(0.0, 1.0);
    final lowMem = h.ramAvailMib < 4096;
    final swapUsedGiB = (h.swapUsedMib / 1024.0).toStringAsFixed(1);
    final swapTotalGiB = (h.swapTotalMib / 1024.0).toStringAsFixed(1);

    return Card(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  lowMem ? Icons.warning_amber_rounded : Icons.memory,
                  color: lowMem
                      ? Colors.orange
                      : Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  '宿主机资源监控 · 内存 $usedGiB / $totalGiB GiB（可用 $availGiB GiB）',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Text(
                  'Swap $swapUsedGiB/$swapTotalGiB G · 负载 ${h.load1.toStringAsFixed(2)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 7,
                color: lowMem ? Colors.orange : null,
              ),
            ),
            if (lowMem)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '可用内存低于 4 GiB，再启动大内存虚拟机可能触发 OOM 卡顿，建议先关闭闲置虚拟机。',
                  style: TextStyle(fontSize: 12, color: Colors.orange.shade800),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildOsIcon(VmInfo vm) {
    final os = vm.guestOs.toLowerCase();
    if (osIcons.containsKey(os)) {
      return SvgPicture.asset(osIcons[os]!, width: 34, height: 34);
    }
    if (os == 'openharmony') {
      return CircleAvatar(
        radius: 17,
        backgroundColor: Colors.teal.shade600,
        child: const Text('鸿',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      );
    }
    if (os == 'macos') {
      return const Icon(Icons.laptop_mac, size: 34);
    }
    if (os == 'windows') {
      return const Icon(Icons.window, size: 34, color: Colors.blue);
    }
    return const Icon(Icons.computer, size: 34);
  }

  Widget _buildVmCard(VmInfo vm) {
    final busy = _busyVms.contains(vm.name);
    final rssGiB = (vm.rssMib / 1024.0).toStringAsFixed(1);
    final specs = [
      if (vm.cpuCores.isNotEmpty) '${vm.cpuCores} 核',
      if (vm.ram.isNotEmpty) vm.ram,
      if (vm.resolution.isNotEmpty) vm.resolution,
      if (vm.bridge.isNotEmpty) '网络: ${vm.bridge}',
      if (vm.ip.isNotEmpty) 'IP: ${vm.ip}',
      if (vm.spicePort != null && vm.spicePort!.isNotEmpty)
        'SPICE:${vm.spicePort}',
      if (vm.hdcPort != null && vm.hdcPort!.isNotEmpty) 'HDC:${vm.hdcPort}',
    ].join(' · ');

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _buildOsIcon(vm),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            vm.title,
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: vm.active
                                  ? Colors.green.withOpacity(0.15)
                                  : Colors.grey.withOpacity(0.15),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              vm.active ? '运行中' : '已关机',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: vm.active
                                    ? Colors.green.shade700
                                    : Colors.grey.shade700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .secondaryContainer,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              vm.graphics.isNotEmpty
                                  ? '${vm.backend} · ${vm.graphics}'
                                  : vm.backend,
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        specs,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (vm.active)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'PID ${vm.pid ?? "-"} · 实时 CPU ${vm.cpuPercent.toStringAsFixed(1)}% · 内存占用 $rssGiB GiB',
                            style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(context).colorScheme.primary,
                                fontWeight: FontWeight.w500),
                          ),
                        ),
                    ],
                  ),
                ),
                if (busy)
                  const Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                  ),
                if (!vm.active)
                  FilledButton.icon(
                    onPressed: busy
                        ? null
                        : () => _runVmAction(vm, [], doneMessage: '启动指令已下发'),
                    icon: const Icon(Icons.play_arrow, size: 18),
                    label: const Text('启动'),
                  )
                else ...[
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => _runVmAction(vm, ['--focus-display'],
                            refreshAfter: false),
                    icon: const Icon(Icons.monitor, size: 17),
                    label: Text(vm.backend == 'libvirt' && !_spicy
                        ? '画面(缺spicy)'
                        : '画面'),
                  ),
                  const SizedBox(width: 6),
                  if (vm.backend == 'openharmony' ||
                      (vm.sshPort != null && vm.sshPort!.isNotEmpty))
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: OutlinedButton.icon(
                        onPressed: busy ? null : () => _openTerminal(vm),
                        icon: const Icon(Icons.terminal, size: 17),
                        label: const Text('终端'),
                      ),
                    ),
                  FilledButton.tonalIcon(
                    onPressed: busy ? null : () => _showStopDialog(vm),
                    icon: const Icon(Icons.power_settings_new,
                        size: 17, color: Colors.red),
                    label: const Text('关机'),
                  ),
                ],
                PopupMenuButton<String>(
                  tooltip: '更多控制与配置',
                  onSelected: (val) async {
                    switch (val) {
                      case 'screenshot':
                        await _runVmAction(vm, ['--screenshot'],
                            doneMessage: '截图已保存', refreshAfter: false);
                        break;
                      case 'unlock':
                        await _runVmAction(vm, ['--unlock'],
                            doneMessage: '已发送唤醒/解锁', refreshAfter: false);
                        break;
                      case 'agent':
                        await _checkAgentStatus(vm);
                        break;
                      case 'config':
                        await _showEditConfigDialog(vm);
                        break;
                      case 'delete':
                        await _confirmDelete(vm);
                        break;
                    }
                  },
                  itemBuilder: (ctx) => [
                    if (vm.active)
                      const PopupMenuItem(
                        value: 'screenshot',
                        child: ListTile(
                          leading: Icon(Icons.camera_alt_outlined),
                          title: Text('一键截图'),
                          dense: true,
                        ),
                      ),
                    if (vm.active &&
                        (vm.backend == 'reims' || vm.backend == 'openharmony'))
                      const PopupMenuItem(
                        value: 'unlock',
                        child: ListTile(
                          leading: Icon(Icons.lock_open),
                          title: Text('唤醒 / 一键解锁'),
                          dense: true,
                        ),
                      ),
                    if (vm.agentCli.isNotEmpty)
                      const PopupMenuItem(
                        value: 'agent',
                        child: ListTile(
                          leading: Icon(Icons.smart_toy_outlined),
                          title: Text('检测 Agent 控制状态'),
                          dense: true,
                        ),
                      ),
                    const PopupMenuItem(
                      value: 'config',
                      child: ListTile(
                        leading: Icon(Icons.tune),
                        title: Text('硬件与显示配置'),
                        dense: true,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      enabled: !vm.active && !vm.protected,
                      child: ListTile(
                        leading: Icon(Icons.delete_outline,
                            color: (!vm.active && !vm.protected)
                                ? Colors.red
                                : Colors.grey),
                        title: Text(vm.protected ? '受保护虚拟机（禁止误删）' : '删除虚拟机'),
                        dense: true,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(VmInfo vm) async {
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除 ${vm.title}'),
        content: const Text('此操作不可恢复，选择仅删除磁盘镜像或删除整台虚拟机：'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'disk'),
              child: const Text('仅删磁盘')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'vm'),
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              child: const Text('删除整台')),
        ],
      ),
    );
    if (res != null) {
      var shell = Shell();
      await shell.run('quickemu --vm ${vm.confPath} --delete-$res');
      await refreshNow();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    return Column(
      children: [
        _buildHostBanner(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
          child: Row(
            children: [
              Text(
                '当前工作目录: ${Directory.current.path}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const Spacer(),
              Text(
                '共 ${_vms.length} 台纳管虚拟机（每 4 秒自动刷新）',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        Expanded(
          child: _vms.isEmpty
              ? Center(
                  child: Text(
                    '当前目录未找到 .conf 虚拟机配置，请点击右上角文件夹图标切换至您的虚拟机目录（默认 ~/vm）',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 16),
                  itemCount: _vms.length,
                  itemBuilder: (ctx, i) => _buildVmCard(_vms[i]),
                ),
        ),
      ],
    );
  }
}
