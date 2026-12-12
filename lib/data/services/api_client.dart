import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// REST API client for the shared Peramman Parcel Service backend.
/// Configure baseUrl at build time via:
///   flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080
class ApiClient {
  ApiClient({String? baseUrl}) : baseUrl = baseUrl ?? _resolveDefaultBaseUrl();

  static String _resolveDefaultBaseUrl() {
    const configured = String.fromEnvironment('API_BASE_URL');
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
    if (res.body.isNotEmpty) {
      final parsed = jsonDecode(res.body);
      if (parsed is Map<String, dynamic>) {
        decoded = parsed;
      }
    }
    if (res.statusCode >= 400) {
      final msg = decoded['detail'] ?? decoded['error'];
      if (msg != null) {
        throw ApiException(msg.toString(), res.statusCode);
      }
      throw Exception('Backend unavailable (HTTP ${res.statusCode})');
    }
    return decoded;
  }

  Future<Map<String, dynamic>> post(
      String path, Map<String, dynamic> body) async {
    final res = await http
        .post(Uri.parse('$baseUrl$path'),
            headers: _headers, body: jsonEncode(body))
        .timeout(const Duration(seconds: 10));
    return _decode(res);
  }

  Future<Map<String, dynamic>> get(String path) async {
    final res = await http
        .get(Uri.parse('$baseUrl$path'), headers: _headers)
        .timeout(const Duration(seconds: 10));
    return _decode(res);
  }

  Future<Map<String, dynamic>> put(
      String path, Map<String, dynamic> body) async {
    final res = await http
        .put(Uri.parse('$baseUrl$path'),
            headers: _headers, body: jsonEncode(body))
        .timeout(const Duration(seconds: 10));
    return _decode(res);
  }

  Future<Map<String, dynamic>> patch(
      String path, Map<String, dynamic> body) async {
    final res = await http
        .patch(Uri.parse('$baseUrl$path'),
            headers: _headers, body: jsonEncode(body))
        .timeout(const Duration(seconds: 10));
    return _decode(res);
  }

  Future<Map<String, dynamic>> delete(String path) async {
    final res = await http
        .delete(Uri.parse('$baseUrl$path'), headers: _headers)
        .timeout(const Duration(seconds: 10));
    return _decode(res);
  }
}

class ApiException implements Exception {
  final String message;
  final int statusCode;
  ApiException(this.message, this.statusCode);
  @override
  String toString() => message;
}
