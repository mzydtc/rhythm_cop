import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

typedef Json = Map<String, dynamic>;

enum RegistrationChannel {
  email('EMAIL', '邮箱'),
  sms('SMS', '手机号');

  const RegistrationChannel(this.value, this.label);
  final String value, label;
}

enum WorkspaceFeature {
  history('history.sync'),
  statistics('statistics.advanced'),
  score('score.parse');

  const WorkspaceFeature(this.key);
  final String key;
}

class AccountApiException implements Exception {
  const AccountApiException(this.status, this.code);
  final int status;
  final String? code;

  @override
  String toString() => 'HTTP $status${code == null ? '' : ' ($code)'}';
}

class WorkspaceAccess {
  WorkspaceAccess.fromJson(Json json)
    : accountId = json['accountId'] as String,
      active = json['accountStatus'] == 'ACTIVE',
      renewAfter = _duration(json['renewAfterSeconds']),
      validFor = _duration(json['workspaceValidForSeconds']),
      _capabilities = json['capabilities'] as Json;

  final String accountId;
  final bool active;
  final Duration renewAfter, validFor;
  final Json _capabilities;

  bool allows(WorkspaceFeature feature) {
    final capability = _capabilities[feature.key];
    if (!active || capability is! Json || capability['enabled'] != true) {
      return false;
    }
    final expiresAt = capability['expiresAt'];
    final remaining = capability['remainingToday'];
    final canReadCloud =
        feature == WorkspaceFeature.history ||
        feature == WorkspaceFeature.statistics;
    return expiresAt is int &&
        (expiresAt == 0 ||
            expiresAt * 1000 > DateTime.now().millisecondsSinceEpoch) &&
        (canReadCloud ||
            remaining == null ||
            remaining is int && remaining > 0);
  }

  static Duration _duration(Object? value) {
    if (value is! int || value <= 0) {
      throw const FormatException('Invalid session duration');
    }
    return Duration(seconds: value);
  }
}

class AccountTokens {
  AccountTokens.fromJson(Json json)
    : access = json['accessToken'] as String,
      refresh = json['refreshToken'] as String,
      expiresIn = WorkspaceAccess._duration(json['accessExpiresIn']),
      workspace = WorkspaceAccess.fromJson(json['workspace'] as Json);

  final String access, refresh;
  final Duration expiresIn;
  final WorkspaceAccess workspace;
}

class RegistrationTicket {
  RegistrationTicket.fromJson(Json json)
    : id = json['id'] as String,
      token = json['registrationToken'] as String;

  final String id, token;
  String get path => '/v1/registrations/${Uri.encodeComponent(id)}';
}

class RegistrationStatus {
  RegistrationStatus.fromJson(Json json)
    : state = json['state'] as String,
      delivery = json['delivery'] as String,
      codeExpiresAt = json['codeExpiresAt'] as int;

  final String state, delivery;
  final int codeExpiresAt;

  bool get canActivate =>
      state == 'APPROVED' &&
      (delivery == 'SENT' || delivery == 'UNKNOWN') &&
      codeExpiresAt * 1000 > DateTime.now().millisecondsSinceEpoch;
}

class AccountClient {
  const AccountClient({
    this.baseUrl = const String.fromEnvironment(
      'RHYTHM_API_BASE_URL',
      defaultValue: 'http://127.0.0.1:8080',
    ),
  });

  final String baseUrl;

  Future<RegistrationTicket> register(
    RegistrationChannel channel,
    String contact,
  ) async => RegistrationTicket.fromJson(
    await _request(
      'POST',
      '/v1/registrations',
      202,
      body: {'channel': channel.value, 'contact': contact},
    ),
  );

  Future<RegistrationStatus> registration(RegistrationTicket ticket) async =>
      RegistrationStatus.fromJson(
        await _request('GET', ticket.path, 200, bearer: ticket.token),
      );

  Future<void> ready(RegistrationTicket ticket) =>
      _request('POST', '${ticket.path}/ready', 204, bearer: ticket.token);

  Future<void> activate(
    RegistrationTicket ticket,
    String code,
    String password,
  ) => _request(
    'POST',
    '${ticket.path}/activate',
    204,
    bearer: ticket.token,
    body: {'code': code, 'password': password},
  );

  Future<AccountTokens> login(
    RegistrationChannel channel,
    String identifier,
    String password,
  ) async => AccountTokens.fromJson(
    await _request(
      'POST',
      '/v1/sessions',
      200,
      body: {
        'channel': channel.value,
        'identifier': identifier,
        'password': password,
      },
    ),
  );

  Future<AccountTokens> refresh(String token) async => AccountTokens.fromJson(
    await _request(
      'POST',
      '/v1/sessions/refresh',
      200,
      body: {'refreshToken': token},
    ),
  );

  Future<WorkspaceAccess> session(String token) async =>
      WorkspaceAccess.fromJson(
        await _request('GET', '/v1/session', 200, bearer: token),
      );

