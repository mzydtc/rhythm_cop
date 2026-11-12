import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'account_client.dart';

class CloudAsset {
  CloudAsset(Json json)
    : id = json['id'] as String,
      digest = json['digest'] as String,
      size = json['size'] as int,
      summary = json['summary'] as String?;

  final String id, digest;
  final int size;
  final String? summary;
}

class CloudAssets {
  CloudAssets(this.client, this.accessToken);

  static const maxBytes = 32 * 1024 * 1024;
  final AccountClient client;
  final String? Function() accessToken;

  String get _token =>
      accessToken() ??
      (throw const AccountApiException(401, 'SESSION_INVALID'));

  Future<List<CloudAsset>> list(String kind, String scope) async {
    final assets = <CloudAsset>[];
    String? after;
    do {
      final page = await client.listAssets(_token, kind, scope, after);
      assets.addAll((page['entries'] as List).cast<Json>().map(CloudAsset.new));
      after = page['next'] as String?;
    } while (after != null);
    return assets;
  }

  Future<CloudAsset> upload(
    String kind,
    String scope,
    String id,
    List<int> bytes, {
    String? base,
    String? summary,
  }) async {
    if (bytes.length > maxBytes) {
      throw const AccountApiException(413, 'ASSET_TOO_LARGE');
    }
    return CloudAsset(
      await client.uploadAsset(
        _token,
        kind,
        scope,
        id,
        bytes,
        base: base,
        summary: summary,
      ),
    );
  }

  Future<Uint8List> download(
    String kind,
    String scope,
    CloudAsset asset,
  ) async {
    final bytes = await client.downloadAsset(_token, kind, scope, asset.id);
    if (bytes.length != asset.size ||
        sha256.convert(bytes).toString() != asset.digest) {
      throw const FormatException('云端文件已变化或下载不完整，请刷新重试。');
    }
    return bytes;
  }

  static Future<List<int>> pack(Directory directory) async {
    final archive = Archive();
    final root = directory.absolute.uri;
    var total = 0;
    final files =
        (await directory.list(recursive: true, followLinks: false).toList())
            .whereType<File>()
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final path = file.absolute.uri.pathSegments
          .skip(root.pathSegments.length - 1)
          .join('/');
      if (path.split('/').any((part) => part.startsWith('.')) ||
          path == 'view.json') {
        continue;
      }
      total += await file.length();
      if (total > maxBytes || archive.length >= 1000) {
        throw const AccountApiException(413, 'ASSET_TOO_LARGE');
      }
      final data = await file.readAsBytes();
      archive.addFile(
        ArchiveFile(path, data.length, data)
          ..lastModTime = 0
          ..compress = false,
      );
    }
    return ZipEncoder().encode(archive)!;
  }

  static Future<void> unpack(List<int> bytes, Directory directory) async {
    final headers = ZipDirectory.read(InputStream(bytes)).fileHeaders;
    if (headers.length > 1000 ||
        headers.any(
          (header) =>
              header.file?.compressionMethod != ZipFile.zipCompressionStore ||
              ((header.externalFileAttributes ?? 0) >> 16) & 0xf000 == 0xa000,
        )) {
      throw const FormatException('云端文件包格式无效。');
    }
    final archive = ZipDecoder().decodeBytes(bytes);
    final seen = <String>{};
    var total = 0;
    if (archive.length > 1000) throw const FormatException('云端文件包包含过多文件。');
    for (final entry in archive) {
      final parts = entry.name.split('/');
      total += entry.size;
      if (!entry.isFile ||
          entry.isSymbolicLink ||
          entry.size < 0 ||
          total > maxBytes ||
          parts.length > 12 ||
          parts.any(
            (part) =>
                part.isEmpty ||
                part.startsWith('.') ||
                part.endsWith('.') ||
                part.endsWith(' ') ||
                RegExp(r'[\\<>:"|?*\x00-\x1f]').hasMatch(part) ||
                RegExp(
                  r'^(con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³])$',
                  caseSensitive: false,
                ).hasMatch(part.split('.').first.trimRight()),
          ) ||
          !seen.add(entry.name.toLowerCase())) {
        throw const FormatException('云端文件包路径或大小无效。');
      }
      final content = entry.content as List<int>;
      if (content.length != entry.size) {
        throw const FormatException('云端文件包不完整。');
      }
      final file = File('${directory.path}/${entry.name}');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(content, flush: true);
    }
  }
}
