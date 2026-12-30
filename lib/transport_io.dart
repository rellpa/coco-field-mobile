import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'server.dart';

/// Transport Android (dart:io). Pasangan web: transport_web.dart.
class HttpApiTransport implements ApiTransport {
  HttpApiTransport(this.baseUrl, {this.timeout = const Duration(seconds: 30), this.followRedirects = true});
  final String baseUrl;
  final Duration timeout;
  final bool followRedirects;

  @override
  Future<ApiResponse> send(String method, String path,
      {Map<String, String> query = const {}, Object? body, String? token, Map<String, String> headers = const {}}) async {
    final uri = Uri.parse('$baseUrl/$path').replace(queryParameters: query.isEmpty ? null : query);
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.openUrl(method, uri).timeout(timeout);
      req.followRedirects = followRedirects;
      req.headers.contentType = ContentType.json;
      if (token != null) req.headers.set('Authorization', 'Bearer $token');
      headers.forEach(req.headers.set);
      if (body != null) req.add(utf8.encode(jsonEncode(body)));
      final res = await req.close().timeout(timeout);
      final text = await res.transform(utf8.decoder).join().timeout(timeout);
      Object? json;
      try {
        json = text.isEmpty ? null : jsonDecode(text);
      } on FormatException {
        json = text;
      }
      return ApiResponse(res.statusCode, json);
    } on TimeoutException {
      throw const ApiOffline('Server tidak menjawab (timeout)');
    } on SocketException {
      throw const ApiOffline('Tidak ada koneksi ke server');
    } on HandshakeException {
      throw const ApiOffline('Koneksi aman ke server gagal');
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<ApiResponse> upload(String path,
      {required String filename, required String mime, required List<int> bytes, String? token}) async {
    final boundary = 'cocoa${DateTime.now().microsecondsSinceEpoch}';
    final safe = filename.replaceAll(RegExp(r'["\\\r\n]'), '_');
    final head = utf8.encode('--$boundary\r\nContent-Disposition: form-data; name="file"; filename="$safe"\r\n'
        'Content-Type: $mime\r\n\r\n');
    final tail = utf8.encode('\r\n--$boundary--\r\n');
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.postUrl(Uri.parse('$baseUrl/$path')).timeout(timeout);
      req.followRedirects = followRedirects;
      req.headers.set('Content-Type', 'multipart/form-data; boundary=$boundary');
      if (token != null) req.headers.set('Authorization', 'Bearer $token');
      req.contentLength = head.length + bytes.length + tail.length;
      req..add(head)..add(bytes)..add(tail);
      return await _finish(req);
    } on TimeoutException {
      throw const ApiOffline('Upload terlalu lama (timeout)');
    } on SocketException {
      throw const ApiOffline('Koneksi putus saat upload');
    } on HandshakeException {
      throw const ApiOffline('Koneksi aman ke server gagal');
    } finally {
      client.close(force: true);
    }
  }
}

extension on HttpApiTransport {
  Future<ApiResponse> _finish(HttpClientRequest req) async {
    final res = await req.close().timeout(timeout);
    final text = await res.transform(utf8.decoder).join().timeout(timeout);
    Object? json;
    try {
      json = text.isEmpty ? null : jsonDecode(text);
    } on FormatException {
      json = text;
    }
    return ApiResponse(res.statusCode, json);
  }
}
