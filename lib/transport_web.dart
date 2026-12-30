import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'server.dart';

/// Transport web (PWA) lewat fetch(). Pasangan Android: transport_io.dart.
/// Error jaringan (TypeError dari fetch) / timeout → [ApiOffline], sama seperti
/// di Android, supaya outbox & pita offline berperilaku identik.
class HttpApiTransport implements ApiTransport {
  HttpApiTransport(this.baseUrl, {this.timeout = const Duration(seconds: 30), this.followRedirects = true});
  final String baseUrl;
  final Duration timeout;
  final bool followRedirects;

  @override
  Future<ApiResponse> send(String method, String path,
      {Map<String, String> query = const {}, Object? body, String? token, Map<String, String> headers = const {}}) {
    final uri = Uri.parse('$baseUrl/$path').replace(queryParameters: query.isEmpty ? null : query);
    final h = web.Headers()..set('Content-Type', 'application/json');
    if (token != null) h.set('Authorization', 'Bearer $token');
    headers.forEach((k, v) => h.set(k, v));
    return _fetch(uri.toString(), method, h, body == null ? null : jsonEncode(body).toJS,
        offlineMsg: 'Tidak ada koneksi ke server', timeoutMsg: 'Server tidak menjawab (timeout)');
  }

  @override
  Future<ApiResponse> upload(String path,
      {required String filename, required String mime, required List<int> bytes, String? token}) {
    final blob = web.Blob([Uint8List.fromList(bytes).toJS].toJS, web.BlobPropertyBag(type: mime));
    final form = web.FormData()..append('file', blob, filename);
    final h = web.Headers();
    if (token != null) h.set('Authorization', 'Bearer $token');
    return _fetch('$baseUrl/$path', 'POST', h, form,
        offlineMsg: 'Koneksi putus saat upload', timeoutMsg: 'Upload terlalu lama (timeout)');
  }

  Future<ApiResponse> _fetch(String url, String method, web.Headers headers, JSAny? body,
      {required String offlineMsg, required String timeoutMsg}) async {
    final abort = web.AbortController();
    final timer = Timer(timeout, () => abort.abort());
    try {
      final init = web.RequestInit(method: method, headers: headers, signal: abort.signal,
          redirect: followRedirects ? 'follow' : 'error');
      if (body != null) init.body = body;
      final res = await web.window.fetch(url.toJS, init).toDart;
      final text = (await res.text().toDart).toDart;
      Object? json;
      try {
        json = text.isEmpty ? null : jsonDecode(text);
      } on FormatException {
        json = text;
      }
      return ApiResponse(res.status, json);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiOffline(abort.signal.aborted ? timeoutMsg : offlineMsg);
    } finally {
      timer.cancel();
    }
  }
}
