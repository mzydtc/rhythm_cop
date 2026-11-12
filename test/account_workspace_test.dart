import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/main.dart';
import 'package:rhythm_cop/src/services/account_client.dart';
import 'package:rhythm_cop/src/ui/home_page.dart';

class _LocalAccountApi extends AccountClient {
  Set<WorkspaceFeature> allowed = {};
  bool offline = true;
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
  Future<WorkspaceAccess> session(String token) async {
    renewals++;
    if (offline) throw const SocketException('offline');
    return WorkspaceAccess.fromJson(_workspace);
  }

  @override
  Future<void> logout(String token) async => revoked = token;
}

void main() {
  testWidgets('requires online login and reapplies permissions on renewal', (
    tester,
  ) async {
    final api = _LocalAccountApi();
    await tester.pumpWidget(RhythmCopApp(accountClient: api));
    expect(find.byType(HomePage), findsNothing);
    await tester.enterText(
      find.byKey(const Key('account-contact')),
      'local@example.test',
    );
    await tester.enterText(
      find.byKey(const Key('account-password')),
      'test-password!',
    );
    await tester.tap(find.text('联网登录'));
    await tester.pumpAndSettle();
    expect(find.textContaining('无法连接服务器'), findsOneWidget);
    expect(find.byType(HomePage), findsNothing);

    api.offline = false;
    await tester.tap(find.text('联网登录'));
    await tester.pump();
    await tester.pump();
    HomePage workspace() => tester.widget<HomePage>(find.byType(HomePage));
    expect(workspace().permissions, isEmpty);
    IconButton action(String label) => tester.widget<IconButton>(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == label,
      ),
    );
    expect(action('历史').onPressed, isNull);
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
    expect(action('历史').onPressed, isNull);
    expect(action('统计分析').onPressed, isNotNull);
    expect(find.byKey(const ValueKey('waveform-panel')), findsOneWidget);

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
    await tester.tap(find.text('联网登录'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('退出登录'));
    await tester.pump();
    expect(api.revoked, 'local-access');
    expect(find.byType(HomePage), findsNothing);
  });
}
