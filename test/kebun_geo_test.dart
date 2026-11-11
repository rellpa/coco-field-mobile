import 'dart:convert';

import 'package:coco/kebun_geo.dart';
import 'package:coco/kebun_map_page.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/offline_map.dart';
import 'package:coco/polygon_editor.dart';
import 'package:coco/tile_cache.dart';
import 'package:flutter_test/flutter_test.dart';

class _Mem implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String k) async => v[k];
  @override
  Future<void> write(String k, String s) async => v[k] = s;
}

class _Fix implements LocationSource {
  _Fix(this.f);
  final GpsFix f;
  @override
  Future<GpsFix> current() async => f;
}

// Kotak ±100 m di sekitar (2.15, 117.5).
const _lat = 2.15, _lng = 117.5, _d = 0.0009;
final _sq = KebunGeo(id: 'k1', code: 'KBN-1', petani: 'Budi', stream: 'PRESERVATION', kampungId: 'kp1', rings: [
  [[_lng - _d, _lat - _d], [_lng + _d, _lat - _d], [_lng + _d, _lat + _d], [_lng - _d, _lat + _d], [_lng - _d, _lat - _d]],
]);
const _pt = KebunGeo(id: 'k2', code: 'KBN-2', petani: '', stream: 'DEVELOPMENT', kampungId: 'kp1', rings: [], lat: 2.16, lng: 117.5);
final _now = DateTime.utc(2026, 11, 9, 2);
/// derajat lintang per meter
const _m = 1 / 111195.0;

Map<String, dynamic> _ev(double lat, double lng, {double acc = 8, bool mocked = false, List<KebunGeo>? t}) =>
    evaluateGeo(fix: GpsFix(lat, lng, acc, mocked: mocked), targets: t ?? [_sq], now: _now);

