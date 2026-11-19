import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:coco/main.dart';
import 'package:coco/polygon_editor.dart';
import 'package:coco/kebun_geo.dart' show KebunGeo;

import 'form_driver.dart';

class MemoryDraftStore implements DraftStore {
  final values = <String, String>{};
  @override Future<String?> read(String owner) async => values[owner];
  @override Future<void> write(String owner, String value) async { values[owner] = value; }
}

/// Returns queued fixes in order; throws when a message is queued.
class FakeLocation implements LocationSource {
  FakeLocation(this.queue);
  final List<Object> queue;
  int calls = 0;
  @override
  Future<GpsFix> current() async {
    calls++;
    final next = queue.removeAt(0);
    if (next is String) throw LocationUnavailable(next);
    return next as GpsFix;
  }
}

Future<void> pumpEditor(WidgetTester tester, {String input = '', LocationSource? loc}) async {
  await tester.pumpWidget(MaterialApp(
    home: PolygonEditorPage(
      initialInput: input,
      location: loc ?? FakeLocation([]),
      showTiles: false,
    ),
  ));
  await tester.pumpAndSettle();
}

String statusText(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('polygonStatus'))).data!;

void main() {
  group('konversi teks <-> titik', () {
    test('round-trip 7 desimal, lng,lat', () {
      final pts = [const LatLng(2.1234567, 117.7654321), const LatLng(2.2, 117.8)];
      final text = pointsToPolygonInput(pts);
      expect(text, '117.7654321,2.1234567\n117.8000000,2.2000000');
      expect(polygonInputToPoints(text), pts);
    });
    test('ring tertutup dibuka, baris rusak/di luar rentang dilewati', () {
      final pts = polygonInputToPoints('117,2\nabc\n118,2\n200,2\n118,3\n117,2');
      expect(pts, [const LatLng(2, 117), const LatLng(2, 118), const LatLng(3, 118)]);
    });
  });

  testWidgets('editor memuat titik draft lalu menampilkan luas', (tester) async {
    await pumpEditor(tester, input: '117.0,2.0\n117.001,2.0\n117.001,2.001\n117.0,2.001');
    expect(statusText(tester), '4 titik · 1.24 ha');
    expect(find.byType(Marker, skipOffstage: false), findsNothing); // Marker bukan widget
    expect(find.text('4'), findsOneWidget); // nomor titik
  });

  testWidgets('kurang dari 3 titik ditandai merah', (tester) async {
    await pumpEditor(tester, input: '117.0,2.0\n117.001,2.0');
    expect(statusText(tester), '2 titik · minimal 3 titik');
  });

  testWidgets('garis berpotongan ditandai perlu review', (tester) async {
    await pumpEditor(tester, input: '117.0,2.0\n117.002,2.001\n117.002,2.0\n117.0,2.002');
    expect(statusText(tester), contains('perlu review'));
  });

  testWidgets('tombol ke lokasi saya: titik biru tampil, tidak menambah titik polygon', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PolygonEditorView(
      input: '', onChanged: (_) {}, location: FakeLocation([const GpsFix(2.0, 117.0, 5)]), showTiles: false))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editorMe')), findsNothing);
    await tester.tap(find.byKey(const Key('editorLocateMe')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editorMe')), findsOneWidget);
    // Polygon opsional (owner 2026-11-19): titik "saya" tidak menambah titik polygon.
    expect(statusText(tester), 'Polygon opsional · belum ada titik');
  });

  testWidgets('menimpa kebun lain: disebut kode kebunnya + perlu review, tetap valid', (tester) async {
    const nb = KebunGeo(id: 'n1', code: 'KBN-0099', petani: 'Ani', stream: 'REHABILITATION', kampungId: '', rings: [
      [[117.0005, 2.0], [117.002, 2.0], [117.002, 2.001], [117.0005, 2.001], [117.0005, 2.0]],
    ]);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PolygonEditorView(
      input: '117.0,2.0\n117.001,2.0\n117.001,2.001\n117.0,2.001', onChanged: (_) {},
      location: FakeLocation([]), showTiles: false, neighbors: const [nb]))));
    await tester.pumpAndSettle();
    expect(statusText(tester), allOf(startsWith('4 titik · 1.24 ha'), contains('overlap dengan KBN-0099 ±0.62 ha (50%) · perlu review')));
    expect(find.byKey(const Key('overlapPill')), findsOneWidget);
    expect(find.text('overlap ±0.62 ha'), findsOneWidget);
    expect(find.textContaining('tumpang tindih'), findsNothing);
    expect(find.text('perlu review'), findsOneWidget);
  });

  testWidgets('ketuk peta menambah titik, undo menghapus titik terakhir', (tester) async {
    await pumpEditor(tester);
    expect(statusText(tester), 'Polygon opsional · belum ada titik');
    final map = find.byType(FlutterMap);
    final c = tester.getCenter(map);
    await tester.tapAt(c);
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    await tester.tapAt(c + const Offset(60, 0));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    await tester.tapAt(c + const Offset(60, 60));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(statusText(tester), startsWith('3 titik · '));
    expect(statusText(tester), contains(' ha'));
    await tester.tap(find.byKey(const Key('undoPoint')));
    await tester.pumpAndSettle();
    expect(statusText(tester), '2 titik · minimal 3 titik');
  });

  testWidgets('titik GPS: akurat, kurang akurat ditandai, error ditampilkan', (tester) async {
    final loc = FakeLocation([
      const GpsFix(2.0, 117.0, 4),
      const GpsFix(2.0, 117.001, 25),
      'Izin lokasi ditolak',
      const GpsFix(2.001, 117.001, 5),
    ]);
    await pumpEditor(tester, loc: loc);
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byKey(const Key('gpsPoint')));
      await tester.pumpAndSettle();
      if (i == 0) expect(find.text('Titik GPS ditambah · akurasi ±4 m'), findsOneWidget);
      if (i == 1) expect(find.textContaining('(kurang akurat)'), findsOneWidget);
      if (i == 2) expect(find.text('Izin lokasi ditolak'), findsOneWidget);
    }
    expect(loc.calls, 4);
    expect(statusText(tester), startsWith('3 titik · '));
    expect(find.text('1 titik GPS kurang akurat'), findsOneWidget);
  });

  testWidgets('hapus semua minta konfirmasi', (tester) async {
    await pumpEditor(tester, input: '117.0,2.0\n117.001,2.0\n117.001,2.001');
    await tester.tap(find.byKey(const Key('clearPoints')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(statusText(tester), startsWith('3 titik'));
    await tester.tap(find.byKey(const Key('clearPoints')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Hapus'));
    await tester.pumpAndSettle();
    expect(statusText(tester), 'Polygon opsional · belum ada titik');
  });

  testWidgets('langkah Batas: titik GPS langsung masuk draft lalu disimpan sebagai geometri', (tester) async {
    final store = MemoryDraftStore();
    final loc = FakeLocation([
      const GpsFix(2.0, 117.0, 3),
      const GpsFix(2.0, 117.001, 3),
      const GpsFix(2.001, 117.001, 3),
      const GpsFix(2.001, 117.0, 3),
    ]);
    await tester.pumpWidget(MaterialApp(
      home: AcquisitionDraftPage(owner: 'fixture', store: store, location: loc, mapTiles: false),
    ));
    await tester.pumpAndSettle();
    await goStep(tester, 2);
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byKey(const Key('gpsPoint')));
      await tester.pumpAndSettle();
    }
    expect(statusText(tester), '4 titik · 1.24 ha');
    await tester.tap(find.byKey(const Key('toggleCoords')));
    await tester.pumpAndSettle();
    expect(polygonText(tester),
        '117.0000000,2.0000000\n117.0010000,2.0000000\n117.0010000,2.0010000\n117.0000000,2.0010000');
    // stepper: Batas jadi centang
    expect(find.descendant(of: find.byKey(const Key('step-2')), matching: find.byIcon(Icons.check)), findsOneWidget);
    await saveForm(tester);
    expect(store.values['fixture'], contains('"polygon":[[117.0,2.0]'));
    expect(find.text('Luas polygon tersimpan: 1.24 ha'), findsOneWidget);
  });

  testWidgets('koordinat manual memuat ulang titik di peta', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: AcquisitionDraftPage(owner: 'fixture', store: MemoryDraftStore(),
          location: FakeLocation([]), mapTiles: false),
    ));
    await tester.pumpAndSettle();
    await setPolygon(tester, '117.0,2.0\n117.001,2.0\n117.001,2.001');
    expect(statusText(tester), startsWith('3 titik · '));
    await tester.tap(find.byKey(const Key('undoPoint')));
    await tester.pumpAndSettle();
    expect(polygonText(tester), '117.0000000,2.0000000\n117.0010000,2.0000000');
  });
}
