import 'package:coco/home_page.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/offline_map.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Mem implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String k) async => v[k];
  @override
  Future<void> write(String k, String s) async => v[k] = s;
}

final _petani = [
  {'id': 1, 'latitude': 2.15, 'longitude': 117.5},
  {'id': 2, 'latitude': 2.1501, 'longitude': 117.5001}, // hampir sama → potongan dibagi
  {'id': 3, 'latitude': null, 'longitude': null},
  {'id': 4, 'latitude': 0, 'longitude': 0},
];

void main() {
  test('potongan sekitar titik: tanpa duplikat, zoom 13–17, titik kosong/0 diabaikan', () {
    expect(petaniPoints(_petani).length, 2);
    final t = tilesAroundPoints(petaniPoints(_petani));
    expect(t.map(tileId).toSet().length, t.length);
    expect(t.map((e) => e.z).toSet(), {13, 14, 15, 16, 17});
    expect(t.length, lessThan(40));
    expect(fmtTileSize(3750), '±44 MB');
    expect(fmtTileSize(10), '< 1 MB');
  });

  test('unduh mencatat potongan tersimpan; sinkron berikutnya hanya sisa', () async {
    final store = _Mem();
    var calls = 0;
    final m = OfflineMapController(store: store, userId: 7, saver: (t) async { calls++; return t.z != 17; });
    final first = await m.missingFor(_petani);
    await m.run(first);
    expect(calls, first.length);
    expect(m.failed, greaterThan(0));
    expect(m.lastResult, contains('sebagian'));
    // controller baru (app dibuka ulang) membaca catatan dari store
    final m2 = OfflineMapController(store: store, userId: 7, saver: (_) async => true);
    final again = await m2.missingFor(_petani);
    expect(again.every((t) => t.z == 17), isTrue, reason: 'hanya yang gagal ditawarkan lagi');
    await m2.run(again);
    expect(await m2.missingFor(_petani), isEmpty);
    expect(m2.lastResult, contains('tersimpan'));
  });

  test('hentikan: berhenti dan sisanya tetap ditawarkan', () async {
    final m = OfflineMapController(store: _Mem(), userId: 1, saver: (_) async {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      return true;
    });
    final all = await m.missingFor(_petani);
    final f = m.run(all);
    m.stop();
    await f;
    expect(m.done, lessThan(all.length));
    expect(m.lastResult, contains('dihentikan'));
    expect((await m.missingFor(_petani)).length, all.length - m.done);
  });

  testWidgets('status unduh di beranda + tombol Hentikan', (t) async {
    final m = OfflineMapController(store: _Mem(), userId: 1, saver: (_) async => true)
      ..running = true
      ..total = 100
      ..done = 40;
    await t.pumpWidget(MaterialApp(home: HomePage(owner: 'x', store: _Mem(), offlineMap: m)));
    await t.pump();
    expect(find.text('Menyimpan peta offline 40/100'), findsOneWidget);
    await t.tap(find.byKey(const Key('mapStop')));
    await t.pump();
  });

}
