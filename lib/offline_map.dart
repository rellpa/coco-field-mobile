// Peta offline otomatis saat sinkron (owner 2026-11-04): setelah data kerja
// diunduh, app menawarkan unduh peta satelit (Esri) di sekitar titik petani.
// Revisi 2026-11-09 (owner: harus jelas saat zoom in untuk menandai kebun):
// - semua titik petani: zoom 13–17 (radius 150 m), seperti sebelumnya;
// - petani kampung user: + zoom 18 (detail tertinggi Esri);
// - boundary semua kebun (+100 m): zoom 13–18.
// Pengguna melihat ukurannya dulu dan memilih Unduh / Nanti. Sinkron
// berikutnya hanya menawarkan potongan yang belum ada (petani baru / sisa unduhan
// yang terhenti).
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'kebun_geo.dart' show KebunGeo;
import 'main.dart' show DraftStore;
import 'tile_cache.dart';

/// Radius peta di sekitar tiap titik petani & rentang zoom yang disimpan.
const prefetchRadiusM = 150.0;
const prefetchMinZoom = 13;
/// Zoom tertinggi untuk semua petani (di luar kampung user).
const prefetchPetaniZoom = 17;
/// Margin di sekeliling boundary kebun.
const prefetchKebunMarginM = 100.0;

/// Rata-rata ukuran satu potongan Esri di area kerja (diukur 2026-11-04: ±12 KB).
const avgTileKb = 12.0;

String fmtTileSize(int tiles) {
  final mb = tiles * avgTileKb / 1024;
  return mb < 1 ? '< 1 MB' : '±${mb.round()} MB';
}

/// Potongan peta (zoom [fromZoom]–[toZoom]) di sekitar setiap titik, tanpa duplikat.
List<TileXYZ> tilesAroundPoints(Iterable<(double, double)> latLng, {double radiusM = prefetchRadiusM,
    int fromZoom = prefetchMinZoom, int toZoom = prefetchPetaniZoom}) {
  final seen = <String>{};
  final out = <TileXYZ>[];
  for (final (lat, lng) in latLng) {
    final dLat = radiusM / 111320, dLng = radiusM / (111320 * math.cos(lat * math.pi / 180));
    for (final t in tilesForArea(south: lat - dLat, west: lng - dLng, north: lat + dLat, east: lng + dLng,
        fromZoom: fromZoom, toZoom: toZoom)) {
      if (seen.add(tileId(t))) out.add(t);
    }
  }
  return out;
}

/// Potongan peta kotak boundary kebun + [marginM], zoom 13–18.
List<TileXYZ> tilesAroundKebun(Iterable<KebunGeo> kebun, {double marginM = prefetchKebunMarginM}) {
  final out = <TileXYZ>[];
  for (final k in kebun) {
    final b = k.bounds;
    if (b == null) continue;
    final (s, w, n, e) = b;
    final dLat = marginM / 111320, dLng = marginM / (111320 * math.cos((s + n) / 2 * math.pi / 180));
    out.addAll(tilesForArea(south: s - dLat, west: w - dLng, north: n + dLat, east: e + dLng,
        fromZoom: prefetchMinZoom, toZoom: esriMaxZoom));
  }
  return out;
}

