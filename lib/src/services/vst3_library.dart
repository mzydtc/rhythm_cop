import 'dart:ffi';
import 'dart:io';

List<Directory> systemVst3Directories() {
  if (!Platform.isWindows) return [];
  final environment = Platform.environment;
  final common =
      environment['CommonProgramFiles'] ?? environment['CommonProgramW6432'];
  final local = environment['LOCALAPPDATA'];
  return [
    if (common != null) Directory('$common\\VST3'),
    if (local != null) Directory('$local\\Programs\\Common\\VST3'),
  ];
}

String vst3Name(String path) {
  final fileName = Uri.file(path, windows: true).pathSegments.last;
  return fileName.substring(0, fileName.length - '.vst3'.length);
}

Future<List<String>> scanVst3Directories(Iterable<Directory> roots) async {
  final architecture = Abi.current() == Abi.windowsArm64
      ? 'arm64-win'
      : 'x86_64-win';
  final directories = <String>{};
  final plugins = <String, String>{};

  Future<void> scan(Directory directory) async {
    try {
      final resolved = await directory.resolveSymbolicLinks();
      if (!directories.add(resolved.toLowerCase())) return;
      await for (final entry in directory.list()) {
        if (entry.path.toLowerCase().endsWith('.vst3')) {
          if (entry is! File && entry is! Directory) continue;
          try {
            final target = await entry.resolveSymbolicLinks();
            if (entry is Directory) {
              final name = Uri.file(target, windows: true).pathSegments.last;
              final binary = File.fromUri(
                entry.uri.resolve(
                  'Contents/$architecture/${Uri.encodeComponent(name)}',
                ),
              );
              if (!await binary.exists()) continue;
            }
            plugins.putIfAbsent(target.toLowerCase(), () => entry.path);
          } on FileSystemException {
            continue;
          }
        } else if (entry is Directory) {
          await scan(entry);
        }
      }
    } on FileSystemException {
      // Missing or unreadable folders do not prevent scanning the other locations.
    }
  }

  for (final root in roots) {
    await scan(root);
  }
  return plugins.values.toList()..sort((a, b) {
    final byName = vst3Name(
      a,
    ).toLowerCase().compareTo(vst3Name(b).toLowerCase());
    return byName == 0 ? a.compareTo(b) : byName;
  });
}
