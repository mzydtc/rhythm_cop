import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'src/services/account_client.dart';
import 'src/services/cloud_practice.dart';
import 'src/services/cloud_score.dart';
import 'src/services/cloud_library.dart';
import 'src/ui/account_page.dart';
import 'src/ui/home_page.dart';
import 'src/ui/rhythm_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  var customWindowFrame = false;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
    try {
      await windowManager.ensureInitialized();
      await windowManager.setTitle('Rhythm Cop');
      await windowManager.setMinimumSize(const Size(720, 520));
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
      customWindowFrame = true;
    } catch (error) {
      debugPrint('Could not configure the Rhythm Cop window: $error');
    }
  }
  runApp(RhythmCopApp(customWindowFrame: customWindowFrame));
}

class RhythmCopApp extends StatefulWidget {
  const RhythmCopApp({
    super.key,
    this.customWindowFrame = false,
    this.accountClient = const AccountClient(),
  });

  final bool customWindowFrame;
  final AccountClient accountClient;

  @override
  State<RhythmCopApp> createState() => _RhythmCopAppState();
}

class _RhythmCopAppState extends State<RhythmCopApp> {
  AccountTokens? _tokens;
  CloudPractice? _cloud;
  CloudScore? _cloudScore;
  CloudLibrary? _cloudLibrary;
  WorkspaceAccess? _access;
  DateTime? _accessExpires, _leaseExpires;
  Timer? _heartbeat, _lease;
  late final AppLifecycleListener _lifecycle;
  String? _notice;
  int _sessionVersion = 0;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_verify()));
  }

  @override
  void dispose() {
    _heartbeat?.cancel();
    _lease?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _login(
    RegistrationChannel channel,
    String contact,
    String password,
  ) async {
    final tokens = await widget.accountClient.login(channel, contact, password);
    if (!mounted) return;
    if (!tokens.workspace.active) {
      await _revoke(tokens.access);
      throw const AccountApiException(403, 'ACCOUNT_DISABLED');
    }
    _sessionVersion++;
    final version = _sessionVersion;
    String? token() =>
        mounted && _sessionVersion == version ? _tokens?.access : null;
    _cloudScore = CloudScore(widget.accountClient, token);
    _cloudLibrary = CloudLibrary(
      widget.accountClient,
      tokens.workspace.accountId,
      token,
    );
    _cloud = CloudPractice(
      widget.accountClient,
      () => mounted && _sessionVersion == version ? _tokens?.access : null,
    );
    _updateTokens(tokens);
    _accept(tokens.workspace);
  }

  void _updateTokens(AccountTokens tokens) {
    _tokens = tokens;
    _accessExpires = DateTime.now().add(tokens.expiresIn);
  }

  void _accept(WorkspaceAccess workspace) {
    _heartbeat?.cancel();
    _lease?.cancel();
    _leaseExpires = DateTime.now().add(workspace.validFor);
    _lease = Timer(workspace.validFor, () => _lock('会话校验已超时，请联网重新登录。'));
    final interval = workspace.renewAfter < workspace.validFor
        ? workspace.renewAfter
        : workspace.validFor ~/ 2;
    _heartbeat = Timer(interval, () => unawaited(_verify()));
    setState(() => _access = workspace);
  }

  Future<void> _verify() async {
    final tokens = _tokens;
    if (tokens == null) return;
    if (!_leaseExpires!.isAfter(DateTime.now())) {
      _lock('会话校验已超时，请联网重新登录。');
      return;
    }
    if (_checking) return;
    _checking = true;
    final version = _sessionVersion;
    try {
      final refresh = !_accessExpires!.isAfter(
        DateTime.now().add(_access!.renewAfter),
      );
      final rotated = refresh
          ? await widget.accountClient.refresh(tokens.refresh)
          : null;
      final workspace =
          rotated?.workspace ??
          await widget.accountClient.session(tokens.access);
      if (!mounted || _sessionVersion != version) {
        if (rotated != null) await _revoke(rotated.access);
        return;
      }
      if (!workspace.active || workspace.accountId != _access!.accountId) {
        _lock('会话已失效，请重新登录。');
        return;
      }
      if (rotated != null) _updateTokens(rotated);
      _accept(workspace);
    } catch (error) {
      if (mounted && _sessionVersion == version) {
        _lock(
          error is AccountApiException && [401, 403].contains(error.status)
              ? '会话已失效，请重新登录。'
              : '无法在线验证会话，请检查网络并重新登录。',
        );
      }
    } finally {
      if (_sessionVersion == version) _checking = false;
    }
  }

  void _lock(String? notice) {
    _heartbeat?.cancel();
    _lease?.cancel();
    _sessionVersion++;
    _checking = false;
    _tokens = null;
    _cloud = null;
    _cloudScore = null;
    _cloudLibrary = null;
    setState(() {
      _access = null;
      _notice = notice;
    });
  }

  Future<void> _revoke(String access) async {
    try {
      await widget.accountClient.logout(access);
    } catch (_) {
      // The workspace is already locked even if the server cannot be reached.
    }
  }

  void _logout() {
    final tokens = _tokens;
    _lock(null);
    if (tokens != null) unawaited(_revoke(tokens.access));
  }

  @override
  Widget build(BuildContext context) {
    final access = _access;
    return ShadApp(
      key: ValueKey(access != null),
      title: 'Rhythm Cop',
      theme: rhythmComponentTheme,
      themeMode: ThemeMode.light,
      materialThemeBuilder: rhythmMaterialTheme,
      home: access == null
          ? AccountPage(
              client: widget.accountClient,
              onLogin: _login,
              notice: _notice,
              customWindowFrame: widget.customWindowFrame,
            )
          : HomePage(
              customWindowFrame: widget.customWindowFrame,
              permissions: WorkspaceFeature.values.where(access.allows).toSet(),
              onLogout: _logout,
              cloud: _cloud,
              cloudScore: _cloudScore,
              cloudLibrary: _cloudLibrary,
            ),
    );
  }
}
