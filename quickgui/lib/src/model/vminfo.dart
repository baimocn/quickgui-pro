/// Host system telemetry reported by `quickemu --list-json`.
class HostStats {
  final int ramTotalMib;
  final int ramUsedMib;
  final int ramAvailMib;
  final int swapTotalMib;
  final int swapUsedMib;
  final double load1;

  const HostStats({
    required this.ramTotalMib,
    required this.ramUsedMib,
    required this.ramAvailMib,
    required this.swapTotalMib,
    required this.swapUsedMib,
    required this.load1,
  });

  factory HostStats.fromJson(Map<String, dynamic> json) {
    return HostStats(
      ramTotalMib: (json['ram_total_mib'] as num?)?.toInt() ?? 0,
      ramUsedMib: (json['ram_used_mib'] as num?)?.toInt() ?? 0,
      ramAvailMib: (json['ram_avail_mib'] as num?)?.toInt() ?? 0,
      swapTotalMib: (json['swap_total_mib'] as num?)?.toInt() ?? 0,
      swapUsedMib: (json['swap_used_mib'] as num?)?.toInt() ?? 0,
      load1: (json['load1'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// Store full info about a managed VM (libvirt, reims, openharmony, or quickemu).
class VmInfo {
  String name;
  String title;
  String guestOs;
  String backend;
  bool active;
  int? pid;
  double cpuPercent;
  int rssMib;
  String cpuCores;
  String ram;
  String resolution;
  String bridge;
  String graphics;
  String ip;
  String? sshPort;
  String sshUser;
  String sshKey;
  String? spicePort;
  String? hdcPort;
  String agentCli;
  String ctlCli;
  bool protected;
  String confPath;

  VmInfo({
    this.name = '',
    this.title = '',
    this.guestOs = 'linux',
    this.backend = 'quickemu',
    this.active = false,
    this.pid,
    this.cpuPercent = 0.0,
    this.rssMib = 0,
    this.cpuCores = '',
    this.ram = '',
    this.resolution = '',
    this.bridge = '',
    this.graphics = '',
    this.ip = '',
    this.sshPort,
    this.sshUser = '',
    this.sshKey = '',
    this.spicePort,
    this.hdcPort,
    this.agentCli = '',
    this.ctlCli = '',
    this.protected = false,
    this.confPath = '',
  });

  factory VmInfo.fromJson(Map<String, dynamic> json) {
    return VmInfo(
      name: (json['name'] as String?) ?? '',
      title: (json['title'] as String?) ?? (json['name'] as String?) ?? '',
      guestOs: (json['guest_os'] as String?) ?? 'linux',
      backend: (json['backend'] as String?) ?? 'quickemu',
      active: (json['active'] as bool?) ?? false,
      pid: (json['pid'] as num?)?.toInt(),
      cpuPercent: (json['cpu_percent'] as num?)?.toDouble() ?? 0.0,
      rssMib: (json['rss_mib'] as num?)?.toInt() ?? 0,
      cpuCores: (json['cpu_cores'] as String?) ?? '',
      ram: (json['ram'] as String?) ?? '',
      resolution: (json['resolution'] as String?) ?? '',
      bridge: (json['bridge'] as String?) ?? '',
      graphics: (json['graphics'] as String?) ?? '',
      ip: (json['ip'] as String?) ?? '',
      sshPort: json['ssh_port']?.toString(),
      sshUser: (json['ssh_user'] as String?) ?? '',
      sshKey: (json['ssh_key'] as String?) ?? '',
      spicePort: json['spice_port']?.toString(),
      hdcPort: json['hdc_port']?.toString(),
      agentCli: (json['agent_cli'] as String?) ?? '',
      ctlCli: (json['ctl_cli'] as String?) ?? '',
      protected: (json['protected'] as bool?) ?? false,
      confPath: (json['conf_path'] as String?) ?? '',
    );
  }
}
