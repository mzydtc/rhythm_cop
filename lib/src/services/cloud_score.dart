import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../models/rhythm_score.dart';
import 'account_client.dart';
import 'score_loader.dart';

class CloudScore {
  CloudScore(this.client, this.accessToken);

  static const useCloudRendering = bool.fromEnvironment(
    'BEATPECK_CLOUD_SCORE_RENDER',
  );
  static const maxInputBytes = 8 * 1024 * 1024;

  final AccountClient client;
  final String? Function() accessToken;
  final _documents = <String, Future<RhythmScoreDocument>>{};

  Future<RhythmScoreDocument> load(File file) async {
    final format = scoreFileExtension(file.path);
    if (!notationScoreExtensions.contains(format)) {
      throw const AccountApiException(400, 'UNSUPPORTED_SCORE');
    }
    if (await file.length() > maxInputBytes) {
      throw const AccountApiException(413, 'SCORE_TOO_LARGE');
    }
    final bytes = await file.readAsBytes();
    if (bytes.length > maxInputBytes) {
      throw const AccountApiException(413, 'SCORE_TOO_LARGE');
    }
    final key = '$format:${sha256.convert(bytes)}';
    final token =
        accessToken() ??
        (throw const AccountApiException(401, 'SESSION_INVALID'));
    final existing = _documents[key];
    if (existing != null) return existing;
    final pending = _load(token, format, bytes);
    if (_documents.length >= 4) _documents.remove(_documents.keys.first);
    _documents[key] = pending;
    try {
      return await pending;
    } catch (_) {
      if (identical(_documents[key], pending)) _documents.remove(key);
      rethrow;
    }
  }

  Future<Uint8List> render(
    String format,
    List<int> bytes, {
    required int trackIndex,
    required ScoreNotation notation,
    required String mode,
  }) async {
    if (!notationScoreExtensions.contains(format)) {
      throw const AccountApiException(400, 'UNSUPPORTED_SCORE');
    }
    if (bytes.length > maxInputBytes) {
      throw const AccountApiException(413, 'SCORE_TOO_LARGE');
    }
    final token =
        accessToken() ??
        (throw const AccountApiException(401, 'SESSION_INVALID'));
    return client.renderScore(
      token,
      format,
      trackIndex,
      notation.name,
      mode,
      bytes,
    );
  }

  Future<RhythmScoreDocument> _load(
    String token,
    String format,
    List<int> bytes,
  ) async {
    final response = await client.parseScore(token, format, bytes);
    return RhythmScoreDocument(
      musicXml: '',
      title: response['title'] as String?,
      tracks: [
        for (final track in (response['tracks'] as List).cast<Json>())
          RhythmScoreTrack(
            id: track['id'] as String,
            name: track['name'] as String,
            notationTrackIndex: track['notationTrackIndex'] as int,
            score: RhythmScore.fromJson(track['score'] as Json),
          ),
      ],
    );
  }
}
