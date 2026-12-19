import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../services/account_client.dart';
import '../app_brand.dart';
import 'app_logo.dart';
import 'app_update_dialog.dart';
import 'rhythm_theme.dart';

String accountError(Object error) {
  if (error is TimeoutException || error is IOException) {
    return '无法连接服务器，请检查网络后重试。';
  }
  if (error is AccountApiException) {
    return switch (error.code) {
      'INVALID_API_URL' => '服务地址无效，远程服务需要使用 HTTPS。',
      'INVALID_CONTACT' => '请输入有效的邮箱或带国家区号的手机号。',
      'INVALID_CREDENTIALS' => '账号或密码错误。',
      'ACCOUNT_EXISTS' => '该账号已注册，请直接登录。',
      'ACCOUNT_DISABLED' => '账号已被停用，请联系管理员。',
      'INVALID_PASSWORD' => '密码至少需要 12 个字符，UTF-8 编码后最多 72 字节。',
      'PENDING_REVIEW' => '账号已注册，请等待管理员审核。',
      'REGISTRATION_REJECTED' => '审核未通过，请联系管理员。',
      'RATE_LIMITED' => '操作过于频繁，请稍后重试。',
      'FEATURE_FORBIDDEN' => '当前账号未开通此功能。',
      'QUOTA_EXHAUSTED' => '今日配额已用完。',
      'ASSET_CHANGED' => '云端文件已在另一台设备修改，本机副本仍保留。',
      'ASSET_TOO_LARGE' => '文件超出云端同步大小限制。',
      'CLOUD_STORAGE_FULL' => '账号云端存储空间已满。',
      'UNSUPPORTED_SCORE' => '不支持此乐谱格式。',
      'INVALID_SCORE' => '服务端无法解析此乐谱，请检查文件。',
      'SCORE_TOO_LARGE' => '乐谱文件不能超过 8 MiB。',
      'SCORE_PARSER_BUSY' => '乐谱解析服务繁忙，请稍后重试。',
      'SCORE_PARSER_UNAVAILABLE' => '乐谱解析服务暂不可用。',
      'SCORE_PARSE_TIMEOUT' => '乐谱解析超时，请稍后重试。',
      _ => '服务器暂时无法完成操作（HTTP ${error.status}）。',
    };
  }
  return '无法读取服务器响应，请稍后重试。';
}

class AccountPage extends StatefulWidget {
  const AccountPage({
    super.key,
    required this.client,
    required this.onLogin,
    required this.customWindowFrame,
    this.notice,
    this.onRetrySession,
  });

  final AccountClient client;
  final Future<void> Function(RegistrationChannel, String, String) onLogin;
  final bool customWindowFrame;
  final String? notice;
  final VoidCallback? onRetrySession;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final _contact = TextEditingController();
  final _password = TextEditingController();
  RegistrationChannel get _channel => _contact.text.contains('@')
      ? RegistrationChannel.email
      : RegistrationChannel.sms;
  String get _identifier {
    final value = _contact.text.trim();
    return RegExp(r'^1\d{10}$').hasMatch(value) ? '+86$value' : value;
  }

  bool _registering = false;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(
      checkForUpdatesOnStartup(
        context,
        canRestart: () => !_busy && !_registering,
      ),
    );
  }

  @override
  void dispose() {
    _contact.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) _message = accountError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _switchMode(bool registering) {
    _password.clear();
    setState(() {
      _registering = registering;
      _message = null;
    });
  }

  Future<void> _submit() => _run(() async {
    final contact = _identifier;
    if (contact.isEmpty || _password.text.isEmpty) {
      _message = '请填写账号信息。';
      return;
    }
    if (_registering) {
      await widget.client.register(_channel, contact, _password.text);
      if (!mounted) return;
      _switchMode(false);
      _message = '注册成功，请等待管理员审核。';
    } else {
      await widget.onLogin(_channel, contact, _password.text);
    }
  });

  InputDecoration _decoration(String hint) => InputDecoration(hintText: hint);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: RhythmBackdrop(
      child: Column(
        children: [
          SizedBox(
            height: 40,
            child: Row(
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      AppLogo(size: 28),
                      SizedBox(width: 8),
                      Text(AppBrand.name, style: TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
                Expanded(
                  child: widget.customWindowFrame
                      ? const DragToMoveArea(child: SizedBox.expand())
                      : const SizedBox.expand(),
                ),
                if (widget.customWindowFrame)
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => windowManager.close(),
                    icon: const Icon(
                      Icons.close,
                      size: 20,
                      color: RhythmColors.muted,
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(24, _registering ? 20 : 0, 24, 20),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 332),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _registering ? '注册账号' : '登录账号',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 40),
                      if (widget.notice != null) ...[
                        Text(
                          widget.notice!,
                          style: const TextStyle(color: RhythmColors.muted),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (!_registering && widget.onRetrySession != null)
                        TextButton(
                          onPressed: _busy ? null : widget.onRetrySession,
                          child: const Text('重试恢复登录'),
                        ),
                      TextField(
                        controller: _contact,
                        enabled: !_busy,
                        key: const Key('account-contact'),
                        autofocus: true,
                        keyboardType: TextInputType.emailAddress,
                        decoration: _decoration('手机号/邮箱'),
                        onChanged: (_) => setState(() {}),
                        textInputAction: TextInputAction.next,
                      ),
                      const SizedBox(height: 15),
                      _passwordField(
                        '密码',
                        onSubmitted: (_) {
                          _submit();
                        },
                      ),
                      const SizedBox(height: 15),
                      if (_registering) ...[
                        const Text(
                          '密码至少 12 个字符。管理员审核通过后即可登录。',
                          style: TextStyle(
                            color: RhythmColors.muted,
                            fontSize: 13,
                            height: 1.6,
                          ),
                        ),
                        const SizedBox(height: 15),
                      ],
                      FilledButton(
                        key: const Key('account-submit'),
                        onPressed:
                            _busy ||
                                _contact.text.trim().isEmpty ||
                                _password.text.isEmpty
                            ? null
                            : _submit,
                        child: Text(_registering ? '注册' : '登录'),
                      ),
                      if (!_registering)
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                  _message = '请联系管理员协助重置密码。';
                                }),
                          style: TextButton.styleFrom(
                            foregroundColor: RhythmColors.muted,
                          ),
                          child: const Text('忘记密码'),
                        ),
                      if (_busy) const LinearProgressIndicator(),
                      if (_message != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _message!,
                          key: const Key('account-message'),
                          style: const TextStyle(
                            color: RhythmColors.muted,
                            height: 1.5,
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            _registering ? '已有账号？' : '还没有账号？',
                            style: const TextStyle(color: RhythmColors.muted),
                          ),
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => _switchMode(!_registering),
                            child: Text(_registering ? '登录' : '注册'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _passwordField(String label, {ValueChanged<String>? onSubmitted}) =>
      TextField(
        key: const Key('account-password'),
        controller: _password,
        enabled: !_busy,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        decoration: _decoration(label),
        onChanged: (_) => setState(() {}),
        onSubmitted: onSubmitted,
      );
}
