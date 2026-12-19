import 'dart:io';

import 'audio_backend.dart';

enum RecordingFormat {
  wav('wav', 'WAV（未压缩）'),
  mp3('mp3', 'MP3（160 kbps）'),
  aac('m4a', 'AAC（128 kbps，.m4a）');

  const RecordingFormat(this.extension, this.label);
  final String extension, label;

  bool get compressed => this != wav;
  String get fileName => 'recording.$extension';
  String namedRecording(DateTime recordedAt) =>
      'BeatPeck-${recordedAt.toUtc().toIso8601String().substring(0, 23).replaceFirst('T', '_').replaceAll(RegExp(r'[:.]'), '-')}Z.$extension';
  RecordingFormat get cloudFormat => compressed ? this : aac;
  String get uniformTypeIdentifier => switch (this) {
    wav => 'com.microsoft.waveform-audio',
    mp3 => 'public.mp3',
    aac => 'public.mpeg-4-audio',
  };

  static RecordingFormat? fromName(Object? name) =>
      values.where((format) => format.name == name).firstOrNull;

  static RecordingFormat? fromPath(String path) => values
      .where((format) => path.toLowerCase().endsWith('.${format.extension}'))
      .firstOrNull;
}

typedef RecordingTranscoder =
    Future<File> Function(
      File source,
      File destination,
      RecordingFormat format,
    );

Future<File> transcodeRecording(
  File source,
  File destination,
  RecordingFormat format,
) async {
  final executable = _ffmpegExecutable();
  if (executable == null) {
    throw const AudioBackendException('找不到 FFmpeg，请安装后重试音频转换。');
  }
  final result = await Process.run(executable, [
    '-hide_banner',
    '-loglevel',
    'error',
    '-nostdin',
    '-y',
    '-protocol_whitelist',
    'file',
    '-format_whitelist',
    'wav,mp3,mov',
    '-i',
    source.absolute.path,
    '-map',
    '0:a:0',
    '-map_metadata',
    '-1',
    ...switch (format) {
      RecordingFormat.wav => ['-c:a', 'pcm_f32le', '-f', 'wav'],
      RecordingFormat.mp3 => [
        '-c:a',
        'libmp3lame',
        '-b:a',
        '160k',
        '-f',
        'mp3',
      ],
      RecordingFormat.aac => [
        '-c:a',
        'aac',
        '-b:a',
        '128k',
        // An exact multiple of common capture rates up to 192 kHz.
        '-movie_timescale',
        '14112000',
        '-movflags',
        '+faststart',
        '-f',
        'ipod',
      ],
    },
    destination.absolute.path,
  ]);
  if (result.exitCode != 0 ||
      !await destination.exists() ||
      await destination.length() == 0) {
    final details = (result.stderr as String).trim().split('\n').first;
    throw AudioBackendException(
      details.isEmpty ? '音频转换失败，未生成文件。' : '音频转换失败：$details',
    );
  }
  return destination;
}

String? _ffmpegExecutable() {
  final name = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
  final appDir = File(Platform.resolvedExecutable).parent;
  final candidates = [
    if (Platform.isWindows) '${appDir.path}/data/ffmpeg/$name',
    if (Platform.isMacOS) '${appDir.parent.path}/Helpers/$name',
    for (final directory in (Platform.environment['PATH'] ?? '').split(
      Platform.isWindows ? ';' : ':',
    ))
      if (Directory(directory).isAbsolute) '$directory/$name',
    if (Platform.isMacOS) ...[
      '/opt/homebrew/bin/ffmpeg',
      '/usr/local/bin/ffmpeg',
    ],
  ];
  return candidates.where((path) => File(path).existsSync()).firstOrNull;
}
