import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// REST API client for the shared Peramman Parcel Service backend.
/// Override baseUrl at build time via:
///   flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080
class ApiClient {
  ApiClient({String? baseUrl}) : baseUrl = baseUrl ?? _resolveDefaultBaseUrl();

  static const Duration _requestTimeout = Duration(seconds: 45);

  static String _resolveDefaultBaseUrl() {
    const configured = String.fromEnvironment(
      'API_BASE_URL',
      defaultValue: 'https://peramman-parcel-app-2-0.onrender.com',
    );
    if (configured.isNotEmpty && (!kIsWeb || !configured.contains('10.0.2.2'))) {
      return configured;
    }
    if (kIsWeb) {
      if (Uri.base.hasAuthority && Uri.base.scheme.startsWith('http')) {
        return Uri.base.port == 8080
            ? Uri.base.origin
            : '${Uri.base.scheme}://${Uri.base.host}:8080';
      }
      return 'http://127.0.0.1:8080';
    }
    return 'http://10.0.2.2:8080';
  }

  final String baseUrl;
  String? _token;

  void setToken(String? token) => _token = token;
  String? get token => _token;

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  Map<String, dynamic> _decode(http.Response res) {
    Map<String, dynamic> decoded = <String, dynamic>{};
    bool jsonInvalid = false;
    if (res.body.isNotEmpty) {
      try {
        final parsed = jsonDecode(res.body);
        if (parsed is Map<String, dynamic>) {
          decoded = parsed;
        }
      } on FormatException {
        jsonInvalid = true;
      }
    }
    if (res.statusCode >= 400) {
      final msg = decoded['detail'] ?? decoded['error'];
      if (msg != null && msg.toString().trim().isNotEmpty) {
        throw ApiException(msg.toString(), res.statusCode);
      }
      if (res.statusCode >= 500) {
        throw ApiException(
          'Server error (HTTP ${res.statusCode}). Please try again shortly.',
          res.statusCode,
        );
      }
      throw ApiException(
        'Request failed (HTTP ${res.statusCode}).',
        res.statusCode,
      );
    }
    if (jsonInvalid) {
      throw ApiException(
        'Unexpected non-JSON response from server.',
        res.statusCode,
      );
    }
    return decoded;
  }

  Future<Map<String, dynamic>> _send(
    Future<http.Response> Function() requestFn,
  ) async {
    try {
      final res = await requestFn().timeout(_requestTimeout);
      return _decode(res);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const ApiConnectionException(
        'Server timed out. Please check your connection and try again.',
        isTimeout: true,
      );
    } on http.ClientException {
      throw ApiConnectionException(
        'Unable to reach server at $baseUrl. Check your internet connection.',
      );
    } catch (e) {
      if (e is FormatException) {
        throw const ApiException('Invalid server response format.', 500);
      }
      throw ApiConnectionException(
        'Connection to $baseUrl failed. Please try again.',
      );
    }
  }

  Future<Map<String, dynamic>> post(
      String path, Map<String, dynamic> body) async {
    return _send(
      () => http.post(
        Uri.parse('$baseUrl$path'),
        headers: _headers,
        body: jsonEncode(body),
      ),
    );
  }

  Future<Map<String, dynamic>> get(String path) async {
    return _send(
      () => http.get(Uri.parse('$baseUrl$path'), headers: _headers),
    );
  }

  Future<Map<String, dynamic>> put(
      String path, Map<String, dynamic> body) async {
    return _send(
      () => http.put(
        Uri.parse('$baseUrl$path'),
        headers: _headers,
        body: jsonEncode(body),
      ),
    );
  }

  Future<Map<String, dynamic>> patch(
      String path, Map<String, dynamic> body) async {
    return _send(
      () => http.patch(
        Uri.parse('$baseUrl$path'),
        headers: _headers,
        body: jsonEncode(body),
      ),
    );
  }

  Future<Map<String, dynamic>> delete(String path) async {
    return _send(
      () => http.delete(Uri.parse('$baseUrl$path'), headers: _headers),
    );
  }
}

class ApiException implements Exception {
  final String message;
  final int statusCode;
  const ApiException(this.message, this.statusCode);
  @override
  String toString() => message;
}

class ApiConnectionException implements Exception {
  final String message;
  final bool isTimeout;
  const ApiConnectionException(this.message, {this.isTimeout = false});
  @override
  String toString() => message;
}
