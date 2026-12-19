import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'account_client.dart';
import 'app_updates.dart';

class UpdateFailure implements Exception {
  const UpdateFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

enum UpdateResult { installed, rolledBack, unconfirmed }

class WindowsUpdate {
  WindowsUpdate(this.api, this.directory);

  final AccountClient api;
  final Directory directory;
  static final instance = WindowsUpdate(
    const AccountClient(),
    Platform.isMacOS
        ? Directory(
            '${Platform.environment['HOME']}/Library/Caches/BeatPeck/Updates',
          )
        : File(Platform.resolvedExecutable).parent,
  );

  File get _helper => Platform.isMacOS
      ? File(
          '${File(Platform.resolvedExecutable).parent.parent.path}/Helpers/BeatPeckUpdater',
        )
      : File('${directory.path}/Updater.exe');
  File get _package => File(
    '${directory.path}/.beatpeck-update.${Platform.isMacOS ? 'dmg' : 'zip'}',
  );
  bool get supported =>
      (Platform.isWindows || Platform.isMacOS) && _helper.existsSync();
  late final Future<UpdateResult?> startupResult = _acknowledgeStartup();
  final progress = ValueNotifier<double>(0);
  Future<File>? _downloading;
  String? _downloadingHash;
  bool _installing = false;