/// Rencana unduh lengkap (tanpa duplikat). [kampungId] = kampung user (zoom 18 untuk petaninya).
List<TileXYZ> offlinePlan(List<Map<String, dynamic>> petani, {List<KebunGeo> kebun = const [], String kampungId = ''}) {
  final seen = <String>{};
  final local = [for (final p in petani) if (kampungId.isNotEmpty && p['kampung_id'] == kampungId) p];
  return [
    for (final t in [
      ...tilesAroundPoints(petaniPoints(petani)),
      ...tilesAroundPoints(petaniPoints(local), fromZoom: esriMaxZoom, toZoom: esriMaxZoom),
      ...tilesAroundKebun(kebun),
    ])
      if (seen.add(tileId(t))) t,
  ];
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
  Future<List<TileXYZ>> missingFor(List<Map<String, dynamic>> petani,
      {List<KebunGeo> kebun = const [], String kampungId = ''}) async {
    await load();
    return [
      for (final t in offlinePlan(petani, kebun: kebun, kampungId: kampungId))
        if (!_saved.contains(tileId(t))) t,
    ];
  }

  /// Potongan dari [tiles] yang belum tersimpan (dipakai layar Data & unduh untuk
  /// menghitung ukuran unduhan tiap pilihan wilayah, doc 189 blok 4).
  Future<List<TileXYZ>> missingOf(List<TileXYZ> tiles) async {
    await load();
    return [for (final t in tiles) if (!_saved.contains(tileId(t))) t];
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

// ---------------------------------------------------------------------------
// Daftar wilayah peta tersimpan (doc 189 §3 blok 4 — checklist "Data & unduh").
//
// `maptiles:<uid>` hanya mencatat potongan ubin yang sudah ada DAN tidak
// menyimpan nama wilayah, jadi layar checklist tidak bisa menampilkan baris per
// wilayah darinya. Karena itu wilayah dicatat terpisah di `mapareas:<uid>`
// (id + nama + jumlah ubin). Modul peta adalah satu-satunya pemilik catatan ini
// supaya layar tidak menulis kunci penyimpanan sendiri.
// ---------------------------------------------------------------------------

/// Satu wilayah peta (area) yang disimpan untuk dipakai tanpa sinyal.
class SavedMapArea {
  const SavedMapArea({required this.id, required this.name, required this.tiles});
  final String id;
  final String name;

  /// Jumlah ubin (potongan peta) yang tersimpan untuk wilayah ini.
  final int tiles;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'tiles': tiles};

  static SavedMapArea? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    final t = j['tiles'];
    return SavedMapArea(
      id: j['id'] as String,
      name: '${j['name'] ?? ''}',
      tiles: t is int ? t : int.tryParse('${t ?? ''}') ?? 0,
    );
  }
}

String savedMapAreaKey(int userId) => 'mapareas:$userId';

/// Wilayah peta tersimpan [userId]. Catatan rusak/kosong = daftar kosong.
Future<List<SavedMapArea>> readSavedMapAreas(DraftStore store, int userId) async {
  String? raw;
  try {
    raw = await store.read(savedMapAreaKey(userId));
  } catch (_) {
    return <SavedMapArea>[];
  }
  if (raw == null || raw.trim().isEmpty) return <SavedMapArea>[];
  try {
    final j = jsonDecode(raw);
    return j is List ? [for (final x in j) ?SavedMapArea.fromJson(x)] : <SavedMapArea>[];
  } on FormatException {
    return <SavedMapArea>[];
  }
}

/// Tambah/ganti satu wilayah (id sama = ditimpa). Dipakai saat peta area diunduh.
Future<void> writeSavedMapArea(DraftStore store, int userId, SavedMapArea area) async {
  final all = await readSavedMapAreas(store, userId)..removeWhere((a) => a.id == area.id);
  all.add(area);
  await store.write(savedMapAreaKey(userId), jsonEncode([for (final a in all) a.toJson()]));
}

/// Hapus satu wilayah tersimpan. `false` = id tidak ada (tidak menulis apa pun).
Future<bool> deleteSavedMapArea(DraftStore store, int userId, String areaId) async {
  final all = await readSavedMapAreas(store, userId);
  final before = all.length;
  all.removeWhere((a) => a.id == areaId);
  if (all.length == before) return false;
  await store.write(savedMapAreaKey(userId), jsonEncode([for (final a in all) a.toJson()]));
  return true;
}

/// Jumlah ubin peta yang sudah tersimpan di HP (`maptiles:<uid>` — kunci yang sama dengan
/// [OfflineMapController]). Dipakai layar "Data & unduh" supaya peta yang tersimpan sebelum
/// catatan per wilayah ada tetap terlihat. Catatan rusak/kosong = 0.
Future<int> readSavedTileCount(DraftStore store, int userId) async {
  try {
    final raw = await store.read('maptiles:$userId');
    if (raw == null || raw.trim().isEmpty) return 0;
    final j = jsonDecode(raw);
    return j is List ? j.length : 0;
  } catch (_) {
    return 0;
  }
}
