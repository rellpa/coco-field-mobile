import 'dart:typed_data';

import 'package:coco/evidence.dart';
import 'package:coco/monev.dart';
import 'package:coco/monev_dev.dart';
import 'package:coco/monev_dev_page.dart';
import 'package:coco/polygon_editor.dart' show GpsFix, LocationSource;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Ev implements EvidenceStore {
  @override
  Future<void> put(String d, EvidenceFile f, Uint8List b) async {}
  @override
  Future<Uint8List?> read(String d, EvidenceFile f) async => null;
  @override
  Future<void> prune(String d, Set<String> keep) async {}
  @override
  Future<void> removeOrphans(Set<String> live) async {}
}

class _Loc implements LocationSource {
  _Loc(this.lat, this.lng);
  final double lat, lng;
  @override
  Future<GpsFix> current() async => GpsFix(lat, lng, 5);
}

/// Polygon 0.001° di sekitar titik awal (cukup untuk uji di dalam / di luar).
const _geo = {
  'type': 'Polygon',
  'coordinates': [
    [
      [117.4900, 2.1500], [117.5000, 2.1500], [117.5000, 2.1600], [117.4900, 2.1600], [117.4900, 2.1500],
    ]
  ],
};

MonevDraft _draft(List<List<double>> pts) => MonevDraft(
      id: 'b6f0a4c2-1d2a-4c3b-9e8f-7a6b5c4d3e01', kebunId: 'kb-d', kebunLabel: 'KBN-0200 · Ani',
      stream: 'DEVELOPMENT', date: '2026-11-05', sections: {'lt'},
      lt: LtDraft(date: '2026-11-05', n: 30, pts: pts),
    );

/// Wadah uji: onChanged menjalankan perubahan + setState seperti MonevPage.
class _Host extends StatefulWidget {
  const _Host({required this.draft, required this.ro, required this.loc});
  final MonevDraft draft;
  final bool ro;
  final LocationSource loc;
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  @override
  Widget build(BuildContext context) => Scaffold(body: SingleChildScrollView(child: DevSections(
        draft: widget.draft, meta: DevMeta(geo: _geo.cast<String, dynamic>()), today: '2026-11-05', errs: const {},
        ro: widget.ro, onChanged: (f) => setState(f), addFiles: (get, put, {required camera, required max}) async {},
        evidenceStore: _Ev(), location: widget.loc, showTiles: false, only: 'lt',
      )));
}

Future<void> _pump(WidgetTester tester, MonevDraft d, {bool ro = false, LocationSource? loc}) async {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: _Host(draft: d, ro: ro, loc: loc ?? _Loc(2.1559, 117.4986))));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('daftar titik LT: 10 per halaman, nomor global, koordinat baca-saja', (tester) async {
    final pts = [
      for (var i = 0; i < 23; i++) [117.4930 + i * 0.0001, 2.1530 + i * 0.0001],
    ];
    final d = _draft(pts);
    await _pump(tester, d);
    // halaman 1: titik 1–10
    expect(find.byKey(const Key('monevLtPtList')), findsOneWidget);
    expect(find.text('1–10 dari 23'), findsOneWidget);
    expect(find.text('1/3'), findsOneWidget);
    expect(find.byKey(const Key('monevLtPtDel_0')), findsOneWidget);
    expect(find.byKey(const Key('monevLtPtDel_10')), findsNothing);
    // koordinat hanya tampilan (bukan input): baris = teks lintang + bujur
    expect(find.text('2.153000   117.493000'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('monevLtPtList')), matching: find.byType(TextFormField)), findsNothing);
    // halaman 2
    await tester.tap(find.byKey(const Key('monevLtPtNext')));
    await tester.pumpAndSettle();
    expect(find.text('11–20 dari 23'), findsOneWidget);
    expect(find.byKey(const Key('monevLtPtDel_10')), findsOneWidget);
    // halaman 3
    await tester.tap(find.byKey(const Key('monevLtPtNext')));
    await tester.pumpAndSettle();
    expect(find.text('21–23 dari 23'), findsOneWidget);
    expect(find.byKey(const Key('monevLtPtNext')), findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(const Key('monevLtPtNext'))).onPressed, isNull);
  });

  testWidgets('hapus titik: nomor menyesuaikan, halaman dijaga', (tester) async {
    final pts = [
      for (var i = 0; i < 12; i++) [117.4930 + i * 0.0001, 2.1530 + i * 0.0001],
    ];
    final d = _draft(pts);
    await _pump(tester, d);
    await tester.tap(find.byKey(const Key('monevLtPtNext')));
    await tester.pumpAndSettle();
    expect(find.text('11–12 dari 12'), findsOneWidget);
    await tester.tap(find.byKey(const Key('monevLtPtDel_10')));
    await tester.pumpAndSettle();
    expect(d.lt.pts.length, 11);
    expect(find.text('11–11 dari 11'), findsOneWidget);
    // hapus sampai 10 titik -> kembali 1 halaman
    await tester.tap(find.byKey(const Key('monevLtPtDel_10')));
    await tester.pumpAndSettle();
    expect(d.lt.pts.length, 10);
    expect(find.text('1–10 dari 10'), findsOneWidget);
    expect(find.text('1/1'), findsOneWidget);
  });

  testWidgets('GPS menambah titik berikutnya; titik di luar polygon bisa difilter', (tester) async {
    final d = _draft(const []);
    // titik pertama di dalam polygon, titik kedua di luar
    var call = 0;
    final loc = _Loc2(() => call++ == 0 ? const GpsFix(2.1559, 117.4986, 5) : const GpsFix(2.2000, 117.6000, 5));
    await _pump(tester, d, loc: loc);
    await tester.tap(find.byKey(const Key('monevLtGps')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('monevLtGps')));
    await tester.pumpAndSettle();
    expect(d.lt.pts.length, 2);
    expect(find.textContaining('2 / 30 titik'), findsOneWidget);
    expect(find.text('Di luar'), findsOneWidget);
    expect(find.text('Di dalam'), findsOneWidget);
    await tester.tap(find.byKey(const Key('monevLtPtFilter')));
    await tester.pumpAndSettle();
    expect(find.text('1–1 dari 1'), findsOneWidget);
    expect(find.text('Di dalam'), findsNothing);
  });

  testWidgets('read-only: tidak ada tombol hapus / GPS', (tester) async {
    final d = _draft(const [
      [117.4986, 2.1559],
    ]);
    await _pump(tester, d, ro: true);
    expect(find.byKey(const Key('monevLtGps')), findsNothing);
    expect(find.byKey(const Key('monevLtPtDel_0')), findsNothing);
    expect(find.byKey(const Key('monevLtPtClear')), findsNothing);
  });
}

/// GPS palsu berurutan.
class _Loc2 implements LocationSource {
  _Loc2(this.next);
  final GpsFix Function() next;
  @override
  Future<GpsFix> current() async => next();
}