import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// AWS HTTP API から返された構造化エラー。
class ApiException implements Exception {
  const ApiException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details = const {},
  });

  final int statusCode;
  final String code;
  final String message;
  final Map<String, dynamic> details;

  @override
  String toString() => 'ApiException($statusCode, $code): $message';
}

/// AWS API Gateway HTTP API + S3 Presigned URL 通信用の共通クライアント。
///
/// - `Authorization: Bearer <JWT>` を自動付与
/// - Aurora Serverless v2 の 0 ACU 自動停止からの初回復帰（約15秒）に備え、
///   タイムアウト 35 秒 ＋ 502/503/504 時の自動リトライ（最大 1 回）を行う
class ApiClient {
  ApiClient({
    required String baseUrl,
    http.Client? httpClient,
    this._timeout = const Duration(seconds: 35),
  })  : baseUrl = baseUrl.endsWith('/')
            ? baseUrl.substring(0, baseUrl.length - 1)
            : baseUrl,
        _http = httpClient ?? http.Client();

  final String baseUrl;
  final http.Client _http;
  final Duration _timeout;

  String? _token;

  /// ログイン中のトークンがサーバーに拒否されたとき（別の端末でログインされた・期限切れなど）に呼ばれる。
  /// 引数はエラーコード（`SESSION_REPLACED` など）とサーバーのメッセージ。
  /// 呼び出し側はここでログアウトし、ログイン画面に戻す。トークンを持っていないとき（ログイン前の
  /// 失敗など）は呼ばれない。
  void Function(String code, String message)? onSessionInvalid;

  /// トークンが無効になったことを表すエラーコード
  static const Set<String> _sessionInvalidCodes = {
    'SESSION_REPLACED',
    'TOKEN_EXPIRED',
    'UNAUTHORIZED',
    'ACCOUNT_INACTIVE',
  };

  String? get token => _token;

  void setToken(String? value) {
    _token = (value == null || value.isEmpty) ? null : value;
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final base = Uri.parse('$baseUrl$normalizedPath');
    if (query == null || query.isEmpty) return base;
    return base.replace(queryParameters: query);
  }

