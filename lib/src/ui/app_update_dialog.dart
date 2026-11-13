import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../services/app_updates.dart';
import 'rhythm_theme.dart';

Future<void> showAppUpdateDialog(BuildContext context) =>
    showRhythmDialog<void>(
      context: context,
      builder: (_) => const _AppUpdateDialog(),
    );

class _AppUpdateDialog extends StatefulWidget {
  const _AppUpdateDialog();

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  String? _currentVersion;
  AppUpdate? _update;
  bool _checking = true;
  bool _checkFailed = false;
  bool _opening = false;
  bool _openFailed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _checkFailed = false;
    });
    try {
      final version = _currentVersion ?? await AppUpdates.currentVersion();
      if (!mounted) return;
      setState(() => _currentVersion = version);
      final update = await AppUpdates.check(version);
      if (mounted) setState(() => _update = update);
    } catch (error) {
      debugPrint('BeatPeck update check failed: $error');
      if (mounted) setState(() => _checkFailed = true);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _openDownload(Uri url) async {
    setState(() {
      _opening = true;
      _openFailed = false;
    });
    var opened = false;
    try {
      opened = await AppUpdates.openDownload(url);
    } catch (error) {
      debugPrint('BeatPeck could not open the update download: $error');
    }
    if (!mounted) return;
    setState(() {
      _opening = false;
      _openFailed = !opened;
    });
  }

  @override
  Widget build(BuildContext context) {
    final update = _update;
    final url = update?.downloadUrl;
    final status = switch ((_checking, _checkFailed, update, url)) {
      (true, _, _, _) => '正在检查更新…',
      (_, true, _, _) => '无法检查更新，请稍后重试。',
      (_, _, null, _) => '暂无可用更新。',
      (_, _, final update?, null) => '发现新版 ${update.version}，当前平台的发行包尚未提供。',
      (_, _, final update?, _) => '发现新版 ${update.version}。',
    };

    return ShadDialog(
      title: const Text('检查更新'),
      constraints: const BoxConstraints(maxWidth: 400),
      actions: [
        ShadButton.ghost(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
        if (_checkFailed)
          ShadButton(onPressed: _check, child: const Text('重试')),
        if (url != null)
          ShadButton(
            onPressed: _opening ? null : () => _openDownload(url),
            child: const Text('在浏览器中下载'),
          ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          if (_currentVersion case final version?) Text('当前版本 $version'),
          Text(status),
          if (_checking) const LinearProgressIndicator(),
          if (url != null)
            Text(
              Platform.isWindows
                  ? '下载后，关闭 BeatPeck，将 ZIP 解压到新目录，再启动新版。'
                  : '下载后，关闭 BeatPeck，打开 DMG 并将新版拖入「应用程序」。',
            ),
          if (_openFailed) const Text('无法打开浏览器，请重试。'),
        ],
      ),
    );
  }
}