void main() {
  test('jarak: di dalam polygon 0, di luar = jarak ke tepi, titik tanpa polygon = jarak ke titik', () {
    expect(distanceToKebun(_lat, _lng, _sq), 0);
    final out = distanceToKebun(_lat + _d + 60 * _m, _lng, _sq)!;
    expect(out, closeTo(60, 1.5));
    expect(distanceToKebun(2.16 + 30 * _m, 117.5, _pt), closeTo(30, 1));
    expect(distanceToKebun(0, 0, const KebunGeo(id: 'x', code: '', petani: '', stream: '', kampungId: '', rings: [])), isNull);
  });

  test('toleransi: 50 m + akurasi, maks 100 m; akurasi > 50 m → LOW_ACCURACY; mock selalu MOCKED', () {
    expect(_ev(_lat, _lng)['status'], geoOnSite);
    expect(_ev(_lat, _lng)['dist_m'], 0);
    // 55 m di luar, akurasi 8 → toleransi 58 → masih di lokasi
    expect(_ev(_lat + _d + 55 * _m, _lng)['status'], geoOnSite);
    // 70 m di luar, akurasi 8 → toleransi 58 → di luar
    final off = _ev(_lat + _d + 70 * _m, _lng);
    expect(off['status'], geoOffSite);
    expect(off['dist_m'], closeTo(70, 2));
    expect(off['tol_m'], 58);
    expect(off['kebun_code'], 'KBN-1');
    // akurasi 40 → toleransi 90
    expect(_ev(_lat + _d + 85 * _m, _lng, acc: 40)['status'], geoOnSite);
    // batas atas 100 m walau akurasi 50
    expect(_ev(_lat + _d + 105 * _m, _lng, acc: 50)['status'], geoOffSite);
    expect(_ev(_lat + _d + 105 * _m, _lng, acc: 50)['tol_m'], 100);
    expect(_ev(_lat, _lng, acc: 60)['status'], geoLowAcc);
    expect(_ev(_lat, _lng, mocked: true)['status'], geoMocked);
    expect(_ev(_lat, _lng, t: [])['status'], geoNoBoundary);
    expect(evaluateGeo(fix: null, err: 'GPS mati', targets: [_sq], now: _now), {'status': geoNoGps, 'at': '2026-11-09T02:00:00.000Z', 'err': 'GPS mati'});
  });

  test('beberapa kebun (DOP): pakai yang terdekat', () {
    final g = _ev(2.16 + 20 * _m, 117.5, t: [_sq, _pt]);
    expect(g['kebun_id'], 'k2');
    expect(g['boundary'], false);
    expect(g['status'], geoOnSite);
  });

  test('merge: bukti terbaik disimpan, lokasi palsu tidak bisa tertimpa', () {
    final off = _ev(_lat + _d + 300 * _m, _lng), on = _ev(_lat, _lng), mock = _ev(_lat, _lng, mocked: true);
    final a = mergeGeo(mergeGeo(null, off), on)!;
    expect(a['status'], geoOnSite);
    expect(a['n'], 2);
    expect(mergeGeo(a, off)!['status'], geoOnSite);
    final m = mergeGeo(mergeGeo(a, mock), on)!;
    expect(m['status'], geoMocked);
    expect(m['n'], 4);
    final near = _ev(_lat + _d + 80 * _m, _lng);
    expect(mergeGeo(off, near)!['dist_m'], near['dist_m']);
  });

  test('captureGeo membaca peta kebun tersimpan; tanpa GPS tetap menghasilkan tanda', () async {
    final st = _Mem();
    await writeKebunGeo(st, 7, [_sq, _pt], '2026-11-09T10:00');
    final (back, at) = await readKebunGeo(st, 7);
    expect(back.map((k) => k.id), ['k1', 'k2']);
    expect(back.first.rings.single, hasLength(5));
    expect(at, '2026-11-09T10:00');
    final g = await captureGeo(_Fix(const GpsFix(_lat, _lng, 5)), st, 7, ['k1'], now: () => _now);
    expect(g['status'], geoOnSite);
    final n = await captureGeo(_Fix(const GpsFix(_lat, _lng, 5)), st, 7, ['zzz'], now: () => _now);
    expect(n['status'], geoNoBoundary);
    final x = await captureGeo(_NoLoc(), st, 7, ['k1'], now: () => _now);
    expect(x['status'], geoNoGps);
    expect(geoLabel(x).ok, isFalse);
    expect(geoLabel(g).text, 'Lokasi: di dalam kebun');
    expect((await readKebunGeo(st, 8)).$1, isEmpty, reason: 'per user');
    st.v[kebunGeoKey(7)] = '{rusak';
    expect((await readKebunGeo(st, 7)).$1, isEmpty);
  });

  test('overlap: kebun tetangga yang ditimpa disebut + luasnya; bersebelahan / jauh / dikecualikan tidak', () {
    // Kotak baru digeser setengah ke timur → overlap ±separuh _sq (≈ 200 m x 100 m).
    final half = [[_lng, _lat - _d], [_lng + 2 * _d, _lat - _d], [_lng + 2 * _d, _lat + _d], [_lng, _lat + _d], [_lng, _lat - _d]];
    final o = polygonOverlaps(half, [_sq, _pt]);
    expect(o.single.kebun.code, 'KBN-1');
    final want = (_d * 111195) * (2 * _d * 111195 * 0.99929); // lebar x tinggi (cos 2.15°)
    expect(o.single.m2, closeTo(want, want * 0.05));
    expect(overlapLabel(o), 'KBN-1 ±${fmtM2(o.single.m2)}');
    expect(overlapLabel(o, areaM2: o.single.m2 * 2), endsWith('(50%)'));
    expect(overlapJson(o).single, {'kebun_id': 'k1', 'kode_kebun': 'KBN-1', 'm2': o.single.m2.round()});
    // Berbatasan persis (sisi sama) → bukan overlap.
    final side = [[_lng + _d, _lat - _d], [_lng + 3 * _d, _lat - _d], [_lng + 3 * _d, _lat + _d], [_lng + _d, _lat + _d], [_lng + _d, _lat - _d]];
    expect(polygonOverlaps(side, [_sq]), isEmpty);
    expect(polygonOverlaps(half, [_sq], excludeId: 'k1'), isEmpty);
    final far = [for (final c in half) [c[0] + 0.01, c[1]]];
    expect(polygonOverlaps(far, [_sq]), isEmpty);
    // Kebun baru di dalam kebun lama (tanpa sisi berpotongan) tetap terdeteksi.
    final inner = [[_lng - _d / 2, _lat - _d / 2], [_lng + _d / 2, _lat - _d / 2], [_lng + _d / 2, _lat + _d / 2], [_lng - _d / 2, _lat + _d / 2], [_lng - _d / 2, _lat - _d / 2]];
    expect(polygonOverlaps(inner, [_sq]).single.kebun.id, 'k1');
  });

  test('outerRings: Polygon, MultiPolygon, Feature, FeatureCollection', () {
    const ring = [[117.5, 2.15], [117.501, 2.15], [117.501, 2.151], [117.5, 2.15]];
    expect(outerRings({'type': 'Polygon', 'coordinates': [ring]}), hasLength(1));
    expect(outerRings({'type': 'MultiPolygon', 'coordinates': [[ring], [ring]]}), hasLength(2));
    expect(outerRings({'type': 'Feature', 'geometry': {'type': 'Polygon', 'coordinates': [ring]}}), hasLength(1));
    expect(outerRings(jsonDecode(jsonEncode({'type': 'FeatureCollection', 'features': [
      {'type': 'Feature', 'geometry': {'type': 'Polygon', 'coordinates': [ring]}},
    ]}))), hasLength(1));
    expect(outerRings({'type': 'Point', 'coordinates': [1, 2]}), isEmpty);
    expect(outerRings(null), isEmpty);
  });

  test('cluster: dekat digabung, jauh terpisah; zoom ≥ 17 semua polygon; < 11 semua cluster', () {
    final a = KebunGeo(id: 'a', code: 'A', petani: '', stream: 'PRESERVATION', kampungId: '', rings: _sq.rings);
    final cl = clusterKebun([(a, const Offset(0, 0)), (_pt, const Offset(10, 0)), (_sq, const Offset(500, 0))]);
    expect(cl.map((c) => c.n).toList()..sort(), [1, 2]);
    Offset proj(dynamic p, double z) => Offset(p.longitude * 256 * (1 << z.toInt()) / 360, -p.latitude * 256 * (1 << z.toInt()) / 360);
    expect(splitKebun([_sq, _pt], 17, proj).cl, isEmpty);
    expect(splitKebun([_sq, _pt], 17, proj).poly, hasLength(2));
    expect(splitKebun([_sq, _pt], 8, proj).poly, isEmpty);
    // zoom 16: kotak 200 m ≈ 100+ px → polygon; titik k2 (1,1 km) terpisah, tanpa polygon → cluster 1
    final s16 = splitKebun([_sq, _pt], 16, proj);
    expect(s16.poly.map((k) => k.id), ['k1']);
    expect(s16.cl.single.members.single.id, 'k2');
  });

  test('offline: zoom 18 hanya kampung user + kotak kebun, titik lain sampai 17', () {
    final pet = [
      {'id': 1, 'latitude': 2.15, 'longitude': 117.5, 'kampung_id': 'kp1'},
      {'id': 2, 'latitude': 2.30, 'longitude': 117.7, 'kampung_id': 'kp2'},
    ];
    final none = offlinePlan(pet);
    expect(none.map((t) => t.z).toSet(), {13, 14, 15, 16, 17});
    final mine = offlinePlan(pet, kampungId: 'kp1');
    final z18 = mine.where((t) => t.z == 18).toList();
    expect(z18, isNotEmpty);
    // semua z18 berada di sekitar petani kp1 (bukan kp2)
    expect(z18.every((t) => (t.x - lngToTileX(117.5, 18)).abs() < 5), isTrue);
    final kb = offlinePlan(pet, kebun: [_sq]);
    final kz = kb.where((t) => t.z == 18).toList();
    // kotak 200 m + 100 m margin tiap sisi → ±400 m ≈ 3–4 tile z18 per sisi
    expect(kz.length, inInclusiveRange(9, 25));
    expect({for (final t in kb) '${t.z}/${t.x}/${t.y}'}.length, kb.length, reason: 'tanpa duplikat');
  });

  test('satelit saja: zoom tampil 20, foto asli sampai 18', () {
    expect(esriMaxZoom, 18);
    expect(mapMaxZoom, 20);
    final l = esriTileLayer();
    expect(l.urlTemplate, contains('World_Imagery'));
    expect(l.maxNativeZoom, 18);
  });
}

class _NoLoc implements LocationSource {
  @override
  Future<GpsFix> current() async => throw const LocationUnavailable('GPS mati · nyalakan lokasi di HP');
}
