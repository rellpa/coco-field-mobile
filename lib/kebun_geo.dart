// Peta kebun di HP (owner 2026-11-09): boundary semua kebun aktif ikut sinkron
// (kebun + kebun_polygon is_current, ±160 KB) untuk layar Peta kebun dan cek
// lokasi saat isi form.
//
// Cek lokasi (owner 2026-11-09): saat form kebun (Monev, GAP, DOP) dibuka /
// disimpan, app mengambil GPS dan menghitung jarak ke boundary kebun. Hasil
// hanya DITANDAI di payload (`geo_check`) untuk review — tidak ada yang ditolak.
// Toleransi: di dalam boundary, atau jarak ≤ 50 m + akurasi GPS (maks 100 m).
// Akuisisi tidak ikut (belum ada boundary acuan).
import 'dart:convert';
import 'dart:math' as math;

import 'main.dart' show DraftStore;
import 'polygon_editor.dart' show GeolocatorSource, GpsFix, LocationSource, LocationUnavailable;
import 'server.dart';

/// Toleransi dasar & batas atas (m), dan batas akurasi GPS yang masih dipercaya.
const geoBaseTolM = 50.0;
const geoMaxTolM = 100.0;
const geoMaxAccM = 50.0;

/// Sumber GPS untuk cek lokasi form (tes mengganti dengan sumber palsu).
LocationSource fieldLocation = const GeolocatorSource(timeLimit: Duration(seconds: 20));

/// Status cek lokasi (urutan = prioritas tampil).
const geoOnSite = 'ON_SITE', geoOffSite = 'OFF_SITE', geoLowAcc = 'LOW_ACCURACY',
    geoMocked = 'MOCKED', geoNoGps = 'NO_GPS', geoNoBoundary = 'NO_BOUNDARY';

/// Warna stream sama dengan web (B8 v11).
const streamColorHex = {'DEVELOPMENT': 0xFF6B2FBE, 'PRESERVATION': 0xFF1F6FB2, 'REHABILITATION': 0xFFD46B08};

/// Satu kebun untuk peta: ring luar polygon dalam [lng, lat].
class KebunGeo {
  const KebunGeo({required this.id, required this.code, required this.petani, required this.stream,
      required this.kampungId, required this.rings, this.lat, this.lng});
  final String id, code, petani, stream, kampungId;
  /// Ring luar tiap bagian polygon (MultiPolygon → beberapa), titik [lng, lat].
  final List<List<List<double>>> rings;
  /// Koordinat titik kebun (dipakai bila belum ada polygon).
  final double? lat, lng;

  bool get hasPolygon => rings.isNotEmpty;

  /// Titik tengah (rata-rata kotak polygon, atau koordinat titik).
  (double, double)? get center {
    if (rings.isEmpty) return lat != null && lng != null ? (lat!, lng!) : null;
    var s = 90.0, n = -90.0, w = 180.0, e = -180.0;
    for (final r in rings) {
      for (final p in r) {
        s = math.min(s, p[1]); n = math.max(n, p[1]); w = math.min(w, p[0]); e = math.max(e, p[0]);
      }
    }
    return ((s + n) / 2, (w + e) / 2);
  }

  /// Kotak (south, west, north, east) atau null.
  (double, double, double, double)? get bounds {
    if (rings.isEmpty) return lat != null && lng != null ? (lat!, lng!, lat!, lng!) : null;
    var s = 90.0, n = -90.0, w = 180.0, e = -180.0;
    for (final r in rings) {
      for (final p in r) {
        s = math.min(s, p[1]); n = math.max(n, p[1]); w = math.min(w, p[0]); e = math.max(e, p[0]);
      }
    }
    return (s, w, n, e);
  }

  Map<String, dynamic> toJson() =>
      {'id': id, 'c': code, 'p': petani, 's': stream, 'k': kampungId, 'r': rings, 'la': lat, 'lo': lng};

  static KebunGeo? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    final rings = <List<List<double>>>[];
    if (j['r'] is List) {
      for (final r in j['r'] as List) {
        if (r is! List) continue;
        final ring = [
          for (final p in r)
            if (p is List && p.length >= 2 && p[0] is num && p[1] is num) [(p[0] as num).toDouble(), (p[1] as num).toDouble()],
        ];
        if (ring.length >= 3) rings.add(ring);
      }
    }
    double? d(Object? v) => v is num ? v.toDouble() : null;
    String s(Object? v) => v == null ? '' : '$v';
    return KebunGeo(id: j['id'] as String, code: s(j['c']), petani: s(j['p']), stream: s(j['s']),
        kampungId: s(j['k']), rings: rings, lat: d(j['la']), lng: d(j['lo']));
  }
}

