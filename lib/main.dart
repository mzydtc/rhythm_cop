import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'src/app_brand.dart';
import 'src/services/account_client.dart';
import 'src/services/audio_backend.dart';
import 'src/services/account_window.dart';
import 'src/services/cloud_practice.dart';
import 'src/services/cloud_score.dart';
import 'src/services/cloud_library.dart';
import 'src/services/local_data.dart';
import 'src/services/windows_update.dart';
import 'src/ui/account_page.dart';
import 'src/ui/home_page.dart';
import 'src/ui/rhythm_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows || Platform.isMacOS) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(WindowsUpdate.instance.startupResult);
    });
  }
  var customWindowFrame = false;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
    try {
      await windowManager.ensureInitialized();
      await windowManager.setTitle(AppBrand.name);
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
      customWindowFrame = true;
    } catch (error) {
      debugPrint('Could not configure the ${AppBrand.name} window: $error');
      unawaited(AccountWindow.reveal());
    }
  }
  runApp(
    BeatPeckApp(
      customWindowFrame: customWindowFrame,
      openStorage: LocalData.openDesktop,
      sessionStorage: const FlutterSecureStorage(
        mOptions: MacOsOptions(usesDataProtectionKeychain: false),
      ),
      storageRoot: LocalData.desktopDirectory(),
    ),
  );
}

class BeatPeckApp extends StatefulWidget {
  const BeatPeckApp({
    super.key,
    this.customWindowFrame = false,
    this.audioBackend,
    this.openStorage,
    this.sessionStorage,
    this.storageRoot,
    this.accountClient = const AccountClient(),
  });

  final bool customWindowFrame;
  final AudioBackend? audioBackend;
  final AccountClient accountClient;
  final FlutterSecureStorage? sessionStorage;
  final Future<LocalData> Function()? openStorage;
  final Directory? storageRoot;

  @override
  State<BeatPeckApp> createState() => _BeatPeckAppState();
}

class _BeatPeckAppState extends State<BeatPeckApp> {
  LocalData? _storage;
  AccountTokens? _tokens;
  String? _accountContact;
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
  bool _restoring = false;
  bool _canRetry = false;
  Future<void> _sessionWrite = Future.value();
  String get _sessionKey =>
      'beatpeck.session.v1:${widget.accountClient.baseUrl}';

  Future<void> _saveSession({String? refresh, String? contact}) {
    final storage = widget.sessionStorage;
    if (storage == null) return Future.value();
    final key = _sessionKey;
    _sessionWrite = _sessionWrite.then((_) async {
      try {
        if (refresh == null) {
          await storage.delete(key: key);
        } else {
          await storage.write(
            key: key,
            value: jsonEncode({'refresh': refresh, 'contact': contact}),
          );
        }
      } catch (_) {
        debugPrint('Could not update the saved BeatPeck session.');
      }
    });
    return _sessionWrite;
  }

  Future<void> _restoreSession() async {
    final storage = widget.sessionStorage;
    if (storage == null || _restoring) return;
    setState(() => _restoring = true);
    try {
      await _sessionWrite;
      final saved = await storage.read(key: _sessionKey);
      if (saved == null || !mounted) return;
      final data = jsonDecode(saved) as Map<String, dynamic>;
      final refresh = data['refresh'] as String;
      final contact = data['contact'] as String;
      if (!await _openStorage() || !mounted) return;
      final tokens = await widget.accountClient.refresh(refresh);
      if (!mounted) return;
      await _startSession(tokens, contact);
    } catch (error) {
      if (!mounted) return;
      if (_invalidSession(error) ||
          error is FormatException ||
          error is TypeError) {
        await _saveSession();
        _notice = '保存的会话已失效，请重新登录。';
        _canRetry = false;
      } else {
        _notice = '暂时无法恢复登录，请检查网络后重试。';
        _canRetry = true;
      }
    } finally {
      if (mounted) {
        setState(() => _restoring = false);
        if (_access == null && widget.customWindowFrame) {
          unawaited(AccountWindow.showAccount());
        }
      }
    }
  }