  Map<String, String> _headers({bool hasBody = false}) {
    final headers = <String, String>{
      'accept': 'application/json',
      if (hasBody) 'content-type': 'application/json; charset=utf-8',
      if (_token != null) 'authorization': 'Bearer $_token',
    };
    return headers;
  }

  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String>? query,
  }) =>
      _sendJson('GET', path, query: query);

  Future<Map<String, dynamic>> postJson(
    String path, {
    Map<String, Object?>? body,
    Map<String, String>? query,
  }) =>
      _sendJson('POST', path, body: body, query: query);

  Future<Map<String, dynamic>> putJson(
    String path, {
    Map<String, Object?>? body,
    Map<String, String>? query,
  }) =>
      _sendJson('PUT', path, body: body, query: query);

  Future<Map<String, dynamic>> patchJson(
    String path, {
    Map<String, Object?>? body,
    Map<String, String>? query,
  }) =>
      _sendJson('PATCH', path, body: body, query: query);

  Future<Map<String, dynamic>> deleteJson(
    String path, {
    Map<String, String>? query,
  }) =>
      _sendJson('DELETE', path, query: query);

  Future<Map<String, dynamic>> _sendJson(
    String method,
    String path, {
    Map<String, Object?>? body,
    Map<String, String>? query,
  }) async {
    final uri = _uri(path, query);
    final encodedBody = body == null ? null : jsonEncode(body);
    final headers = _headers(hasBody: encodedBody != null);

    http.Response response;
    var attempt = 0;
    while (true) {
      attempt++;
      try {
        response = await _dispatch(method, uri, headers, encodedBody)
            .timeout(_timeout);
      } on TimeoutException {
        if (attempt < 2) {
          await Future<void>.delayed(const Duration(seconds: 2));
          continue;
        }
        throw const ApiException(
          statusCode: 504,
          code: 'TIMEOUT',
          message: 'サーバーの応答がタイムアウトしました（DB起動中の可能性があります。再度お試しください）',
        );
      }
      if ((response.statusCode == 502 ||
              response.statusCode == 503 ||
              response.statusCode == 504) &&
          attempt < 2) {
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      break;
    }

    Map<String, dynamic> decoded = const {};
    if (response.bodyBytes.isNotEmpty) {
      final raw = utf8.decode(response.bodyBytes);
      try {
        final parsed = jsonDecode(raw);
        if (parsed is Map<String, dynamic>) {
          decoded = parsed;
        }
      } on FormatException {
        if (response.statusCode >= 400) {
          throw ApiException(
            statusCode: response.statusCode,
            code: 'HTTP_${response.statusCode}',
            message: raw,
          );
        }
      }
    }

    if (response.statusCode >= 400) {
      final code =
          (decoded['code'] as String?) ?? 'HTTP_${response.statusCode}';
      final message =
          (decoded['message'] as String?) ?? 'サーバーエラー (${response.statusCode})';
      if (response.statusCode == 401 &&
          _token != null &&
          _sessionInvalidCodes.contains(code)) {
        onSessionInvalid?.call(code, message);
      }
      throw ApiException(
        statusCode: response.statusCode,
        code: code,
        message: message,
        details: (decoded['details'] is Map<String, dynamic>)
            ? decoded['details'] as Map<String, dynamic>
            : const {},
      );
    }

    return decoded;
  }

  Future<http.Response> _dispatch(
    String method,
    Uri uri,
    Map<String, String> headers,
    String? body,
  ) {
    switch (method) {
      case 'GET':
        return _http.get(uri, headers: headers);
      case 'POST':
        return _http.post(uri, headers: headers, body: body);
      case 'PUT':
        return _http.put(uri, headers: headers, body: body);
      case 'PATCH':
        return _http.patch(uri, headers: headers, body: body);
      case 'DELETE':
        return _http.delete(uri, headers: headers);
      default:
        throw UnsupportedError('Unsupported HTTP method: $method');
    }
  }

  /// S3 Presigned PUT URL へバイナリ本体を直接アップロードする。
  Future<void> uploadBytesToPresignedUrl(
    String url,
    Uint8List bytes, {
    String contentType = 'application/octet-stream',
  }) async {
    final response = await _http
        .put(
          Uri.parse(url),
          headers: {'content-type': contentType},
          body: bytes,
        )
        .timeout(const Duration(minutes: 2));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        statusCode: response.statusCode,
        code: 'S3_UPLOAD_FAILED',
        message: 'ファイルのアップロードに失敗しました (${response.statusCode})',
      );
    }
  }

  /// S3 Presigned GET URL からバイナリ本体を直接ダウンロードする。
  Future<Uint8List> downloadBytesFromPresignedUrl(String url) async {
    final response = await _http
        .get(Uri.parse(url))
        .timeout(const Duration(minutes: 2));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        statusCode: response.statusCode,
        code: 'S3_DOWNLOAD_FAILED',
        message: 'ファイルのダウンロードに失敗しました (${response.statusCode})',
      );
    }
    return response.bodyBytes;
  }

  void close() => _http.close();
}

/// 日付を `yyyy-MM-dd` 文字列に変換する。
String formatApiDate(DateTime value) {
  final y = value.year.toString().padLeft(4, '0');
  final m = value.month.toString().padLeft(2, '0');
  final d = value.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// `yyyy-MM-dd` 文字列からローカル DateTime（0時）を作る。
DateTime parseApiDate(String value) {
  final parts = value.split('-');
  return DateTime(
    int.parse(parts[0]),
    int.parse(parts[1]),
    int.parse(parts[2]),
  );
}

/// API の UTC ISO-8601 文字列をローカル DateTime へ変換する。
DateTime parseApiDateTime(String value) => DateTime.parse(value).toLocal();