  Future<void> logout(String token) =>
      _request('DELETE', '/v1/session', 204, bearer: token);

  Future<void> savePractice(String token, Json practice) => _request(
    'POST',
    '/v1/history/practices',
    204,
    bearer: token,
    body: practice,
  );

  Future<Json> practiceHistory(String token, {int? before, String? beforeId}) =>
      _request(
        'GET',
        '/v1/history/practices',
        200,
        bearer: token,
        query: {if (before != null) 'before': '$before', 'beforeId': ?beforeId},
      );

  Future<Json> practiceStatistics(String token) =>
      _request('GET', '/v1/statistics/practices', 200, bearer: token);

  Future<Json> library(String token) =>
      _request('GET', '/v1/library', 200, bearer: token);

  Future<Json> updateLibrary(String token, Json snapshot) =>
      _request('PUT', '/v1/library', 200, bearer: token, body: snapshot);

  Future<Json> parseScore(String token, String format, List<int> bytes) =>
      _request(
        'POST',
        '/v1/scores/parse/$format',
        200,
        bearer: token,
        binary: bytes,
        timeout: const Duration(seconds: 60),
      );

  Future<Uint8List> renderScore(
    String token,
    String format,
    int trackIndex,
    String notation,
    String mode,
    List<int> bytes,
  ) => _exchange(
    'POST',
    '/v1/scores/render/$format/$trackIndex/$notation/$mode',
    200,
    bearer: token,
    binary: bytes,
    timeout: const Duration(seconds: 60),
  );

  Future<Json> listAssets(
    String token,
    String kind,
    String scope,
    String? after,
  ) => _request(
    'GET',
    '/v1/assets/$kind/$scope',
    200,
    bearer: token,
    query: {'after': ?after},
  );

  Future<Json> uploadAsset(
    String token,
    String kind,
    String scope,
    String id,
    List<int> bytes, {
    String? base,
    String? summary,
  }) => _request(
    'PUT',
    '/v1/assets/$kind/$scope/$id',
    200,
    bearer: token,
    binary: bytes,
    timeout: const Duration(minutes: 2),
    headers: {
      'X-Asset-Base': ?base,
      if (summary != null)
        'X-Asset-Summary': base64Url.encode(utf8.encode(summary)),
    },
  );

  Future<Uint8List> downloadAsset(
    String token,
    String kind,
    String scope,
    String id,
  ) => _exchange(
    'GET',
    '/v1/assets/$kind/$scope/$id',
    200,
    bearer: token,
    timeout: const Duration(minutes: 2),
  );

  Future<Json> _request(
    String method,
    String path,
    int expected, {
    String? bearer,
    Json? body,
    List<int>? binary,
    Duration timeout = const Duration(seconds: 8),
    Map<String, String>? query,
    Map<String, String> headers = const {},
  }) async {
    final payload = await _exchange(
      method,
      path,
      expected,
      bearer: bearer,
      body: body,
      binary: binary,
      timeout: timeout,
      query: query,
      headers: headers,
    );
    return payload.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(utf8.decode(payload)) as Json;
  }

  Future<Uint8List> _exchange(
    String method,
    String path,
    int expected, {
    String? bearer,
    Json? body,
    List<int>? binary,
    Duration timeout = const Duration(seconds: 8),
    Map<String, String>? query,
    Map<String, String> headers = const {},
  }) async {
    final base = Uri.parse(baseUrl);
    final loopback = const {
      '127.0.0.1',
      'localhost',
      '::1',
    }.contains(base.host);
    if (!base.hasAuthority ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        !(base.scheme == 'https' || base.scheme == 'http' && loopback)) {
      throw const AccountApiException(0, 'INVALID_API_URL');
    }
    final uri = base.replace(
      path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}$path',
      queryParameters: query,
    );
    final client = HttpClient();
    try {
      return await (() async {
        final request = await client.openUrl(method, uri);
        request.followRedirects = false;
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        headers.forEach(request.headers.set);
        if (bearer != null) {
          request.headers.set(
            HttpHeaders.authorizationHeader,
            'Bearer $bearer',
          );
        }
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(body));
        }
        if (binary != null) {
          request.headers.contentType = ContentType.binary;
          request.contentLength = binary.length;
          request.add(binary);
        }
        final response = await request.close();
        final output = BytesBuilder(copy: false);
        await for (final chunk in response) {
          if (output.length + chunk.length > 32 * 1024 * 1024) {
            throw const FormatException('云端响应超过大小限制。');
          }
          output.add(chunk);
        }
        final payload = output.takeBytes();
        if (response.statusCode != expected) {
          String? code;
          if (response.headers.contentType?.mimeType ==
              'application/problem+json') {
            final problem = jsonDecode(utf8.decode(payload));
            if (problem is Json && problem['code'] is String) {
              code = problem['code'] as String;
            }
          }
          throw AccountApiException(response.statusCode, code);
        }
        return payload;
      })().timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }
}
