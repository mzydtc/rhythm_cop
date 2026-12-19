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

  test('desktop uses account server and caches a verified package', () async {
    final dir = await Directory.systemTemp.createTemp('beatpeck-test-');
    addTearDown(() => dir.delete(recursive: true));
    for (final (abi, platform) in [
      (Abi.windowsX64, 'windows-x64'),
      (Abi.windowsArm64, 'windows-arm64'),
      (Abi.macosArm64, 'macos-universal'),
      (Abi.macosX64, 'macos-universal'),
    ]) {
      final base = 'https://test.invalid/api/v1/releases/$platform';
      var downloads = 0;
      await http.runWithClient(
        () async {
          final update = await AppUpdates.check('1.9.9+77', api: api, abi: abi);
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
  });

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

  test('Mac accepts no release and rejects a mismatched platform', () async {
    for (final abi in [Abi.macosArm64, Abi.macosX64]) {
      for (final status in [404, 200, 403]) {
        await http.runWithClient(
          () async {
            final result = AppUpdates.check('1.0.0', api: api, abi: abi);
            if (status == 404) {
              expect(await result, isNull);
            } else {
              await expectLater(
                result,
                status == 200
                    ? throwsFormatException
                    : throwsA(isA<http.ClientException>()),
              );
            }
          },
          () => MockClient((request) async {
            expect(request.url.path, '/api/v1/releases/macos-universal/latest');
            return http.Response.bytes(
              utf8.encode(jsonEncode(release('windows-x64'))),
              status,
            );
          }),
        );
      }
    }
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

      final platform = Platform.isMacOS
          ? 'macos-universal'
          : Abi.current() == Abi.windowsArm64
          ? 'windows-arm64'
          : 'windows-x64';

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
          expect(find.text('发现新版 1.10.0。'), findsOneWidget);
          expect(find.text('改善录音'), findsOneWidget);
          expect(find.text('在浏览器中下载'), findsNothing);
        },
        () => MockClient((request) async {
          expect(request.url.path, '/v1/releases/$platform/latest');
          return http.Response.bytes(
            utf8.encode(jsonEncode(release(platform))),
            200,
          );
        }),
      );
      expect(downloads, isEmpty);
    },
    skip: !AppUpdates.isSupported,
  );
}