/// Ring luar dari GeoJSON Polygon/MultiPolygon/Feature/FeatureCollection.
List<List<List<double>>> outerRings(Object? g) {
  if (g is! Map) return [];
  final t = g['type'], c = g['coordinates'];
  List<List<double>> ring(Object? r) => [
    if (r is List)
      for (final p in r)
        if (p is List && p.length >= 2 && p[0] is num && p[1] is num) [(p[0] as num).toDouble(), (p[1] as num).toDouble()],
  ];
  if (t == 'Polygon' && c is List && c.isNotEmpty) return [ring(c.first)].where((r) => r.length >= 3).toList();
  if (t == 'MultiPolygon' && c is List) {
    return [for (final poly in c) if (poly is List && poly.isNotEmpty) ring(poly.first)].where((r) => r.length >= 3).toList();
  }
  if (t == 'Feature') return outerRings(g['geometry']);
  if (t == 'FeatureCollection' && g['features'] is List) {
    return [for (final f in g['features'] as List) ...outerRings(f)];
  }
  return [];
}

/// Unduh semua kebun aktif + polygon terkini (dibaca role lapangan: view kebun/kebun_polygon).
/// Nama petani dari data bootstrap ([petaniNames], id → nama) supaya relasi petani (besar) tidak ikut.
/// Catatan: dotted fields relasi (mis. `stream_current.stream_code`) kosong untuk role lapangan → pakai appends.
Future<List<KebunGeo>> fetchKebunGeo(NocoApi api, {Map<String, String> petaniNames = const {}}) async {
  final kb = await api.listAll('kebun',
      fields: ['id', 'kode_kebun', 'kebun_label', 'kampungId', 'koordinat_lat', 'koordinat_lng', 'stream_source', 'petaniId'],
      appends: ['stream_current', 'stream_override', 'status_kebun'], maxRows: 5000);
  final poly = await api.listAll('kebun_polygon', filter: {'is_current': {r'$eq': true}},
      fields: ['id', 'kebunId', 'geometry_geojson'], maxRows: 5000);
  final byK = <String, List<List<List<double>>>>{};
  for (final p in poly) {
    final k = p['kebunId'];
    if (k is String) byK.putIfAbsent(k, () => []).addAll(outerRings(p['geometry_geojson']));
  }
  String code(Object? m) => m is Map ? '${m['stream_code'] ?? ''}' : '';
  return [
    for (final k in kb)
      if (!(k['status_kebun'] is Map && (k['status_kebun'] as Map)['status_code'] == 'INACTIVE'))
        KebunGeo(
          id: '${k['id']}',
          code: '${k['kode_kebun'] ?? k['kebun_label'] ?? 'Kebun'}',
          petani: petaniNames['${k['petaniId']}'] ?? '',
          stream: (k['stream_source'] == 'OVERRIDE' && k['stream_override'] is Map
                  ? code(k['stream_override'])
                  : code(k['stream_current']))
              .ifEmpty('UNKNOWN'),
          kampungId: '${k['kampungId'] ?? ''}',
          rings: byK['${k['id']}'] ?? const [],
          lat: (k['koordinat_lat'] as num?)?.toDouble(),
          lng: (k['koordinat_lng'] as num?)?.toDouble(),
        ),
  ];
}

extension on String {
  String ifEmpty(String v) => isEmpty ? v : this;
}

String kebunGeoKey(int userId) => 'kebunmap:$userId';

Future<void> writeKebunGeo(DraftStore store, int userId, List<KebunGeo> k, String at) =>
    store.write(kebunGeoKey(userId), jsonEncode({'version': 1, 'at': at, 'kebun': [for (final x in k) x.toJson()]}));

Future<(List<KebunGeo>, String)> readKebunGeo(DraftStore store, int userId) async {
  try {
    final j = jsonDecode(await store.read(kebunGeoKey(userId)) ?? 'null');
    if (j is Map && j['version'] == 1 && j['kebun'] is List) {
      return ([for (final x in j['kebun'] as List) ?KebunGeo.fromJson(x)], '${j['at'] ?? ''}');
    }
  } catch (_) {/* rusak → kosong */}
  return (<KebunGeo>[], '');
}

// ---------------------------------------------------------------- geometri

/// Proyeksi lokal (m) di sekitar [lat0] — cukup akurat untuk jarak < puluhan km.
(double, double) _xy(double lat, double lng, double lat0) {
  const r = 6371008.8;
  return (lng * math.pi / 180 * r * math.cos(lat0 * math.pi / 180), lat * math.pi / 180 * r);
}

