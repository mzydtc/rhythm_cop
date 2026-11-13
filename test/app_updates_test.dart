import 'dart:convert';
import 'dart:ffi';

import 'package:beatpeck/src/services/account_client.dart';
import 'package:beatpeck/src/services/app_updates.dart';
import 'package:beatpeck/src/ui/account_page.dart';
import 'package:beatpeck/src/ui/rhythm_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

const _packages = [
  'BeatPeck-Windows-x64.zip',
  'BeatPeck-Windows-arm64.zip',
  'BeatPeck-macOS-Universal.dmg',
];

Future<AppUpdate?> _check({
  String current = '1.0.0+1',
  String tag = 'v1.0.1',
  Abi abi = Abi.windowsX64,
  List<String> packages = _packages,
  bool draft = false,
  bool prerelease = false,
  int statusCode = 200,
}) => http.runWithClient(
  () => AppUpdates.check(current, abi: abi),
  () => MockClient((request) async {
    expect(request.method, 'GET');
    expect(
      request.url.toString(),
      'https://api.github.com/repos/mzydtc/rhythm_cop/releases/latest',
    );
    return http.Response(
      jsonEncode({
        'tag_name': tag,
        'draft': draft,
        'prerelease': prerelease,
        'assets': [
          for (final package in packages)
            {'name': package, 'state': 'uploaded'},
        ],
      }),
      statusCode,
    );
  }),
);

void main() {
  test('selects the package matching the running app platform', () async {
    for (final (abi, package) in [
      (Abi.windowsX64, _packages[0]),
      (Abi.windowsArm64, _packages[1]),
      (Abi.macosArm64, _packages[2]),
      (Abi.macosX64, _packages[2]),
    ]) {
      final update = await _check(abi: abi);
      expect(update?.version, '1.0.1');
      expect(
        update?.downloadUrl.toString(),
        'https://github.com/mzydtc/rhythm_cop/releases/download/v1.0.1/$package',
      );
    }
  });

  test(
    'compares versions and only compares builds when the tag has one',
    () async {
      expect(await _check(tag: 'v1.0.0'), isNull);
      expect(await _check(tag: 'v1.0.0+1'), isNull);
      expect(await _check(tag: 'v1.0.0+2'), isNotNull);
      expect(await _check(current: '1.0.10+1'), isNull);
      expect(await _check(tag: 'v1.0.10', current: '1.0.9+100'), isNotNull);
    },
  );

  test(
    'reports the newer version when its matching package is missing',
    () async {
      final update = await _check(packages: [_packages[1]]);
      expect(update?.version, '1.0.1');
      expect(update?.downloadUrl, isNull);
    },
  );

  test('ignores drafts, prereleases and an empty release feed', () async {
    expect(await _check(draft: true), isNull);
    expect(await _check(prerelease: true), isNull);
    expect(await _check(tag: 'v1.0.1-beta.1'), isNull);
    expect(await _check(statusCode: 404), isNull);
  });

  test('surfaces HTTP errors and invalid tags', () async {
    await expectLater(
      _check(statusCode: 403),
      throwsA(isA<http.ClientException>()),
    );
    await expectLater(_check(tag: 'latest'), throwsFormatException);
  });

  testWidgets(
    'checks for updates and opens the download before login',
    (tester) async {
      const channel = MethodChannel('beatpeck/app_updates');
      final messenger = tester.binding.defaultBinaryMessenger;
      final downloads = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'currentVersion') return '1.0.0+1';
        expect(call.method, 'openDownload');
        downloads.add(call.arguments as String);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final package = switch (Abi.current()) {
        Abi.windowsX64 => _packages[0],
        Abi.windowsArm64 => _packages[1],
        _ => _packages[2],
      };
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            ShadApp(
              theme: rhythmComponentTheme,
              materialThemeBuilder: rhythmMaterialTheme,
              home: AccountPage(
                client: const AccountClient(),
                onLogin: (_, _, _) async {},
                customWindowFrame: false,
              ),
            ),
          );
          await tester.tap(find.byTooltip('检查更新'));
          await tester.pumpAndSettle();
          expect(find.text('当前版本 1.0.0+1'), findsOneWidget);
          expect(find.text('发现新版 1.0.1。'), findsOneWidget);
          await tester.tap(find.text('在浏览器中下载'));
          await tester.pumpAndSettle();
        },
        () => MockClient(
          (_) async => http.Response(
            jsonEncode({
              'tag_name': 'v1.0.1',
              'assets': [
                {'name': package, 'state': 'uploaded'},
              ],
            }),
            200,
          ),
        ),
      );
      expect(downloads, [
        'https://github.com/mzydtc/rhythm_cop/releases/download/v1.0.1/$package',
      ]);
    },
    skip: !AppUpdates.isSupported,
  );
}
