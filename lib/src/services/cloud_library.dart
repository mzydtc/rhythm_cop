import 'dart:math';

import 'account_client.dart';
import 'cloud_assets.dart';

class CloudLibrary {
  CloudLibrary(this.client, this.accountId, this.accessToken);

  final AccountClient client;
  final String accountId;
  final String? Function() accessToken;
  late final assets = CloudAssets(client, accessToken);

  String get _token =>
      accessToken() ??
      (throw const AccountApiException(401, 'SESSION_INVALID'));

  Future<LibrarySnapshot> read() async =>
      LibrarySnapshot(await client.library(_token));

  Future<void> change(void Function(LibrarySnapshot) edit) async {
    final snapshot = await read();
    edit(snapshot);
    try {
      await client.updateLibrary(_token, snapshot.json);
    } on AccountApiException catch (error) {
      if (error.code == 'LIBRARY_CHANGED') {
        throw StateError('练习库已在其他设备更新，请重新打开后重试。');
      }
      rethrow;
    }
  }

  static String newId(String prefix) {
    final random = Random.secure();
    return prefix +
        List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
  }
}

class LibrarySnapshot {
  LibrarySnapshot(this.json);
  final Json json;

  List<Json> get projects => (json['projects'] as List).cast<Json>();
  List<Json> get items => (json['items'] as List).cast<Json>();
  Map<String, dynamic> get documents =>
      (json.putIfAbsent('documents', () => <String, dynamic>{}) as Json);
}
