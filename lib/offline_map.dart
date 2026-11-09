// Peta offline otomatis saat sinkron (owner 2026-11-04): setelah data kerja
// diunduh, app menawarkan unduh peta satelit (Esri) di sekitar titik petani.
// Pengguna melihat ukurannya dulu dan memilih Unduh / Nanti. Sinkron
// berikutnya hanya menawarkan potongan yang belum ada (petani baru / sisa unduhan
// yang terhenti).
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'main.dart' show DraftStore;
import 'tile_cache.dart';

/// Radius peta di sekitar tiap titik petani & rentang zoom yang disimpan.
const prefetchRadiusM = 150.0;
const prefetchMinZoom = 13;

/// Rata-rata ukuran satu potongan Esri di area kerja (diukur 2026-11-04: ±12 KB).
const avgTileKb = 12.0;

String fmtTileSize(int tiles) {
  final mb = tiles * avgTileKb / 1024;
  return mb < 1 ? '< 1 MB' : '±${mb.round()} MB';
}

/// Potongan peta (zoom [prefetchMinZoom]–17) di sekitar setiap titik, tanpa duplikat.
List<TileXYZ> tilesAroundPoints(Iterable<(double, double)> latLng, {double radiusM = prefetchRadiusM}) {
  final seen = <String>{};
  final out = <TileXYZ>[];
  for (final (lat, lng) in latLng) {
    final dLat = radiusM / 111320, dLng = radiusM / (111320 * math.cos(lat * math.pi / 180));
    for (final t in tilesForArea(
      south: lat - dLat,
      west: lng - dLng,
      north: lat + dLat,
      east: lng + dLng,
      fromZoom: prefetchMinZoom,
    )) {
      if (seen.add(tileId(t))) out.add(t);
    }
  }
  return out;
}

String tileId(TileXYZ t) => '${t.z}/${t.x}/${t.y}';

/// Titik petani yang punya koordinat dari data unduhan.
Iterable<(double, double)> petaniPoints(List<Map<String, dynamic>> petani) sync* {
  for (final p in petani) {
    final la = p['latitude'], lo = p['longitude'];
    if (la is num && lo is num && la != 0 && lo != 0 && la.abs() <= 85) yield (la.toDouble(), lo.toDouble());
  }
}

typedef TileSaver = Future<bool> Function(TileXYZ tile);

/// Status & proses unduh peta latar belakang. Daftar potongan yang sudah
/// tersimpan dicatat di [DraftStore] (`maptiles:<user>`).
class OfflineMapController extends ChangeNotifier {
  OfflineMapController({required this.store, required this.userId, required this.saver});
  final DraftStore store;
  final int userId;
  final TileSaver saver;

  final Set<String> _saved = {};
  bool _loaded = false;
  bool running = false;
  bool _stop = false;
  int total = 0, done = 0, failed = 0;
  String lastResult = '';

  int get savedCount => _saved.length;
  String get _key => 'maptiles:$userId';

  Future<void> load() async {
    if (_loaded) return;
    try {
      final raw = await store.read(_key);
      if (raw != null && raw.isNotEmpty) _saved.addAll((jsonDecode(raw) as List).cast<String>());
    } catch (_) {
      /* catatan rusak → dianggap belum ada */
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> _persist() => store.write(_key, jsonEncode(_saved.toList()));

  /// Potongan yang dibutuhkan data sekarang tapi belum tersimpan.
  Future<List<TileXYZ>> missingFor(List<Map<String, dynamic>> petani) async {
    await load();
    return [
      for (final t in tilesAroundPoints(petaniPoints(petani)))
        if (!_saved.contains(tileId(t))) t,
    ];
  }

  /// Unduh [tiles] di latar belakang (4 paralel). Bisa dihentikan dengan [stop].
  Future<void> run(List<TileXYZ> tiles) async {
    if (running || tiles.isEmpty) return;
    running = true;
    _stop = false;
    total = tiles.length;
    done = 0;
    failed = 0;
    lastResult = '';
    notifyListeners();
    var i = 0, sinceSave = 0;
    Future<void> worker() async {
      while (i < tiles.length && !_stop) {
        final t = tiles[i++];
        final ok = await saver(t).catchError((_) => false);
        if (ok) {
          _saved.add(tileId(t));
          done++;
          if (++sinceSave >= 100) {
            sinceSave = 0;
            await _persist();
          }
        } else {
          failed++;
        }
        notifyListeners();
      }
    }

    try {
      await Future.wait([for (var k = 0; k < 4; k++) worker()]);
    } finally {
      await _persist();
      running = false;
      lastResult = _stop
          ? 'Unduh peta dihentikan ($done/$total). Sisanya ditawarkan lagi saat perbarui data.'
          : failed == 0
          ? 'Peta offline tersimpan ($done potongan).'
          : 'Peta tersimpan sebagian, $failed potongan gagal. Ditawarkan lagi saat perbarui data.';
      notifyListeners();
    }
  }

  void stop() {
    _stop = true;
    notifyListeners();
  }

  /// Lupakan catatan (mis. setelah cache peta dibersihkan) — tidak menghapus file.
  @visibleForTesting
  Set<String> get savedIds => _saved;
}
