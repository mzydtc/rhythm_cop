import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../services/app_updates.dart';
import '../services/windows_update.dart';
import 'rhythm_theme.dart';

Future<(String, AppUpdate)?>? _startup;
bool _prompted = false;
bool _showing = false;

Future<(String, AppUpdate)?> _prefetch(WindowsUpdate windows) async {
  final current = await AppUpdates.currentVersion();
  final update = await AppUpdates.check(current, api: windows.api);
  if (update == null) return null;
  if (windows.supported) await windows.download(update);
  return (current, update);
}

Future<void> checkForUpdatesOnStartup(
  BuildContext context, {
  required bool Function() canRestart,
}) async {
  final windows = WindowsUpdate.instance;
  if (!AppUpdates.isSupported || _prompted) return;
  try {
    await WidgetsBinding.instance.endOfFrame;
    final result = await windows.startupResult;
    final available = result == null
        ? await (_startup ??= _prefetch(windows))
        : null;
    if (result == null && available == null) return;
    while (!_prompted) {
      if (!context.mounted) return;
      if (canRestart() && ModalRoute.of(context)?.isCurrent == true) {
        if (result != null) {
          _prompted = true;
          await showUpdateResult(context, result);
        } else {
          await _showAppUpdateDialog(
            context,
            available!,
            canRestart: canRestart,
          );
        }
        break;
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  } catch (error) {
    debugPrint('Automatic update check failed: $error');
  }
}

Future<void> showUpdateResult(BuildContext context, UpdateResult result) async {
  final version = (await AppUpdates.currentVersion()).split('+').first;
  if (!context.mounted || _showing) return;
  final (title, message) = switch (result) {
    UpdateResult.installed => ('更新成功', 'BeatPeck 已更新到 $version。'),
    UpdateResult.rolledBack => ('更新失败', '已恢复到 $version，可查看更新日志。'),
    UpdateResult.unconfirmed => ('更新尚未确认', '当前版本 $version，请查看更新日志。'),
  };
  _showing = true;
  try {
    await showRhythmDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => ShadDialog(
        title: Text(title),
        constraints: const BoxConstraints(maxWidth: 380),
        actions: [
          ShadButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('知道了'),
          ),
        ],
        child: Text(message),
      ),
    );
  } finally {
    _showing = false;
  }
}

Future<void> _showAppUpdateDialog(
  BuildContext context,
  (String, AppUpdate) available, {
  bool Function()? canRestart,
}) async {
  if (_showing) return;
  _prompted = true;
  _showing = true;
  try {
    await showRhythmDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AppUpdateDialog(available, canRestart: canRestart),
    );
  } finally {
    _showing = false;
  }
}

class _AppUpdateDialog extends StatefulWidget {
  final (String, AppUpdate) available;
  const _AppUpdateDialog(this.available, {required this.canRestart});
  final bool Function()? canRestart;

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  bool _opening = false;
  bool _openFailed = false;
  bool _installing = false;
  late String? _failure =
      widget.available.$2.sha256 != null && !WindowsUpdate.instance.supported
      ? Platform.isMacOS
            ? '请使用完整的 Mac 发行包。'
            : '当前目录缺少 Updater.exe，请使用完整发行包。'
      : null;

  Future<void> _restart(AppUpdate update) async {
    setState(() => _installing = true);
    try {
      await WindowsUpdate.instance.install(
        update,
        canRestart: () => mounted && (widget.canRestart?.call() ?? true),
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _installing = false;
          _failure = error is UpdateFailure
              ? error.message
              : '更新失败，请检查网络和目录权限后重试。';
        });
      }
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
    final (version, update) = widget.available;
    final url = update.downloadUrl;
    final automatic = update.sha256 != null;
    final status = url == null
        ? '发现新版 ${update.version}，当前平台的发行包尚未提供。'
        : '发现新版 ${update.version}。';

    return PopScope(
      canPop: !_installing,
      child: ShadDialog(
        title: const Text('发现新版本'),
        constraints: const BoxConstraints(maxWidth: 400),
        actions: [
          ShadButton.ghost(
            onPressed: _installing ? null : () => Navigator.pop(context),
            child: Text(automatic && _failure == null ? '稍后' : '关闭'),
          ),
          if (automatic && _failure == null)
            ShadButton(
              onPressed: _installing ? null : () => _restart(update),
              child: Text(_installing ? '正在准备…' : '重启更新'),
            ),
          if (url != null && !automatic)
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
            Text('当前版本 $version'),
            Text(status),
            if (automatic) ...[
              if (update.notes.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 100),
                  child: SingleChildScrollView(child: Text(update.notes)),
                ),
              if (_failure != null)
                Text(_failure!)
              else if (_installing) ...[
                const Text('正在准备更新，完成后将自动重新打开 BeatPeck。'),
                const LinearProgressIndicator(),
              ] else
                const Text('更新包已下载，重启后生效。'),
            ],
            if (url != null && !automatic)
              const Text('下载后，关闭 BeatPeck，打开 DMG 并将新版拖入「应用程序」。'),
            if (_openFailed) const Text('无法打开浏览器，请重试。'),
          ],
        ),
      ),
    );
  }
}
