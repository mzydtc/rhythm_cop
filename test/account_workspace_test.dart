import 'dart:io';
import 'support/fake_cloud.dart';
import 'support/fake_audio_backend.dart';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:beatpeck/main.dart';
import 'package:beatpeck/src/services/account_client.dart';
import 'package:beatpeck/src/ui/home_page.dart';
import 'package:beatpeck/src/ui/account_page.dart';
import 'package:beatpeck/src/services/account_window.dart';
import 'package:beatpeck/src/ui/rhythm_theme.dart';

class _LocalAccountApi extends FakeCloudApi {
  Set<WorkspaceFeature> allowed = {};
  _LocalAccountApi() {
    offline = true;
  }
  (RegistrationChannel, String, String)? submitted;

  @override
  Future<void> register(
    RegistrationChannel channel,
    String contact,
    String password,
  ) async {
    submitted = (channel, contact, password);
  }

  String? revoked;
  int renewals = 0;

  Json get _workspace => {
    'accountId': 'local-user',
    'accountStatus': 'ACTIVE',
    'renewAfterSeconds': 2,
    'workspaceValidForSeconds': 8,
    'capabilities': {
      for (final feature in WorkspaceFeature.values)
        feature.key: {
          'enabled': allowed.contains(feature),
          'expiresAt': 0,
          'remainingToday': null,
        },
    },
  };

  @override
  Future<AccountTokens> login(
    RegistrationChannel channel,
    String identifier,
    String password,
  ) async {
    if (offline) throw const SocketException('offline');
    return AccountTokens.fromJson({
      'accessToken': 'local-access',
      'refreshToken': 'local-refresh',
      'accessExpiresIn': 900,
      'workspace': _workspace,
    });
  }

  @override
  Future<AccountTokens> refresh(String token) async {
    if (offline) throw const SocketException('offline');
    if (token != 'local-refresh') {
      throw const AccountApiException(401, 'SESSION_REVOKED');
    }
    return AccountTokens.fromJson({
      'accessToken': 'local-access',
      'refreshToken': 'rotated-refresh',
      'accessExpiresIn': 900,
      'workspace': _workspace,
    });
  }

  @override
  Future<WorkspaceAccess> session(String token) async {
    renewals++;
    if (offline) throw const SocketException('offline');
    return WorkspaceAccess.fromJson(_workspace);
  }

  @override
  Future<void> logout(String token) async => revoked = token;
}

