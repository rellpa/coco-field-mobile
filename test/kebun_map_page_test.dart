import 'package:coco/kebun_geo.dart';
import 'package:coco/kebun_map_page.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/polygon_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';

class _Mem implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String k) async => v[k];
  @override
  Future<void> write(String k, String s) async => v[k] = s;
}

class _Fix implements LocationSource {
  @override
  Future<GpsFix> current() async => const GpsFix(2.15, 117.5, 6);
}

KebunGeo _k(String id, double lat, double lng, String s) => KebunGeo(id: id, code: 'KBN-$id', petani: 'P$id', stream: s,
    kampungId: 'kp1', rings: [
      [[lng - 0.0005, lat - 0.0005], [lng + 0.0005, lat - 0.0005], [lng + 0.0005, lat + 0.0005], [lng - 0.0005, lat + 0.0005]],
    ]);

final opened = <Uri>[];

Future<_Mem> _pump(WidgetTester tester, List<KebunGeo> k) async {
  final st = _Mem();
  if (k.isNotEmpty) await writeKebunGeo(st, 7, k, '2026-11-09T10:00:00');
  await tester.pumpWidget(MaterialApp(home: KebunMapPage(store: st, userId: 7, kampungId: 'kp1', location: _Fix(), showTiles: false,
      kampungNames: const {'kp1': 'Suaran'}, openUrl: (u) async { opened.add(u); return true; })));
  await tester.pumpAndSettle();
  return st;
}

void main() {
  testWidgets('kosong: minta sinkron dulu', (tester) async {
    await _pump(tester, []);
    expect(find.byKey(const Key('kebunMapEmpty')), findsOneWidget);
  });

  testWidgets('boundary + filter stream + lokasi saya', (tester) async {
    await _pump(tester, [_k('1', 2.15, 117.5, 'PRESERVATION'), _k('2', 2.152, 117.5, 'DEVELOPMENT'), _k('3', 2.40, 117.9, 'REHABILITATION')]);
    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.byKey(const Key('stream_PRESERVATION')), findsOneWidget);
    expect(find.textContaining('Preservation · 1'), findsOneWidget);
    expect(find.textContaining('Data kebun per 2026-11-09 10:00'), findsOneWidget);
    // tampilan awal (fit semua kebun): ada cluster/polygon
    final polys = find.byType(PolygonLayer);
    expect(polys, findsOneWidget);
    await tester.tap(find.byKey(const Key('locateMe')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('myLocation')), findsOneWidget);
    expect(find.textContaining('Akurasi ±6 m'), findsOneWidget);
    // setelah zoom ke lokasi (≥17): kebun 1 jadi polygon berlabel
    expect(find.text('KBN-1'), findsOneWidget);
    // filter stream mematikan preservation
    await tester.tap(find.byKey(const Key('stream_PRESERVATION')));
    await tester.pumpAndSettle();
    expect(find.text('KBN-1'), findsNothing);
  });

  test('link Google Maps sama format web', () {
    expect(mapsLink(2.1, 117.5), 'https://www.google.com/maps?q=2.100000,117.500000');
    expect(compassDir(2.0, 117.0, 2.01, 117.0), 'utara');
    expect(compassDir(2.0, 117.0, 2.0, 116.99), 'barat');
    expect(fmtDist(1530), '1.5 km');
  });

  testWidgets('daftar kebun urut jarak → info: jarak, arah, luas, koordinat, salin & buka Maps', (tester) async {
    opened.clear();
    await _pump(tester, [_k('1', 2.15, 117.5, 'PRESERVATION'), _k('2', 2.16, 117.5, 'DEVELOPMENT'), _k('3', 2.40, 117.9, 'REHABILITATION')]);
    await tester.tap(find.byKey(const Key('kebunList')));
    await tester.pumpAndSettle();
    expect(find.text('3 kebun · urut dari yang terdekat · kampung saya'), findsOneWidget);
    final y1 = tester.getTopLeft(find.byKey(const Key('kebunRow_1'))).dy, y2 = tester.getTopLeft(find.byKey(const Key('kebunRow_2'))).dy;
    expect(y1 < y2, isTrue);
    expect(find.text('di sini'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('kebunQuery')), 'P2');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kebunRow_1')), findsNothing);
    await tester.tap(find.byKey(const Key('kebunRow_2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kebunInfo')), findsOneWidget);
    expect(find.textContaining('dari Anda, arah utara'), findsOneWidget);
    expect(find.text('Suaran'), findsOneWidget);
    expect(find.text('2.160000, 117.500000'), findsOneWidget);
    await tester.tap(find.byKey(const Key('openMaps')));
    await tester.pumpAndSettle();
    expect(opened.single.toString(), 'https://www.google.com/maps?q=2.160000,117.500000');
    await tester.tap(find.byKey(const Key('routeMaps')));
    await tester.pumpAndSettle();
    expect(opened.last.queryParameters['destination'], '2.160000,117.500000');
  });
}
