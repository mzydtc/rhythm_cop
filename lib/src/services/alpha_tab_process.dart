import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Runs a local alphaTab helper with the same limits for import and engraving.
final class AlphaTabProcess {
  const AlphaTabProcess({this.nodeExecutable, this.helper});

  final String? nodeExecutable;
  final File? helper;

  static const _maxScoreBytes = 32 * 1024 * 1024;
  static const _timeout = Duration(seconds: 30);

  Future<String> run(
    String scriptName,
    File score, {
    required String action,
    List<String> arguments = const [],
    int outputLimit = _maxScoreBytes,
    Duration timeout = _timeout,
  }) async {
    if (await score.length() > _maxScoreBytes) {
      throw const FormatException('谱例文件过大。');
    }
    final script = helper ?? _findHelper(scriptName);
    final bundled = File.fromUri(
      script.parent.uri.resolve(Platform.isWindows ? 'node.exe' : 'node'),
    );
    final executable =
        nodeExecutable ??
        Platform.environment['RHYTHM_COP_NODE'] ??
        (bundled.existsSync() ? bundled.path : 'node');
    final Process process;
    try {
      process = await Process.start(executable, [
        script.absolute.path,
        score.absolute.path,
        ...arguments,
      ]);
    } on ProcessException {
      throw FormatException('无法$action，请检查 Node.js。');
    }

    try {
      final results = await Future.wait<Object>([
        process.exitCode,
        _read(process.stdout, outputLimit),
        _read(process.stderr, 64 * 1024),
      ], eagerError: true).timeout(timeout);
      if (results[0] != 0) {
        final error = (results[2] as String).split('\n').first.trim();
        throw FormatException('无法$action${error.isEmpty ? '。' : '：$error'}');
      }
      return results[1] as String;
    } on TimeoutException {
      process.kill();
      throw FormatException('$action超时。');
    } catch (_) {
      process.kill();
      rethrow;
    }
  }

  static File _findHelper(String scriptName) {
    final app = File(Platform.resolvedExecutable).parent;
    final packaged = File.fromUri(app.uri.resolve('score_import/$scriptName'));
    if (packaged.existsSync()) return packaged;
    final local = File.fromUri(
      Directory.current.uri.resolve('tools/score_import/$scriptName'),
    );
    if (local.existsSync()) return local;
    throw const FormatException('找不到谱例工具，请检查应用安装。');
  }

  static Future<String> _read(Stream<List<int>> stream, int limit) async {
    final output = BytesBuilder(copy: false);
    await for (final bytes in stream) {
      if (bytes.length > limit - output.length) {
        throw const FormatException('谱例工具输出过大。');
      }
      output.add(bytes);
    }
    return utf8.decode(output.takeBytes());
  }
}