void main() {
  testWidgets('restores a saved login after restart and forgets it on logout', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    const storage = FlutterSecureStorage();
    final api = _LocalAccountApi()..offline = false;
    Widget app() => BeatPeckApp(
      audioBackend: FakeAudioBackend(),
      accountClient: api,
      sessionStorage: storage,
    );

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('account-contact')),
      'local@example.test',
    );
    await tester.enterText(
      find.byKey(const Key('account-password')),
      'test-password!',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('account-submit')));
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);
    expect(
      (await storage.readAll()).values.single,
      contains('rotated-refresh'),
    );

    await tester.tap(find.byTooltip('用户信息'));
    await tester.pumpAndSettle();
    expect(find.text('检查更新'), findsNothing);
    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    expect(await storage.readAll(), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsNothing);
  });

  testWidgets('compact account form switches modes and infers phone channel', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(AccountWindow.accountSize);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _LocalAccountApi();
    RegistrationChannel? channel;
    String? contact;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => Theme(
          data: rhythmMaterialTheme(context, ThemeData()),
          child: child!,
        ),
        home: AccountPage(
          client: api,
          customWindowFrame: false,
          onLogin: (value, identifier, password) async {
            channel = value;
            contact = identifier;
          },
        ),
      ),
    );
    expect(find.text('登录账号'), findsOneWidget);
    expect(find.text('暂不登录'), findsNothing);
    expect(find.byTooltip('检查更新'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('account-submit')))
          .onPressed,
      isNull,
    );
    await tester.enterText(
      find.byKey(const Key('account-contact')),
      '13894930303',
    );
    await tester.enterText(
      find.byKey(const Key('account-password')),
      'test-password!',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('account-submit')));
    await tester.pumpAndSettle();
    expect(channel, RegistrationChannel.sms);
    expect(contact, '+8613894930303');
    await tester.tap(find.text('注册'));
    await tester.pumpAndSettle();
    expect(find.text('注册账号'), findsOneWidget);
    expect(find.text('恢复已有申请'), findsNothing);
    expect(find.text('返回'), findsNothing);
    expect(find.text('登录').hitTestable(), findsOneWidget);
    expect(tester.getBottomRight(find.text('登录')).dy, lessThan(480));
    await tester.enterText(
      find.byKey(const Key('account-password')),
      'test-password!',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('account-submit')));
    await tester.pumpAndSettle();
    expect(api.submitted, (
      RegistrationChannel.sms,
      '+8613894930303',
      'test-password!',
    ));
    expect(find.text('注册成功，请等待管理员审核。'), findsOneWidget);
    expect(find.textContaining('验证码'), findsNothing);
    expect(find.text('登录账号'), findsOneWidget);
    await tester.tap(find.text('注册'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();
    expect(find.text('登录账号'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('requires online login and reapplies permissions on renewal', (
    tester,
  ) async {
    final api = _LocalAccountApi();
    await tester.pumpWidget(
      BeatPeckApp(audioBackend: FakeAudioBackend(), accountClient: api),
    );
    expect(find.byType(HomePage), findsNothing);
    await tester.enterText(
      find.byKey(const Key('account-contact')),
      'local@example.test',
    );
    await tester.enterText(
      find.byKey(const Key('account-password')),
      'test-password!',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('account-submit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('无法连接服务器'), findsOneWidget);
    expect(find.byType(HomePage), findsNothing);

    api.offline = false;
    await tester.pump();
    await tester.tap(find.byKey(const Key('account-submit')));
    await tester.pump();
    await tester.pump();
    HomePage workspace() => tester.widget<HomePage>(find.byType(HomePage));
    expect(workspace().permissions, isEmpty);
    IconButton action(String label) => tester.widget<IconButton>(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == label,
      ),
    );
    expect(action('历史').onPressed, isNotNull);
    expect(action('统计分析').onPressed, isNull);

    api.allowed = WorkspaceFeature.values.toSet();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(workspace().permissions, api.allowed);
    expect(action('历史').onPressed, isNotNull);
    expect(action('统计分析').onPressed, isNotNull);
    await tester.tap(find.byTooltip('历史'));
    await tester.pump();

    api.allowed = {WorkspaceFeature.statistics};
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(workspace().permissions, api.allowed);
    expect(action('历史').onPressed, isNotNull);
    expect(action('统计分析').onPressed, isNotNull);
    expect(find.text('全部录音'), findsOneWidget);

    api.offline = true;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(api.renewals, 3);
    expect(find.byType(HomePage), findsNothing);
    expect(find.textContaining('无法在线验证会话'), findsOneWidget);

    api.offline = false;
    await tester.enterText(
      find.byKey(const Key('account-contact')),
      'local@example.test',
    );
    await tester.enterText(
      find.byKey(const Key('account-password')),
      'test-password!',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('account-submit')));
    await tester.pump();
    await tester.pump();
    expect(find.text('退出登录'), findsNothing);
    await tester.tap(find.byTooltip('用户信息'));
    await tester.pumpAndSettle();
    expect(find.text('local@example.test'), findsOneWidget);
    expect(find.text('local-user'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('audio-device')));
    await tester.pumpAndSettle();
    expect(find.text('退出登录'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('account-settings')));
    await tester.pumpAndSettle();
    expect(find.text('检查更新'), findsNothing);
    await tester.tap(find.text('退出登录'));
    await tester.pump();
    expect(api.revoked, 'local-access');
    expect(find.byType(HomePage), findsNothing);
  });
}