  bool _invalidSession(Object error) =>
      error is AccountApiException && [401, 403].contains(error.status);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_verify()));
    unawaited(_restoreSession());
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
    if (!await _openStorage() || !mounted) return;
    final tokens = await widget.accountClient.login(channel, contact, password);
    if (mounted) await _startSession(tokens, contact);
  }

  Future<bool> _openStorage() async {
    final openStorage = widget.openStorage;
    if (openStorage != null && _storage == null) {
      final storage = await openStorage();
      if (!mounted) {
        storage.close();
        return false;
      }
      _storage = storage;
    }
    return true;
  }

  Future<void> _startSession(AccountTokens tokens, String contact) async {
    if (!tokens.workspace.active) {
      await _revoke(tokens.access);
      throw const AccountApiException(403, 'ACCOUNT_DISABLED');
    }
    await _saveSession(refresh: tokens.refresh, contact: contact);
    if (!mounted) return;
    _canRetry = false;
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
    _accountContact = contact;
    _updateTokens(tokens);
    if (widget.customWindowFrame) {
      await AccountWindow.showWorkspace(() {
        if (mounted && _sessionVersion == version) _accept(tokens.workspace);
      });
    } else {
      _accept(tokens.workspace);
    }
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
    if (tokens == null || _access == null) return;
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
        _lock('会话已失效，请重新登录。', clearSaved: true);
        return;
      }
      if (rotated != null) {
        _updateTokens(rotated);
        unawaited(
          _saveSession(refresh: rotated.refresh, contact: _accountContact),
        );
      }
      _accept(workspace);
    } catch (error) {
      if (mounted && _sessionVersion == version) {
        _lock(
          _invalidSession(error) ? '会话已失效，请重新登录。' : '无法在线验证会话，请检查网络后重试。',
          clearSaved: _invalidSession(error),
        );
      }
    } finally {
      if (_sessionVersion == version) _checking = false;
    }
  }

  void _lock(String? notice, {bool clearSaved = false}) {
    if (clearSaved) unawaited(_saveSession());
    _canRetry = !clearSaved && widget.sessionStorage != null;
    if (widget.customWindowFrame) {
      unawaited(AccountWindow.showAccount());
    }
    _heartbeat?.cancel();
    _lease?.cancel();
    _sessionVersion++;
    _checking = false;
    _tokens = null;
    _accountContact = null;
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
    _lock(null, clearSaved: true);
    if (tokens != null) unawaited(_revoke(tokens.access));
  }

  @override
  Widget build(BuildContext context) {
    final access = _access;
    return ShadApp(
      key: ValueKey(access != null),
      title: AppBrand.name,
      theme: rhythmComponentTheme,
      themeMode: ThemeMode.light,
      materialThemeBuilder: rhythmMaterialTheme,
      home: _restoring && access == null
          ? Scaffold(
              body: Stack(
                children: [
                  const Center(child: CircularProgressIndicator()),
                  if (widget.customWindowFrame)
                    Align(
                      alignment: Alignment.topRight,
                      child: IconButton(
                        tooltip: '关闭',
                        onPressed: windowManager.close,
                        icon: const Icon(Icons.close),
                      ),
                    ),
                ],
              ),
            )
          : access == null
          ? AccountPage(
              client: widget.accountClient,
              onLogin: _login,
              notice: _notice,
              onRetrySession: _canRetry ? _restoreSession : null,
              customWindowFrame: widget.customWindowFrame,
            )
          : HomePage(
              audioBackend: widget.audioBackend,
              storage: _storage,
              storageRoot: widget.storageRoot,
              customWindowFrame: widget.customWindowFrame,
              permissions: WorkspaceFeature.values.where(access.allows).toSet(),
              onLogout: _logout,
              accountId: access.accountId,
              accountContact: _accountContact,
              cloud: _cloud,
              cloudScore: _cloudScore,
              cloudLibrary: _cloudLibrary,
            ),
    );
  }
}
