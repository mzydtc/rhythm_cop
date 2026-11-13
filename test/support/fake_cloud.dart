import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:beatpeck/src/services/local_data.dart';
import 'package:beatpeck/src/services/account_client.dart';
import 'package:beatpeck/src/services/cloud_library.dart';
import 'package:beatpeck/src/services/cloud_score.dart';
import 'package:beatpeck/src/services/practice_log.dart';
import 'package:beatpeck/src/services/musicxml_score_loader.dart';
import 'package:beatpeck/src/services/guitar_pro_score_loader.dart';
import 'package:beatpeck/src/services/score_loader.dart';

final _accounts = <String, FakeCloudApi>{};
CloudLibrary fakeCloud([String? key]) => CloudLibrary(
  key == null ? FakeCloudApi() : _accounts.putIfAbsent(key, FakeCloudApi.new),
  'test-account',
  () => 'test-token',
);
final _stores = <String, LocalData>{};
PracticeLog cloudLog(Directory root) => PracticeLog(
  root,
  cloudLibrary: fakeCloud(root.absolute.path),
  storage: _stores.putIfAbsent(root.absolute.path, LocalData.memory),
);
CloudScore fakeScore() => CloudScore(FakeCloudApi(), () => 'test-token');

/// In-memory server substitute. Production always uses the authenticated API.
class FakeCloudApi extends AccountClient {
  Json snapshot = {
    'revision': 0,
    'projects': <Json>[],
    'items': <Json>[],
    'documents': <String, dynamic>{},
  };
  final _assets = <String, ({Json metadata, Uint8List bytes})>{};
  bool offline = false;
  void _check() {
    if (offline) throw const SocketException('offline');
  }

  Json _copy(Json value) => jsonDecode(jsonEncode(value)) as Json;
  @override
  Future<Json> library(String token) async {
    _check();
    return _copy(snapshot);
  }

  @override
  Future<Json> updateLibrary(String token, Json value) async {
    _check();
    snapshot = _copy(value);
    return _copy(snapshot);
  }

  @override
  Future<Json> listAssets(
    String token,
    String kind,
    String scope,
    String? after,
  ) async {
    _check();
    return {
      'entries': [
        for (final e in _assets.entries)
          if (e.key.startsWith('$kind/$scope/')) _copy(e.value.metadata),
      ],
      'next': null,
    };
  }

  @override
  Future<Json> uploadAsset(
    String token,
    String kind,
    String scope,
    String id,
    List<int> bytes, {
    String? base,
    String? summary,
  }) async {
    _check();
    final metadata = <String, dynamic>{
      'id': id,
      'digest': sha256.convert(bytes).toString(),
      'size': bytes.length,
      'summary': summary,
    };
    _assets['$kind/$scope/$id'] = (
      metadata: metadata,
      bytes: Uint8List.fromList(bytes),
    );
    return _copy(metadata);
  }

  @override
  Future<Uint8List> downloadAsset(
    String token,
    String kind,
    String scope,
    String id,
  ) async {
    _check();
    return Uint8List.fromList(_assets['$kind/$scope/$id']!.bytes);
  }

  @override
  Future<Json> parseScore(String token, String format, List<int> bytes) async {
    _check();
    final directory = await Directory.systemTemp.createTemp('fake-score-api-');
    try {
      final file = await File(
        '${directory.path}/score.$format',
      ).writeAsBytes(bytes);
      final document = await RhythmScoreLoaders(const [
        MusicXmlScoreLoader(),
        GuitarProScoreLoader(),
      ], compile: const MusicXmlScoreCompiler().parse).load(file);
      return {
        'title': document.title,
        'tracks': [
          for (final (index, track) in document.tracks.indexed)
            {
              'id': track.id,
              'name': track.name,
              'notationTrackIndex': track.notationTrackIndex ?? index,
              'score': track.score.toJson(),
            },
        ],
      };
    } finally {
      await directory.delete(recursive: true);
    }
  }
}
