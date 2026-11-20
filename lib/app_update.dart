import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode, launchUrl;

import 'server.dart';

/// Versi app ini. HARUS sama dengan `version:` di pubspec.yaml (dijaga test/app_update_test.dart).
const appVersion = '1.2.20';
const appBuild = 23;

/// Penanda build: diisi saat build (`--dart-define=COCO_BUILD=...`), default `dev`.
///
/// Kenapa perlu: owner menguji beberapa URL (localhost, IP LAN, demo publik) dan build lama bisa
/// tertinggal di salah satunya. Tanpa penanda, "masih ngebug" tidak bisa dibedakan antara bug nyata
/// dan build basi. Ditampilkan di layar login halaman pertama.
const appBuildStamp = String.fromEnvironment('COCO_BUILD', defaultValue: 'dev');

/// Rilis publik lewat GitHub Releases (owner 2026-11-10). `releases/latest/download/<file>` selalu
/// mengarah ke rilis terbaru dan tidak memakai API GitHub (tidak kena batas 60 request/jam per IP).
/// Isi saat build: --dart-define=COCO_UPDATE_URL=https://github.com/AKUN/REPO/releases/latest/download
/// Kosong = cek update mati.
const updateBaseUrl = String.fromEnvironment('COCO_UPDATE_URL');

/// Isi `version.json` di tiap rilis:
/// {"version":"1.2.8","build":11,"min_build":10,"apk_url":"https://…/coco.apk","notes":"…"}
class UpdateInfo {
  const UpdateInfo({required this.version, required this.build, this.minBuild = 0, required this.apkUrl, this.notes = ''});
  final String version;
  final int build;
  final int minBuild;
  final String apkUrl;
  final String notes;

  /// Versi terpasang lebih lama dari `min_build` -> wajib update.
  bool requiredFor(int current) => current < minBuild;

  static UpdateInfo? parse(Object? raw, {String base = ''}) {
    Object? j = raw;
    if (j is String) {
      try {
        j = jsonDecode(j);
      } on FormatException {
        return null;
      }
    }
    if (j is! Map) return null;
    int n(Object? v) => v is int ? v : int.tryParse('${v ?? ''}') ?? 0;
    final build = n(j['build']);
    var url = '${j['apk_url'] ?? ''}'.trim();
    if (url.isEmpty && base.isNotEmpty) url = '$base/coco.apk';
    if (build <= 0 || !url.startsWith('https://')) return null;
    return UpdateInfo(
        version: '${j['version'] ?? build}', build: build, minBuild: n(j['min_build']), apkUrl: url, notes: '${j['notes'] ?? ''}'.trim());
  }
}

/// Cek rilis terbaru. null = tidak ada versi lebih baru / offline / file rusak (tidak pernah melempar).
Future<UpdateInfo?> checkUpdate(ApiTransport t, {int current = appBuild, String base = ''}) async {
  try {
    final r = await t.send('GET', 'version.json');
    if (r.status != 200) return null;
    final u = UpdateInfo.parse(r.body, base: base);
    return u != null && u.build > current ? u : null;
  } catch (_) {
    return null;
  }
}

/// Dialog update. Wajib update: tidak bisa ditutup.
Future<void> showUpdateDialog(BuildContext context, UpdateInfo u,
    {int current = appBuild, Future<bool> Function(Uri)? open}) {
  final must = u.requiredFor(current);
  final go = open ?? (Uri x) => launchUrl(x, mode: LaunchMode.externalApplication);
  return showDialog<void>(
    context: context,
    barrierDismissible: !must,
    builder: (c) => PopScope(
      canPop: !must,
      child: AlertDialog(
        key: const Key('updateDialog'),
        title: Text(must ? 'Update wajib' : 'Update tersedia'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('COCO ${u.version} sudah rilis (terpasang $appVersion).'),
          if (must) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Versi ini sudah tidak didukung. Update dulu untuk lanjut.')),
          if (u.notes.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(u.notes)),
          const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('File APK akan diunduh, lalu ketuk Instal. Data di HP tetap aman.', style: TextStyle(fontSize: 12))),
        ]),
        actions: [
          if (!must) TextButton(onPressed: () => Navigator.pop(c), child: const Text('Nanti')),
          FilledButton(key: const Key('updateGo'), onPressed: () => go(Uri.parse(u.apkUrl)), child: const Text('Update')),
        ],
      ),
    ),
  );
}
