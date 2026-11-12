import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../services/account_client.dart';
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
      'ACCOUNT_DISABLED' => '账号已被停用，请联系管理员。',
      'INVALID_PASSWORD' => '密码至少需要 12 个字符，UTF-8 编码后最多 72 字节。',
      'INVALID_CODE' => '验证码有误，请检查后重试。',
      'CODE_UNAVAILABLE' => '验证码暂不可用或已过期，请联系管理员重新发送。',
      'REGISTRATION_EXPIRED' => '注册申请已过期，请重新申请。',
      'REGISTRATION_NOT_FOUND' => '无法找到申请，请核对申请凭据。',
      'STATE_CONFLICT' => '申请状态已变化，请刷新后重试。',
      'SMS_UNAVAILABLE' => '当前服务暂未开通短信注册，请使用邮箱。',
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
  });

  final AccountClient client;
  final Future<void> Function(RegistrationChannel, String, String) onLogin;
  final bool customWindowFrame;
  final String? notice;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final _contact = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  final _resume = TextEditingController();
  RegistrationChannel _channel = RegistrationChannel.email;
  RegistrationTicket? _ticket;
  RegistrationStatus? _status;
  Timer? _poll;
  bool _registering = false;
  bool _restoring = false;
  bool _busy = false;
  bool _polling = false;
  bool _ready = false;
  String? _message;

  @override
  void dispose() {
    _poll?.cancel();
    _contact.dispose();
    _password.dispose();
    _code.dispose();
    _resume.dispose();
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
    _poll?.cancel();
    _password.clear();
    _code.clear();
    _resume.clear();
    setState(() {
      _registering = registering;
      _restoring = false;
      _ticket = null;
      _status = null;
      _ready = false;
      _message = null;
    });
  }

  Future<void> _track(RegistrationTicket ticket) async {
    final status = await widget.client.registration(ticket);
    if (!mounted) return;
    _ticket = ticket;
    _status = status;
    _schedulePolling();
  }

  void _schedulePolling() {
    _poll?.cancel();
    _poll = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_pollStatus()),
    );
  }

  Future<void> _pollStatus() async {
    final ticket = _ticket;
    if (ticket == null ||
        _busy ||
        _polling ||
        _status?.state == 'REJECTED' ||
        _status?.state == 'ACTIVATED') {
      return;
    }
    _polling = true;
    try {
      final status = await widget.client.registration(ticket);
      if (mounted && !_busy && identical(_ticket, ticket)) {
        setState(() => _status = status);
      }
    } catch (_) {
      // Manual refresh reports errors without interrupting form input.
    } finally {
      _polling = false;
    }
  }

  Future<void> _refresh() async {
    final status = await widget.client.registration(_ticket!);
    if (mounted) _status = status;
  }

  Future<void> _submit() => _run(() async {
    final contact = _contact.text.trim();
    if (contact.isEmpty || (!_registering && _password.text.isEmpty)) {
      _message = '请填写账号信息。';
      return;
    }
    if (_registering) {
      final ticket = await widget.client.register(_channel, contact);
      if (!mounted) return;
      _ticket = ticket;
      _schedulePolling();
      await _refresh();
    } else {
      await widget.onLogin(_channel, contact, _password.text);
    }
  });

  Future<void> _restore() => _run(() async {
    try {
      final data =
          jsonDecode(utf8.decode(base64Url.decode(_resume.text.trim())))
              as Json;
      final ticket = RegistrationTicket.fromJson(data);
      await _track(ticket);
      if (mounted) {
        _resume.clear();
        _restoring = false;
      }
    } on FormatException {
      _message = '申请凭据格式有误。';
    } on TypeError {
      _message = '申请凭据格式有误。';
    }
  });

  Future<void> _copyTicket() => _run(() async {
    final ticket = _ticket!;
    await Clipboard.setData(
      ClipboardData(
        text: base64Url.encode(
          utf8.encode(
            jsonEncode({'id': ticket.id, 'registrationToken': ticket.token}),
          ),
        ),
      ),
    );
    if (mounted) _message = '已复制申请凭据，请妥善保管。';
  });

  Future<void> _activate() => _run(() async {
    if (!RegExp(r'^\d{6}$').hasMatch(_code.text.trim())) {
      _message = '请输入六位验证码。';
      return;
    }
    await widget.client.activate(_ticket!, _code.text.trim(), _password.text);
    if (!mounted) return;
    _switchMode(false);
    _message = '账号已激活，请登录。';
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    body: RhythmBackdrop(
      child: Column(
        children: [
          if (widget.customWindowFrame)
            const SizedBox(
              height: 36,
              child: Row(
                children: [
                  Expanded(
                    child: DragToMoveArea(
                      child: ColoredBox(
                        color: Colors.transparent,
                        child: SizedBox.expand(),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 158,
                    child: WindowCaption(brightness: Brightness.light),
                  ),
                ],
              ),
            ),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        spacing: 12,
                        children: [
                          Text(
                            _registering ? '注册 Rhythm Cop' : '登录 Rhythm Cop',
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                          if (widget.notice != null) Text(widget.notice!),
                          if (_ticket != null)
                            ..._application()
                          else if (_restoring) ...[
                            TextField(
                              controller: _resume,
                              enabled: !_busy,
                              obscureText: true,
                              decoration: const InputDecoration(
                                labelText: '申请凭据',
                              ),
                            ),
                            FilledButton(
                              onPressed: _busy ? null : _restore,
                              child: const Text('查询申请'),
                            ),
                          ] else ...[
                            DropdownButtonFormField<RegistrationChannel>(
                              initialValue: _channel,
                              decoration: const InputDecoration(
                                labelText: '账号类型',
                              ),
                              items: [
                                for (final channel
                                    in RegistrationChannel.values)
                                  DropdownMenuItem(
                                    value: channel,
                                    child: Text(channel.label),
                                  ),
                              ],
                              onChanged: _busy
                                  ? null
                                  : (value) =>
                                        setState(() => _channel = value!),
                            ),
                            TextField(
                              controller: _contact,
                              enabled: !_busy,
                              key: const Key('account-contact'),
                              decoration: InputDecoration(
                                labelText: _channel.label,
                                hintText: _channel == RegistrationChannel.sms
                                    ? '+8613812345678'
                                    : null,
                              ),
                            ),
                            if (!_registering)
                              _passwordField(
                                '密码',
                                onSubmitted: (_) => _submit(),
                              ),
                            FilledButton(
                              onPressed: _busy ? null : _submit,
                              child: Text(_registering ? '提交注册申请' : '联网登录'),
                            ),
                            if (_registering)
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => setState(() {
                                        _restoring = true;
                                        _message = null;
                                      }),
                                child: const Text('恢复已有申请'),
                              ),
                          ],
                          if (_busy) const LinearProgressIndicator(),
                          if (_message != null)
                            Text(_message!, key: const Key('account-message')),
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => _switchMode(!_registering),
                            child: Text(_registering ? '返回登录' : '申请注册'),
                          ),
                        ],
                      ),
                    ),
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
        decoration: InputDecoration(labelText: label),
        onSubmitted: onSubmitted,
      );

  List<Widget> _application() {
    final status = _status;
    final approved = status?.state == 'APPROVED';
    final canActivate = status?.canActivate ?? false;
    return [
      Text(switch (status?.state) {
        'PENDING_REVIEW' => '申请已提交，等待管理员审核。',
        'REJECTED' => '申请未通过审核，请联系管理员。',
        'ACTIVATED' => '账号已激活，可以返回登录。',
        'APPROVED' when canActivate => '验证码已由管理员发送，请输入收到的验证码。',
        'APPROVED' when _ready => '已标记准备接收，请联系管理员手动发送验证码。',
        'APPROVED' => '申请已通过，请标记准备接收，再联系管理员发送验证码。',
        _ => '正在查询申请状态。',
      }),
      if (approved && !canActivate)
        FilledButton(
          onPressed: _busy
              ? null
              : () => _run(() async {
                  await widget.client.ready(_ticket!);
                  if (mounted) _ready = true;
                }),
          child: const Text('我已准备接收'),
        ),
      if (canActivate) ...[
        TextField(
          controller: _code,
          enabled: !_busy,
          key: const Key('registration-code'),
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: '验证码'),
        ),
        _passwordField('设置密码'),
        FilledButton(
          onPressed: _busy ? null : _activate,
          child: const Text('激活账号'),
        ),
      ],
      OutlinedButton(
        onPressed: _busy ? null : () => _run(_refresh),
        child: const Text('刷新申请状态'),
      ),
      TextButton(
        onPressed: _busy ? null : _copyTicket,
        child: const Text('复制申请凭据'),
      ),
    ];
  }
}
