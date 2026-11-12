import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/services/vst3_library.dart';

void main() {
  test(
    'finds nested VST3 files and bundles without listing bundle internals',
    () async {
      final root = await Directory.systemTemp.createTemp('rhythm_vst3_scan_');
      addTearDown(() => root.delete(recursive: true));
      final architecture = Abi.current() == Abi.windowsArm64
          ? 'arm64-win'
          : 'x86_64-win';
      final bundle = Directory.fromUri(root.uri.resolve('Vendor/吉他.vst3/'));
      await File.fromUri(
        bundle.uri.resolve('Contents/$architecture/吉他.vst3'),
      ).create(recursive: true);
      final flat = await File.fromUri(root.uri.resolve('Amp.VST3')).create();
      await File.fromUri(
        root.uri.resolve('Other.vst3/Contents/x86-win/Other.vst3'),
      ).create(recursive: true);
      final missing = Directory.fromUri(root.uri.resolve('missing/'));

      final plugins = await scanVst3Directories([missing, root, root]);
      expect(plugins.map(vst3Name), ['Amp', '吉他']);
      expect(plugins.first, flat.path);
    },
  );
}