/// Kebun lain yang overlap dengan [ring] ([lng, lat], owner 2026-11-09:
/// overlap = peringatan + perlu review, tidak memblokir; sama dengan baseline import
/// "Geometry overlaps existing Kebun" → Needs review). Luas overlap diperkirakan
/// dengan sampling grid di irisan kotak; < [minM2] dianggap sekadar bersinggungan.
List<({KebunGeo kebun, double m2})> polygonOverlaps(List<List<double>> ring, Iterable<KebunGeo> all,
    {String excludeId = '', double minM2 = 10, int grid = 48}) {
  if (ring.length < 3) return const [];
  var s = 90.0, n = -90.0, w = 180.0, e = -180.0;
  for (final p in ring) {
    s = math.min(s, p[1]); n = math.max(n, p[1]); w = math.min(w, p[0]); e = math.max(e, p[0]);
  }
  final out = <({KebunGeo kebun, double m2})>[];
  for (final k in all) {
    final b = k.bounds;
    if (k.id == excludeId || !k.hasPolygon || b == null) continue;
    final ss = math.max(s, b.$1), ww = math.max(w, b.$2), nn = math.min(n, b.$3), ee = math.min(e, b.$4);
    if (ss >= nn || ww >= ee) continue;
    final a0 = _xy(ss, ww, ss), a1 = _xy(nn, ee, ss);
    final cell = (a1.$1 - a0.$1).abs() * (a1.$2 - a0.$2).abs() / (grid * grid);
    var hit = 0;
    for (var i = 0; i < grid; i++) {
      final lat = ss + (nn - ss) * (i + 0.5) / grid;
      for (var j = 0; j < grid; j++) {
        final lng = ww + (ee - ww) * (j + 0.5) / grid;
        if (pointInRing(lat, lng, ring) && k.rings.any((r) => pointInRing(lat, lng, r))) hit++;
      }
    }
    final m2 = hit * cell;
    if (m2 >= minM2) out.add((kebun: k, m2: m2));
  }
  out.sort((a, b) => b.m2.compareTo(a.m2));
  return out;
}

String fmtM2(double m2) => m2 >= 1000 ? '${(m2 / 10000).toStringAsFixed(2)} ha' : '${m2.round()} m²';

/// Teks singkat, mis. "KBN-0012 ±120 m² (8%), KBN-0013 ±0.02 ha (1%)"; persen = bagian dari polygon
/// yang sedang digambar ([areaM2]).
String overlapLabel(List<({KebunGeo kebun, double m2})> o, {double? areaM2}) => [
      for (final x in o) '${x.kebun.code.isEmpty ? 'kebun lain' : x.kebun.code} ±${fmtM2(x.m2)}'
          '${areaM2 != null && areaM2 > 0 ? ' (${(x.m2 / areaM2 * 100).clamp(0, 100).round()}%)' : ''}'
    ].join(', ');

/// Bentuk payload `kebun.overlap` (diperiksa reviewer).
List<Map<String, dynamic>> overlapJson(List<({KebunGeo kebun, double m2})> o) =>
    [for (final x in o) {'kebun_id': x.kebun.id, 'kode_kebun': x.kebun.code, 'm2': x.m2.round()}];

