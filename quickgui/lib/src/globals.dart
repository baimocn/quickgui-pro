import 'dart:io';

var gIsSnap = Platform.environment['SNAP']?.isNotEmpty ?? false;
const String prefWorkingDirectory = 'workingDirectory';
const String prefThemeMode = 'themeMode';
const String prefCurrentLocale = 'currentLocale';

String defaultVmDirectory() {
  final envDir = Platform.environment['QUICKEMU_VM_DIR'];
  if (envDir != null && envDir.isNotEmpty && Directory(envDir).existsSync()) {
    return envDir;
  }
  final home = Platform.environment['HOME'];
  if (home != null && home.isNotEmpty) {
    final vmDir = '$home/vm';
    if (Directory(vmDir).existsSync()) {
      return vmDir;
    }
    return home;
  }
  return Directory.current.path;
}

Future<String> fetchQuickemuVersion() async {
  var result = await Process.run('quickemu', ['--version']);
  if (result.exitCode == 0) {
    return result.stdout.trim();
  } else {
    return '';
  }
}
