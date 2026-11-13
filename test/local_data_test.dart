import 'dart:convert';
import 'dart:io';

import 'package:beatpeck/src/services/local_data.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('stores local data in SQLCipher and requires the saved key', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp(
      'beatpeck-storage-test-',
    );
    addTearDown(() => root.delete(recursive: true));
    final base = Directory('${root.path}/BeatPeck');
    const accountId = 'private-account-id';
    const secret = 'private-practice-content-4e25c';
    final storage = await LocalData.openDesktop(directory: base);
    const key = 'take-123/summary.json';
    final bucket = '${LocalData.accountBucket(accountId)}/history';
    final preferences = jsonEncode({'vst3Path': secret});
    final summary = jsonEncode({'practiceLabel': secret});
    try {
      storage.bucket('settings').writeText('preferences', preferences);
      storage.bucket(bucket).writeText(key, summary);
    } finally {
      storage.close();
    }

    final database = File('${base.path}/data/local.sqlite3');
    final bytes = latin1.decode(await database.readAsBytes());
    expect(bytes, isNot(startsWith('SQLite format 3')));
    expect(bytes, isNot(contains(secret)));
    expect(bytes, isNot(contains(accountId)));
    final unkeyed = sqlite3.open(database.path);
    try {
      expect(
        () => unkeyed.select('SELECT * FROM entries'),
        throwsA(isA<SqliteException>()),
      );
    } finally {
      unkeyed.close();
    }
    expect(
      () => LocalData.openEncrypted(database, '1' * 64),
      throwsA(isA<FileSystemException>()),
    );
    final reopened = await LocalData.openDesktop(directory: base);
    try {
      expect(reopened.bucket('settings').text('preferences'), preferences);
      expect(reopened.bucket(bucket).text(key), summary);
    } finally {
      reopened.close();
    }
  });
}