  // The updater only commits after the replacement app renders its first frame.
  Future<UpdateResult?> _acknowledgeStartup() async {
    final name = Platform.environment['BEATPECK_UPDATE_JOB'];
    if (name == null ||
        !RegExp(r'^\.beatpeck-update-[A-Za-z0-9]+$').hasMatch(name)) {
      return null;
    }
    final job = Directory('${directory.path}/$name');
    try {
      if (!await File('${job.path}/ready').exists()) return null;
      final rolledBack = Platform.environment['BEATPECK_ROLLBACK'] == '1';
      await File('${job.path}/started').writeAsString('$pid', flush: true);
      final finished = File('${job.path}/finished');
      for (var attempt = 0; attempt < 360; attempt++) {
        if (await finished.exists()) {
          unawaited(_cleanupHelper(job));
          return rolledBack ? UpdateResult.rolledBack : UpdateResult.installed;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } on FileSystemException catch (error) {
      debugPrint('Update acknowledgement failed: $error');
    }
    return UpdateResult.unconfirmed;
  }

  Future<void> _cleanupHelper(Directory job) async {
    // Windows releases the executable only after the updater process exits.
    for (var attempt = 0; attempt < 120; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      try {
        if (!await File('${job.path}/finished').exists()) continue;
        final helper = File('${job.path}/Updater.exe');
        if (await helper.exists()) await helper.delete();
        for (final name in ['error', 'cancel', 'finished']) {
          final file = File('${job.path}/$name');
          if (await file.exists()) await file.delete();
        }
        await job.delete();
        return;
      } on FileSystemException {
        if (!await job.exists()) return;
      }
    }
  }

  Future<File> download(AppUpdate update) {
    if (_downloading != null) {
      if (_downloadingHash == update.sha256) return _downloading!;
      throw const UpdateFailure('另一个版本正在下载，请稍后重试。');
    }
    _downloadingHash = update.sha256;
    final task = _download(update).whenComplete(() => _downloading = null);
    _downloading = task;
    return task;
  }

  Future<File> _download(AppUpdate update) async {
    if (Platform.isMacOS) await directory.create(recursive: true);
    progress.value = 0;
    final size = update.size!;
    final cache = _package;
    if (await cache.exists() &&
        await cache.length() == size &&
        (await sha256.bind(cache.openRead()).first).toString() ==
            update.sha256) {
      progress.value = 1;
      return cache;
    }
    final client = http.Client();
    final partial = File('${cache.path}.$pid.part');
    try {
      final request = http.Request('GET', update.downloadUrl!)
        ..followRedirects = false;
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200 ||
          (response.contentLength != null && response.contentLength != size)) {
        throw const UpdateFailure('下载失败，请重新检查更新。');
      }
      var received = 0;
      final output = await partial.open(mode: FileMode.write);
      try {
        await for (final bytes in response.stream.timeout(
          const Duration(seconds: 30),
        )) {
          received += bytes.length;
          if (received > size) throw const UpdateFailure('更新包大小异常。');
          await output.writeFrom(bytes);
          progress.value = received / size;
        }
      } finally {
        await output.close();
      }
      if (received != size ||
          (await sha256.bind(partial.openRead()).first).toString() !=
              update.sha256) {
        throw const UpdateFailure('更新包校验失败，请重新下载。');
      }
      return await partial.rename(cache.path);
    } finally {
      client.close();
      if (await partial.exists()) await partial.delete();
    }
  }

  Future<void> install(
    AppUpdate update, {
    required bool Function() canRestart,
  }) async {
    if (_installing) throw const UpdateFailure('已在准备更新。');
    if (Platform.isMacOS && !supported) {
      throw const UpdateFailure('请安装完整的 Mac 发行包。');
    }
    if (!supported) throw const UpdateFailure('当前目录缺少 Updater.exe，请使用完整发行包。');
    _installing = true;
    Directory? job;
    var launched = false;
    var exiting = false;
    try {
      await download(update);
      job = await directory.createTemp('.beatpeck-update-');
      final helper = Platform.isMacOS
          ? _helper
          : await _helper.copy('${job.path}/Updater.exe');
      await Process.start(
        helper.path,
        [
          '$pid',
          update.version,
          update.sha256!,
          if (Platform.isMacOS) _package.path,
        ],
        workingDirectory: job.path,
        mode: ProcessStartMode.detached,
      );
      launched = true;
      final ready = File('${job.path}/ready');
      final failed = File('${job.path}/error');
      final timer = Stopwatch()..start();
      while (!await ready.exists()) {
        if (await failed.exists()) {
          final reason = await failed.readAsString();
          throw UpdateFailure(switch (reason) {
            'signature' => '更新包签名无效，请确认发布者和打包密钥。',
            'package' => '程序包不完整，或版本、架构与当前发布不符。',
            'location' => '请先将 BeatPeck 拖入可写的应用程序目录，再检查更新。',
            'busy' => '另一个更新器正在运行，请稍后重试。',
            _ => '准备更新失败，请检查目录权限和磁盘空间。',
          });
        }
        if (timer.elapsed > const Duration(minutes: 3)) {
          throw const UpdateFailure('准备更新超时，请重试。');
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      final latest = await AppUpdates.check(
        await AppUpdates.currentVersion(),
        api: api,
      );
      if (latest?.version != update.version ||
          latest?.sha256 != update.sha256) {
        throw const UpdateFailure('发布版本已变更，请重新检查更新。');
      }
      if (!canRestart()) throw const UpdateFailure('请先结束当前录音、播放或其他操作。');
      await requestRestart(job);
      exiting = true;
    } finally {
      _installing = false;
      if (!exiting && job != null) {
        if (launched) {
          await File('${job.path}/cancel').create();
          unawaited(_cleanupHelper(job));
        } else {
          await job.delete(recursive: true);
        }
      }
    }
  }

  @visibleForTesting
  static Future<void> requestRestart(Directory job) async {
    // Windows immediately replies "cancel" to a cancelable exit and asks
    // observers asynchronously. Complete the recording/save prompts first.
    final binding = ServicesBinding.instance;
    if (await binding.handleRequestAppExit() != AppExitResponse.exit) {
      throw const UpdateFailure('已取消重启。');
    }
    if (!await File('${job.path}/ready').exists()) {
      throw const UpdateFailure('更新器已退出，请重试。');
    }
    await File('${job.path}/apply').create();
    if (await binding.exitApplication(AppExitType.required) !=
        AppExitResponse.exit) {
      throw const UpdateFailure('无法重启，请重试。');
    }
  }
}
