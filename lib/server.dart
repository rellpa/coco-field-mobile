import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueNotifier;

/// Akses NocoBase. Transport HTTP: dart:io di Android, fetch di web
/// (`transport_io.dart` / `transport_web.dart`, dipilih lewat conditional import).
/// Semua panggilan lewat [ApiTransport] supaya bisa diganti server palsu di tes.

export 'transport_io.dart' if (dart.library.js_interop) 'transport_web.dart';

const stagingBaseUrl = 'https://noco-scm-stg.beraucoal.co.id/api';

/// Base URL API yang dipakai app. Android: langsung ke staging.
/// Web (PWA): NocoBase menolak sign-in dari origin lain ("Invalid sign-in origin"),
/// jadi web memanggil `/api` di origin yang sama dan server hosting (reverse proxy,
/// lihat tool/serve_web.py / nginx di VPS) meneruskannya ke NocoBase.
/// Bisa ditimpa: `--dart-define=API_BASE=...`.
const apiBaseUrl = String.fromEnvironment('API_BASE',
    defaultValue: bool.fromEnvironment('dart.library.js_interop') ? 'api' : stagingBaseUrl);

class ApiResponse {
  const ApiResponse(this.status, this.body);
  final int status;
  final Object? body;
}

abstract class ApiTransport {
  Future<ApiResponse> send(String method, String path,
      {Map<String, String> query = const {}, Object? body, String? token, Map<String, String> headers = const {}});
  Future<ApiResponse> upload(String path,
      {required String filename, required String mime, required List<int> bytes, String? token});
}

