import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:crypto/crypto.dart';
import 'package:beatpeck/src/services/account_client.dart';
import 'package:beatpeck/src/services/app_updates.dart';
import 'package:beatpeck/src/services/windows_update.dart';
import 'package:beatpeck/src/ui/account_page.dart';
import 'package:beatpeck/src/ui/app_update_dialog.dart';
import 'package:beatpeck/src/ui/rhythm_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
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
  Abi abi = Abi.macosX64,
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
  testWidgets('restart respects exit vetoes before committing the update', (
    tester,
  ) async {
    final job = Directory.systemTemp.createTempSync('beatpeck-restart-');
    final apply = File('${job.path}/apply');
    File('${job.path}/ready').createSync();
    var allow = false;
    final listener = AppLifecycleListener(
      onExitRequested: () async {
        expect(apply.existsSync(), isFalse);
        return allow ? AppExitResponse.exit : AppExitResponse.cancel;
      },
    );
    addTearDown(() {
      listener.dispose();
      job.deleteSync(recursive: true);
    });
    await tester.runAsync(() async {
      await expectLater(
        WindowsUpdate.requestRestart(job),
        throwsA(isA<UpdateFailure>()),
      );
      expect(apply.existsSync(), isFalse);
      allow = true;
      // TestWidgetsFlutterBinding intercepts required exits with a FlutterError.
      await expectLater(
        WindowsUpdate.requestRestart(job),
        throwsA(
          isA<FlutterError>().having(
            (error) => error.message,
            'message',
            contains('Unexpected application exit request'),
          ),
        ),
      );
      expect(apply.existsSync(), isTrue);
    });
  });

  testWidgets(
    'restart reports the running version and distinguishes rollback',
    (tester) async {
      const channel = MethodChannel('beatpeck/app_updates');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => '0.1.3+4');
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        ShadApp(
          theme: rhythmComponentTheme,
          materialThemeBuilder: rhythmMaterialTheme,
          home: const Text('home'),
        ),
      );
      for (final (result, title) in [
        (UpdateResult.installed, '更新成功'),
        (UpdateResult.rolledBack, '更新失败'),
        (UpdateResult.unconfirmed, '更新尚未确认'),
      ]) {
        final dialog = showUpdateResult(
          tester.element(find.text('home')),
          result,
        );
        await tester.pumpAndSettle();
        expect(find.text(title), findsOneWidget);
        expect(find.textContaining('0.1.3'), findsOneWidget);
        await tester.tap(find.text('知道了'));
        await tester.pumpAndSettle();
        await dialog;
      }
    },
  );

  const api = AccountClient(baseUrl: 'https://test.invalid/api/');
  Map<String, Object> release(String platform) => {
    'platform': platform,
    'version': '1.10.0',
    'published': true,
    'notes': '改善录音',
    'size': 3,
    'sha256': sha256.convert([1, 2, 3]).toString(),
    'downloadPath': '/v1/releases/$platform/1.10.0/download',
  };

  test(
    'Windows uses the account server and downloads a verified full ZIP once',
    () async {
      final dir = await Directory.systemTemp.createTemp('beatpeck-test-');
      addTearDown(() => dir.delete(recursive: true));
      for (final (abi, platform) in [
        (Abi.windowsX64, 'windows-x64'),
        (Abi.windowsArm64, 'windows-arm64'),
      ]) {
        final base = 'https://test.invalid/api/v1/releases/$platform';
        var downloads = 0;
        await http.runWithClient(
          () async {
            final update = await AppUpdates.check(
              '1.9.9+77',
              api: api,
              abi: abi,
            );
            expect(update!.version, '1.10.0');
            expect(update.notes, '改善录音');
            expect(
              await AppUpdates.check('1.10.0+1', api: api, abi: abi),
              isNull,
            );
            final installer = WindowsUpdate(api, dir);
            final file = await installer.download(update);
            expect(await file.readAsBytes(), [1, 2, 3]);
            await installer.download(update);
            expect(downloads, 1);
            await file.delete();
          },
          () => MockClient((request) async {
            expect(request.followRedirects, isFalse);
            expect(request.headers.containsKey('Authorization'), isFalse);
            if (request.url.toString() == '$base/latest') {
              return http.Response.bytes(
                utf8.encode(jsonEncode(release(platform))),
                200,
              );
            }
            expect(request.url.toString(), '$base/1.10.0/download');
            downloads++;
            return http.Response.bytes([1, 2, 3], 200);
          }),
        );
      }
    },
  );

  test(
    'Windows rejects other origins, oversized metadata and corrupt downloads',
    () async {
      final dir = await Directory.systemTemp.createTemp('beatpeck-test-');
      addTearDown(() => dir.delete(recursive: true));
      final data = release('windows-x64');
      Future<AppUpdate?> check() =>
          AppUpdates.check('1.0.0', api: api, abi: Abi.windowsX64);
      await http.runWithClient(
        () async {
          final update = await check();
          await expectLater(
            WindowsUpdate(api, dir).download(update!),
            throwsA(isA<UpdateFailure>()),
          );
          expect(await dir.list().isEmpty, isTrue);
          data['downloadPath'] = 'https://elsewhere.invalid/file';
          await expectLater(check(), throwsFormatException);
          data['notes'] = 'a' * 17000;
          await expectLater(check(), throwsFormatException);
        },
        () => MockClient(
          (request) async => request.url.path.endsWith('/latest')
              ? http.Response.bytes(utf8.encode(jsonEncode(data)), 200)
              : http.Response.bytes([3, 2, 1], 200),
        ),
      );
    },
  );

  test('selects the package matching the running app platform', () async {
    for (final (abi, package) in [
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
    'automatically checks once before login using the platform release service',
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

      final platform = Abi.current() == Abi.windowsArm64
          ? 'windows-arm64'
          : 'windows-x64';
      final package = _packages[2];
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
          expect(find.byTooltip('检查更新'), findsNothing);
          await tester.pumpAndSettle();
          expect(find.text('当前版本 1.0.0+1'), findsOneWidget);
          if (Platform.isWindows) {
            expect(find.text('发现新版 1.10.0。'), findsOneWidget);
            expect(find.text('改善录音'), findsOneWidget);
            expect(find.textContaining('缺少 Updater.exe'), findsOneWidget);
            expect(find.text('在浏览器中下载'), findsNothing);
            return;
          }
          expect(find.text('发现新版 1.0.1。'), findsOneWidget);
          await tester.tap(find.text('在浏览器中下载'));
          await tester.pumpAndSettle();
        },
        () => MockClient((request) async {
          if (Platform.isWindows) {
            expect(request.url.path, '/v1/releases/$platform/latest');
            return http.Response.bytes(
              utf8.encode(jsonEncode(release(platform))),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'tag_name': 'v1.0.1',
              'assets': [
                {'name': package, 'state': 'uploaded'},
              ],
            }),
            200,
          );
        }),
      );
      expect(downloads, [
        if (Platform.isMacOS)
          'https://github.com/mzydtc/rhythm_cop/releases/download/v1.0.1/$package',
      ]);
    },
    skip: !AppUpdates.isSupported,
  );
}
