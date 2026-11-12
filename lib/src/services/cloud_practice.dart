import 'dart:math';

import 'account_client.dart';
import 'practice_log.dart';

class CloudPractice {
  CloudPractice(this.client, this.accessToken);

  final AccountClient client;
  final String? Function() accessToken;
  final Map<String, Json> _pending = {};
  int get pendingCount => _pending.length;

  String get _token =>
      accessToken() ??
      (throw const AccountApiException(401, 'SESSION_INVALID'));

  Future<void> record(String label, PracticeSession session) async {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = bytes[6] & 15 | 64;
    bytes[8] = bytes[8] & 63 | 128;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    final id =
        '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
    final hits = session.timing?.total ?? 0;
    final onTime = session.timing?.onTime ?? 0;
    _pending[id] = {
      'id': id,
      'endedAt': session.endedAt.millisecondsSinceEpoch ~/ 1000,
      'durationMs': max(1, session.durationMs.round()),
      'label': label.length > 160 ? label.substring(0, 160) : label,
      'hits': hits,
      'onTime': onTime,
    };
    await _send(id, _pending[id]!);
  }

  Future<void> _send(String id, Json practice) async {
    await client.savePractice(_token, practice);
    _pending.remove(id);
  }

  Future<Json> history({int? before, String? beforeId}) async {
    if (before == null) {
      for (final entry in _pending.entries.toList()) {
        try {
          await _send(entry.key, entry.value);
        } catch (_) {
          break;
        }
      }
    }
    return client.practiceHistory(_token, before: before, beforeId: beforeId);
  }

  Future<Json> statistics() => client.practiceStatistics(_token);
}
