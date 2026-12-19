import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqlite3/sqlite3.dart';

String newLocalId() {
  final random = Random.secure();
  final suffix = List.generate(
    8,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  return '${DateTime.now().microsecondsSinceEpoch}-$suffix';
}

/// Local data shared by the settings and the account-scoped caches.
final class LocalData {
  LocalData._(this._database) {
    _database.execute('''
      CREATE TABLE IF NOT EXISTS entries (
        bucket TEXT NOT NULL,
        name TEXT NOT NULL,
        bytes BLOB NOT NULL,
        PRIMARY KEY (bucket, name)
      ) WITHOUT ROWID
    ''');
  }

  factory LocalData.memory() => LocalData._(sqlite3.openInMemory());

  /// Opens a database with a 256-bit key retrieved from the system key store.
  /// A missing key for an existing database is an error.
  static Future<LocalData> openDesktop({Directory? directory}) async {
    const keyStore = FlutterSecureStorage(
      // The login keychain also works with locally signed desktop builds.
      mOptions: MacOsOptions(
        usesDataProtectionKeychain: false,
        synchronizable: false,
      ),
    );
    const keyName = 'beatpeck.local-database.v1';
    final base = directory ?? desktopDirectory();
    final dataDirectory = await Directory(
      '${base.path}/data',
    ).create(recursive: true);
    final database = File('${dataDirectory.path}/local.sqlite3');
    final lock = await File(
      '${dataDirectory.path}/initialize.lock',
    ).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      var key = await keyStore.read(key: keyName);
      if (key == null) {
        if (await database.exists()) {
          throw const FileSystemException('找不到本地数据库密钥。');
        }
        final random = Random.secure();
        key = List.generate(
          32,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        await keyStore.write(key: keyName, value: key);
        if (await keyStore.read(key: keyName) != key) {
          throw const FileSystemException('无法将数据库密钥保存到系统安全存储。');
        }
      }
      return LocalData.openEncrypted(database, key);
    } finally {
      await lock.close();
    }
  }

  static LocalData openEncrypted(File file, String hexKey) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hexKey)) {
      throw const FormatException('本地数据库密钥格式无效。');
    }
    final database = sqlite3.open(file.path);
    try {
      if (database.select('PRAGMA cipher_version').isEmpty) {
        throw const FileSystemException('当前构建缺少 SQLCipher。');
      }
      // SQLCipher accepts a raw 256-bit key in this form.
      database.execute('PRAGMA key = "x\'$hexKey\'"');
      database.execute('PRAGMA temp_store = MEMORY');
      database.execute('PRAGMA busy_timeout = 5000');
      database.select('SELECT name FROM sqlite_schema LIMIT 1');
      database.execute('PRAGMA journal_mode = DELETE');
      database.execute('PRAGMA secure_delete = ON');
      return LocalData._(database);
    } catch (_) {
      database.close();
      // SQLite errors can include the SQL statement that was being executed.
      throw const FileSystemException('无法打开加密的本地数据库。');
    }
  }

  static Directory desktopDirectory() {
    final appData = Platform.environment['APPDATA'];
    if (Platform.isWindows && appData != null) {
      return Directory('$appData/BeatPeck');
    }
    final home = Platform.environment['HOME'];
    if (Platform.isMacOS && home != null) {
      final direct = Directory('$home/Library/Application Support/BeatPeck');
      // Reuse the old database and recordings together, without moving user data.
      final previous = Directory(
        '$home/Library/Containers/com.example.beatpeck/Data/Library/Application Support/BeatPeck',
      );
      if (!File('${direct.path}/data/local.sqlite3').existsSync() &&
          File('${previous.path}/data/local.sqlite3').existsSync()) {
        return previous;
      }
      return direct;
    }
    throw const FileSystemException('无法定位系统应用数据目录。');
  }

  static String accountBucket(String accountId) =>
      'accounts/${Uri.encodeComponent(accountId)}';

  static Directory audioDirectory(Directory base, String accountId) =>
      Directory('${base.path}/audio/${sha256.convert(utf8.encode(accountId))}');

  final Database _database;

  LocalDataBucket bucket(String name) => LocalDataBucket._(this, name);

  T transaction<T>(T Function() operation) {
    _database.execute('BEGIN IMMEDIATE');
    try {
      final result = operation();
      _database.execute('COMMIT');
      return result;
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  void close() => _database.close();
}

final class LocalDataBucket {
  const LocalDataBucket._(this._data, this._name);

  final LocalData _data;
  final String _name;
  Database get _db => _data._database;

  bool contains(String name) => _db.select(
    'SELECT 1 FROM entries WHERE bucket = ? AND name = ?',
    [_name, name],
  ).isNotEmpty;

  Uint8List? read(String name) =>
      _db.select('SELECT bytes FROM entries WHERE bucket = ? AND name = ?', [
            _name,
            name,
          ]).firstOrNull?['bytes']
          as Uint8List?;

  String? text(String name) {
    final bytes = read(name);
    return bytes == null ? null : utf8.decode(bytes);
  }

  void write(String name, List<int> bytes) {
    _db.execute(
      'INSERT OR REPLACE INTO entries (bucket, name, bytes) VALUES (?, ?, ?)',
      [_name, name, bytes is Uint8List ? bytes : Uint8List.fromList(bytes)],
    );
  }

  void writeText(String name, String text) => write(name, utf8.encode(text));

  Iterable<String> names([String prefix = '']) => _db
      .select(
        'SELECT name FROM entries WHERE bucket = ? AND substr(name, 1, ?) = ? ORDER BY name',
        [_name, prefix.length, prefix],
      )
      .map((row) => row['name'] as String);

  Map<String, Uint8List> readAll(String prefix) => {
    for (final row in _db.select(
      'SELECT name, bytes FROM entries WHERE bucket = ? AND substr(name, 1, ?) = ?',
      [_name, prefix.length, prefix],
    ))
      (row['name'] as String).substring(prefix.length):
          row['bytes'] as Uint8List,
  };

  void delete(String name) => _db.execute(
    'DELETE FROM entries WHERE bucket = ? AND name = ?',
    [_name, name],
  );

  void update(Map<String, List<int>> files, {List<String> delete = const []}) {
    _data.transaction(() {
      for (final entry in files.entries) {
        write(entry.key, entry.value);
      }
      for (final name in delete) {
        this.delete(name);
      }
    });
  }

  void replace(String prefix, Map<String, List<int>> files) {
    _data.transaction(() {
      _db.execute(
        'DELETE FROM entries WHERE bucket = ? AND substr(name, 1, ?) = ?',
        [_name, prefix.length, prefix],
      );
      for (final entry in files.entries) {
        write('$prefix${entry.key}', entry.value);
      }
    });
  }
}
