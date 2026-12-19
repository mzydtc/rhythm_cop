import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:pub_semver/pub_semver.dart';

import 'account_client.dart';

class AppUpdate {
  const AppUpdate(
    this.version,
    this.downloadUrl, {
    this.sha256,
    this.size,
    this.notes = '',
  });

  final String version;
  final Uri? downloadUrl;
  final String? sha256;
  final int? size;
  final String notes;
}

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

  static Future<AppUpdate?> check(
    String currentVersion, {
    Abi? abi,
    AccountClient api = const AccountClient(),
  }) async {
    final current = Version.parse(currentVersion);
    final platform = switch (abi ?? Abi.current()) {
      Abi.windowsX64 => 'windows-x64',
      Abi.windowsArm64 => 'windows-arm64',
      _ => null,
    };
    final client = http.Client();
    try {
      if (platform != null) {
        return await _windowsRelease(
          client,
          api,
          platform,
          current,
        ).timeout(const Duration(seconds: 10));
      }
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
      return AppUpdate(
        latest.toString(),
        hasPackage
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

  static Future<AppUpdate?> _windowsRelease(
    http.Client client,
    AccountClient api,
    String platform,
    Version current,
  ) async {
    final path = '/v1/releases/$platform';
    final request = http.Request('GET', api.endpoint('$path/latest'))
      ..followRedirects = false;
    final response = await client.send(request);
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw http.ClientException('Release lookup HTTP ${response.statusCode}');
    }
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > 16384) {
        throw const FormatException('Release metadata too large');
      }
      bytes.addAll(chunk);
    }
    final release = jsonDecode(utf8.decode(bytes));
    if (release is! Json ||
        release['platform'] != platform ||
        release['published'] != true ||
        release['version'] is! String) {
      throw const FormatException('Invalid release');
    }
    final version = release['version'] as String;
    if (!RegExp(r'^\d{1,9}\.\d{1,9}\.\d{1,9}$').hasMatch(version)) {
      throw const FormatException('Invalid release version');
    }
    final latest = Version.parse(version);
    if (latest.toString() != version) {
      throw const FormatException('Invalid version');
    }
    if (latest <= Version.parse(current.toString().split('+').first)) {
      return null;
    }
    final size = release['size'];
    final hash = release['sha256'];
    final download = '$path/$version/download';
    if (size is! int ||
        size <= 0 ||
        size > 512 * 1024 * 1024 ||
        hash is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
        release['downloadPath'] != download) {
      throw const FormatException('Invalid release package');
    }
    return AppUpdate(
      version,
      api.endpoint(download),
      size: size,
      sha256: hash,
      notes: release['notes'] as String? ?? '',
    );
  }

  static Future<bool> openDownload(Uri url) async =>
      await _channel.invokeMethod<bool>('openDownload', url.toString()) ??
      false;
}
