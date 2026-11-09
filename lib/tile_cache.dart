// Simpan peta satelit area tertentu untuk dipakai tanpa sinyal (owner 2026-11-04).
//
// - Hanya Esri World Imagery (OSM melarang unduh massal). Maks [maxSavedTiles]
//   potongan per simpan; area terlalu luas → pengguna diminta perbesar peta.
// - Android: tile disimpan ke cache bawaan flutter_map (BuiltInMapCachingProvider)
//   dengan masa segar panjang, jadi tile lama tetap dipakai saat offline.
// - Web/PWA: unduh lewat service worker (penanda ?coco_save=1) ke cache
//   'coco-tiles-saved' yang tidak ikut dibuang bergulir.
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_map/flutter_map.dart';

import 'tile_fetch_io.dart' if (dart.library.js_interop) 'tile_fetch_web.dart' as impl;

const esriTileUrl =
    'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
/// Zoom asli Esri tertinggi yang berisi foto di area kerja (dicek 2026-11-09:
/// z19–20 hanya gambar "Map data not yet available"). Di atasnya diperbesar.
const esriMaxZoom = 18;
/// Zoom tampil maksimum (gambar z18 diperbesar) — cukup jelas untuk menandai kebun.
const mapMaxZoom = 20.0;
const maxSavedTiles = 1000;

/// Satu cache untuk semua TileLayer. Masa segar 1 tahun: tile yang pernah
/// dilihat/disimpan tetap dipakai walau tanpa sinyal (default flutter_map
/// mengikuti header server, Esri 1 hari → setelah itu offline gagal).
final MapCachingProvider mapCache = BuiltInMapCachingProvider.getOrCreateInstance(
  overrideFreshAge: const Duration(days: 365),
  maxCacheSize: 300 * 1024 * 1024,
);

typedef TileXYZ = ({int z, int x, int y});

int lngToTileX(double lng, int z) => ((lng + 180) / 360 * (1 << z)).floor().clamp(0, (1 << z) - 1);

int latToTileY(double lat, int z) {
  final r = lat.clamp(-85.0511, 85.0511) * math.pi / 180;
  final y = (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * (1 << z);
  return y.floor().clamp(0, (1 << z) - 1);
}

/// Semua tile yang menutupi kotak [south..north]×[west..east] dari zoom
/// [fromZoom] sampai [toZoom].
List<TileXYZ> tilesForArea({required double south, required double west, required double north,
    required double east, required int fromZoom, int toZoom = esriMaxZoom}) {
  final out = <TileXYZ>[];
  for (var z = fromZoom; z <= toZoom; z++) {
    final x0 = lngToTileX(west, z), x1 = lngToTileX(east, z);
    final y0 = latToTileY(north, z), y1 = latToTileY(south, z);
    for (var x = x0; x <= x1; x++) {
      for (var y = y0; y <= y1; y++) {
        out.add((z: z, x: x, y: y));
      }
    }
  }
  return out;
}

/// Satu-satunya peta dasar app: satelit Esri (owner 2026-11-09), pakai cache offline.
TileLayer esriTileLayer() => TileLayer(
      urlTemplate: esriTileUrl,
      userAgentPackageName: 'id.co.beraucoal.cocoa_field_mobile',
      maxNativeZoom: esriMaxZoom,
      maxZoom: mapMaxZoom,
      tileProvider: NetworkTileProvider(cachingProvider: mapCache),
    );

String esriUrlFor(TileXYZ t) =>
    esriTileUrl.replaceFirst('{z}', '${t.z}').replaceFirst('{y}', '${t.y}').replaceFirst('{x}', '${t.x}');

/// Simpan satu potongan Esri (untuk unduh peta otomatis saat sinkron).
Future<bool> saveEsriTile(TileXYZ t) => impl.saveTile(esriUrlFor(t), mapCache);

/// Penyimpanan peta offline siap (web: service worker aktif; APK: cache didukung).
bool offlineTilesReady() {
  try {
    impl.ensureReady();
    return kIsWeb || mapCache.isSupported;
  } catch (_) {
    return false;
  }
}

/// Unduh & simpan [tiles]. [onProgress] dipanggil (selesai, gagal). Kembali
/// jumlah yang gagal. Lempar [StateError] bila penyimpanan tidak siap (web: SW
/// belum aktif).
Future<int> saveTiles(List<TileXYZ> tiles, {void Function(int done, int failed)? onProgress,
    bool Function()? cancelled}) async {
  impl.ensureReady();
  var done = 0, failed = 0, i = 0;
  Future<void> worker() async {
    while (i < tiles.length && !(cancelled?.call() ?? false)) {
      final t = tiles[i++];
      final ok = await impl.saveTile(esriUrlFor(t), mapCache).catchError((_) => false);
      ok ? done++ : failed++;
      onProgress?.call(done, failed);
    }
  }
  await Future.wait([for (var k = 0; k < 4; k++) worker()]);
  return failed;
}
