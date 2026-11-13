import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:pub_semver/pub_semver.dart';

typedef AppUpdate = ({String version, Uri? downloadUrl});

abstract final class AppUpdates {
  static const _channel = MethodChannel('beatpeck/app_updates');
  static const _repository = 'mzydtc/rhythm_cop';

  static bool get isSupported => Platform.isWindows || Platform.isMacOS;

  static Future<String> currentVersion() async {
    final version = await _channel.invokeMethod<String>('currentVersion');
    if (version == null || version.isEmpty) {
      throw StateError('Missing desktop build version');
    }
    return version;
  }

  static Future<AppUpdate?> check(String currentVersion, {Abi? abi}) async {
    final current = Version.parse(currentVersion);
    final client = http.Client();
    try {
      final response = await client
          .get(
            Uri.https('api.github.com', '/repos/$_repository/releases/latest'),
            headers: {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'BeatPeck/$currentVersion',
            },
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == HttpStatus.notFound) return null;
      if (response.statusCode != HttpStatus.ok) {
        throw http.ClientException(
          'Release lookup HTTP ${response.statusCode}',
        );
      }

      final release = jsonDecode(utf8.decode(response.bodyBytes));
      if (release is! Map<String, dynamic> || release['tag_name'] is! String) {
        throw const FormatException('Missing release tag');
      }
      if (release['draft'] == true || release['prerelease'] == true) {
        return null;
      }

      final tag = release['tag_name'] as String;
      final latest = Version.parse(
        tag.startsWith('v') ? tag.substring(1) : tag,
      );
      if (latest.isPreRelease) return null;
      // A tag without a build number identifies the whole release version.
      final installed = latest.build.isEmpty && current.build.isNotEmpty
          ? Version.parse(currentVersion.split('+').first)
          : current;
      if (latest.compareTo(installed) <= 0) return null;

      final assetName = switch (abi ?? Abi.current()) {
        Abi.windowsX64 => 'BeatPeck-Windows-x64.zip',
        Abi.windowsArm64 => 'BeatPeck-Windows-arm64.zip',
        Abi.macosArm64 || Abi.macosX64 => 'BeatPeck-macOS-Universal.dmg',
        _ => null,
      };
      final assets = release['assets'];
      final hasPackage =
          assetName != null &&
          assets is List &&
          assets.whereType<Map<String, dynamic>>().any(
            (asset) =>
                asset['name'] == assetName && asset['state'] == 'uploaded',
          );
      return (
        version: latest.toString(),
        downloadUrl: hasPackage
            ? Uri.https(
                'github.com',
                '/$_repository/releases/download/$tag/$assetName',
              )
            : null,
      );
    } finally {
      client.close();
    }
  }

  static Future<bool> openDownload(Uri url) async =>
      await _channel.invokeMethod<bool>('openDownload', url.toString()) ??
      false;
}