class ApiException implements Exception {
  const ApiException(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

/// Jaringan putus / timeout: aman diulang.
class ApiOffline extends ApiException {
  const ApiOffline(String message) : super(0, message);
}

/// Token kedaluwarsa / dicabut: harus login ulang.
class ApiUnauthorized extends ApiException {
  const ApiUnauthorized() : super(401, 'Sesi login habis, silakan login ulang');
}

class ApiForbidden extends ApiException {
  const ApiForbidden(String m) : super(403, m);
}

class SessionUser {
  const SessionUser({required this.id, required this.username, this.nickname = '', this.kampungId = '',
      this.roles = const []});
  final int id;
  final String username;
  final String nickname;
  final String kampungId;
  final List<String> roles;

  String get display => nickname.isEmpty ? username : nickname;

  Map<String, dynamic> toJson() =>
      {'id': id, 'username': username, 'nickname': nickname, 'kampungId': kampungId, 'roles': roles};

  static SessionUser? fromJson(Object? j) {
    if (j is! Map || j['id'] is! int || j['username'] is! String) return null;
    return SessionUser(
      id: j['id'] as int, username: j['username'] as String,
      nickname: j['nickname'] is String ? j['nickname'] as String : '',
      kampungId: j['kampungId'] is String ? j['kampungId'] as String : '',
      roles: j['roles'] is List ? [for (final r in j['roles'] as List) '$r'] : const [],
    );
  }
}

/// Role yang boleh mengajukan dari HP (ACL `mobile_submission` create, log 42 2026-11-04).
const submitterRoles = {'plant_ff', 'plantpemandu'};

class NocoApi {
  NocoApi(this.transport, {this.token});
  final ApiTransport transport;
  String? token;
  /// Status jaringan terakhir yang diketahui (null = belum pernah kontak).
  /// Dipakai pita Offline; diperbarui setiap request.
  final online = ValueNotifier<bool?>(null);

  Future<ApiResponse> _track(Future<ApiResponse> Function() f) async {
    try {
      final r = await f();
      online.value = r.status < 500;
      return r;
    } on ApiOffline {
      online.value = false;
      rethrow;
    }
  }

  static String _msg(Object? body, String fallback) {
    if (body is Map && body['errors'] is List && (body['errors'] as List).isNotEmpty) {
      final e = (body['errors'] as List).first;
      if (e is Map && e['message'] is String) return e['message'] as String;
    }
    return fallback;
  }

  Future<Object?> _call(String method, String path, {Map<String, String> query = const {}, Object? body,
      Map<String, String> headers = const {}}) async {
    final r = await _track(() => transport.send(method, path, query: query, body: body, token: token, headers: headers));
    if (r.status == 401) throw const ApiUnauthorized();
    if (r.status == 403) throw ApiForbidden(_msg(r.body, 'Akun ini tidak punya akses'));
    if (r.status >= 500) throw ApiOffline(_msg(r.body, 'Server bermasalah (${r.status})'));
    if (r.status >= 400) throw ApiException(r.status, _msg(r.body, 'Permintaan ditolak (${r.status})'));
    return r.body is Map ? (r.body as Map)['data'] : null;
  }

  /// Login basic (username/email + password). Password tidak disimpan.
  Future<(String, SessionUser)> signIn(String account, String password) async {
    final r = await _track(() => transport.send('POST', 'auth:signIn',
        body: {'account': account.trim(), 'password': password}, headers: {'X-Authenticator': 'basic'}));
    if (r.status >= 400) {
      throw ApiException(r.status, r.status >= 500 ? 'Server bermasalah (${r.status})'
          : _msg(r.body, 'Username atau password salah'));
    }
    final data = r.body is Map ? (r.body as Map)['data'] : null;
    final t = data is Map ? data['token'] : null;
    if (t is! String || t.isEmpty) throw const ApiException(500, 'Server tidak memberi token');
    token = t;
    return (t, await me());
  }

  Future<SessionUser> me() async {
    final d = await _call('GET', 'auth:check');
    if (d is! Map || d['id'] is! int) throw const ApiUnauthorized();
    final roles = d['roles'] is List
        ? [for (final r in d['roles'] as List) if (r is Map && r['name'] is String) r['name'] as String]
        : <String>[];
    return SessionUser(id: d['id'] as int, username: '${d['username'] ?? ''}',
        nickname: '${d['nickname'] ?? ''}', kampungId: d['kampung_id'] is String ? d['kampung_id'] as String : '',
        roles: roles);
  }

  Future<void> signOut() async {
    try {
      await _call('POST', 'auth:signOut');
    } on ApiException {
      // token lokal tetap dibuang
    }
    token = null;
  }

  /// List satu halaman. [filter] dikirim sebagai JSON (format NocoBase).
  Future<(List<Map<String, dynamic>>, int)> list(String resource, {Map<String, dynamic>? filter,
      List<String> fields = const [], List<String> appends = const [], List<String> sort = const [],
      int page = 1, int pageSize = 200}) async {
    final q = <String, String>{
      'page': '$page', 'pageSize': '$pageSize',
      if (filter != null) 'filter': jsonEncode(filter),
      if (fields.isNotEmpty) 'fields': fields.join(','),
      if (appends.isNotEmpty) 'appends': appends.join(','),
      if (sort.isNotEmpty) 'sort': sort.join(','),
    };
    final r = await _track(() => transport.send('GET', '$resource:list', query: q, token: token));
    if (r.status == 401) throw const ApiUnauthorized();
    if (r.status == 403) throw ApiForbidden(_msg(r.body, 'Tidak ada akses ke $resource'));
    if (r.status >= 500) throw ApiOffline(_msg(r.body, 'Server bermasalah (${r.status})'));
    if (r.status >= 400) throw ApiException(r.status, _msg(r.body, 'Gagal membaca $resource'));
    final b = r.body is Map ? r.body as Map : const {};
    final rows = b['data'] is List
        ? [for (final x in b['data'] as List) if (x is Map) x.cast<String, dynamic>()]
        : <Map<String, dynamic>>[];
    final meta = b['meta'];
    final count = meta is Map && meta['count'] is int ? meta['count'] as int : rows.length;
    return (rows, count);
  }

  /// Semua halaman, dibatasi [maxRows] supaya tidak pernah dump tanpa batas.
  Future<List<Map<String, dynamic>>> listAll(String resource, {Map<String, dynamic>? filter,
      List<String> fields = const [], List<String> appends = const [], List<String> sort = const [],
      int pageSize = 200, int maxRows = 5000}) async {
    final out = <Map<String, dynamic>>[];
    for (var page = 1;; page++) {
      final (rows, count) = await list(resource, filter: filter, fields: fields, appends: appends,
          sort: sort, page: page, pageSize: pageSize);
      out.addAll(rows);
      if (rows.length < pageSize || out.length >= count || out.length >= maxRows) break;
    }
    return out.take(maxRows).toList();
  }

  /// Upload satu file ke `attachments` (multipart, tanpa package baru).
  /// Return record attachment (id, url, …).
  Future<Map<String, dynamic>> upload(String filename, String mime, List<int> bytes, {String resource = 'attachments'}) async {
    final r = await _track(() => transport.upload('$resource:create', filename: filename, mime: mime, bytes: bytes, token: token));
    if (r.status == 401) throw const ApiUnauthorized();
    if (r.status == 403) throw ApiForbidden(_msg(r.body, 'Akun ini tidak boleh upload file'));
    if (r.status >= 500) throw ApiOffline(_msg(r.body, 'Server bermasalah (${r.status})'));
    if (r.status >= 400) throw ApiException(r.status, _msg(r.body, 'Upload ditolak (${r.status})'));
    final d = r.body is Map ? (r.body as Map)['data'] : null;
    if (d is! Map || d['id'] == null) throw const ApiException(500, 'Server tidak mengembalikan file');
    return d.cast<String, dynamic>();
  }

  /// Update satu baris milik sendiri. Dipakai untuk menautkan berkas yang sudah terunggah
  /// (mis. `petani_dokumen_files.submissionId`) karena `:create` multipart mengabaikan field tambahan.
  Future<Map<String, dynamic>> update(String resource, Object id, Map<String, dynamic> values) async {
    final d = await _call('POST', '$resource:update', body: values, query: {'filterByTk': '$id'});
    if (d is Map) return d.cast<String, dynamic>();
    if (d is List && d.isNotEmpty && d.first is Map) return (d.first as Map).cast<String, dynamic>();
    return <String, dynamic>{};
  }

  Future<Map<String, dynamic>> create(String resource, Map<String, dynamic> values) async {
    final d = await _call('POST', '$resource:create', body: values);
    return d is Map ? d.cast<String, dynamic>() : <String, dynamic>{};
  }
}