bool pointInRing(double lat, double lng, List<List<double>> ring) {
  var inside = false;
  for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    final xi = ring[i][0], yi = ring[i][1], xj = ring[j][0], yj = ring[j][1];
    if ((yi > lat) != (yj > lat) && lng < (xj - xi) * (lat - yi) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}

/// Jarak titik ke kebun (m): 0 bila di dalam polygon; jarak ke tepi terdekat;
/// kebun tanpa polygon → jarak ke titik kebun; null bila tidak ada geometri.
double? distanceToKebun(double lat, double lng, KebunGeo k) {
  if (k.rings.isEmpty) {
    if (k.lat == null || k.lng == null) return null;
    final a = _xy(lat, lng, lat), b = _xy(k.lat!, k.lng!, lat);
    return math.sqrt(math.pow(a.$1 - b.$1, 2) + math.pow(a.$2 - b.$2, 2));
  }
  var best = double.infinity;
  final p = _xy(lat, lng, lat);
  for (final ring in k.rings) {
    if (pointInRing(lat, lng, ring)) return 0;
    for (var i = 0; i < ring.length; i++) {
      final a = _xy(ring[i][1], ring[i][0], lat), b = _xy(ring[(i + 1) % ring.length][1], ring[(i + 1) % ring.length][0], lat);
      final dx = b.$1 - a.$1, dy = b.$2 - a.$2, l2 = dx * dx + dy * dy;
      final t = l2 == 0 ? 0.0 : (((p.$1 - a.$1) * dx + (p.$2 - a.$2) * dy) / l2).clamp(0.0, 1.0);
      final ex = a.$1 + t * dx - p.$1, ey = a.$2 + t * dy - p.$2;
      best = math.min(best, math.sqrt(ex * ex + ey * ey));
    }
  }
  return best;
}

// ---------------------------------------------------------------- cek lokasi

/// Nilai `geo_check` di draft & payload. Kunci:
/// status, lat, lng, acc_m, mocked, dist_m, tol_m, kebun_id, kebun_code, boundary, at, err.
Map<String, dynamic> evaluateGeo({required GpsFix? fix, String err = '', required List<KebunGeo> targets,
    required DateTime now}) {
  final at = now.toUtc().toIso8601String();
  if (fix == null) return {'status': geoNoGps, 'at': at, 'err': err};
  final base = <String, dynamic>{
    'lat': double.parse(fix.lat.toStringAsFixed(7)), 'lng': double.parse(fix.lng.toStringAsFixed(7)),
    'acc_m': fix.accuracyM.round(), 'mocked': fix.mocked, 'at': at,
  };
  KebunGeo? near;
  double? dist;
  for (final k in targets) {
    final d = distanceToKebun(fix.lat, fix.lng, k);
    if (d != null && (dist == null || d < dist)) { dist = d; near = k; }
  }
  final tol = math.min(geoBaseTolM + fix.accuracyM, geoMaxTolM);
  if (near != null) {
    base.addAll({'dist_m': dist!.round(), 'tol_m': tol.round(), 'kebun_id': near.id, 'kebun_code': near.code,
        'boundary': near.hasPolygon});
  }
  final String status;
  if (fix.mocked) {
    status = geoMocked;
  } else if (near == null) {
    status = geoNoBoundary;
  } else if (fix.accuracyM > geoMaxAccM) {
    status = geoLowAcc;
  } else {
    status = dist! <= tol ? geoOnSite : geoOffSite;
  }
  return {'status': status, ...base};
}

int _rank(Map<String, dynamic>? g) => switch (g?['status']) {
  geoOnSite => 0, geoOffSite => 1, geoLowAcc => 2, geoNoBoundary => 3, geoNoGps => 4, geoMocked => 5, _ => 9,
};

/// Simpan bukti terbaik: lokasi palsu tidak pernah tertimpa (tetap ketahuan);
/// selain itu ON_SITE > OFF_SITE (jarak terdekat) > akurasi rendah > tanpa GPS.
Map<String, dynamic>? mergeGeo(Map<String, dynamic>? old, Map<String, dynamic>? neu) {
  if (neu == null) return old;
  if (old == null) return {...neu, 'n': 1};
  final n = ((old['n'] as num?)?.toInt() ?? 1) + 1;
  if (old['status'] == geoMocked) return {...old, 'n': n};
  if (neu['status'] == geoMocked) return {...neu, 'n': n};
  final ro = _rank(old), rn = _rank(neu);
  final better = rn < ro || (rn == ro && ((neu['dist_m'] as num?) ?? 1e9) < ((old['dist_m'] as num?) ?? 1e9));
  return {...(better ? neu : old), 'n': n};
}

/// Ambil GPS lalu nilai terhadap kebun [kebunIds] (dari peta kebun tersimpan).
Future<Map<String, dynamic>> captureGeo(LocationSource? loc, DraftStore store, int userId, List<String> kebunIds,
    {DateTime Function()? now}) async {
  final (all, _) = await readKebunGeo(store, userId);
  final targets = [for (final k in all) if (kebunIds.contains(k.id)) k];
  GpsFix? fix;
  var err = '';
  try {
    fix = await (loc ?? fieldLocation).current();
  } on LocationUnavailable catch (e) {
    err = e.message;
  } catch (e) {
    err = 'Lokasi tidak didapat';
  }
  return evaluateGeo(fix: fix, err: err, targets: targets, now: (now ?? DateTime.now)());
}

/// Teks singkat untuk petugas (tidak menghalangi kirim).
({String text, bool ok}) geoLabel(Map<String, dynamic>? g) {
  if (g == null) return (text: 'Lokasi belum dicek', ok: false);
  final d = g['dist_m'], a = g['acc_m'];
  return switch (g['status']) {
    geoOnSite => (text: d == 0 ? 'Lokasi: di dalam kebun' : 'Lokasi: di kebun (±$d m dari batas)', ok: true),
    geoOffSite => (text: 'Lokasi: di luar kebun, ±$d m dari batas · ditandai untuk review', ok: false),
    geoLowAcc => (text: 'Lokasi: akurasi GPS rendah (±$a m) · ditandai untuk review', ok: false),
    geoMocked => (text: 'Lokasi palsu terdeteksi · ditandai untuk review', ok: false),
    geoNoBoundary => (text: 'Lokasi tercatat · kebun belum punya titik/batas di HP', ok: false),
    _ => (text: 'Lokasi tidak didapat${(g['err'] ?? '') == '' ? '' : ' (${g['err']})'} · ditandai untuk review', ok: false),
  };
}
