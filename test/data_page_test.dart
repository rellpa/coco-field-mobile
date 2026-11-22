import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coco/data_page.dart';
import 'package:coco/dop.dart';
import 'package:coco/gap.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/offline_map.dart';
import 'package:coco/server.dart' show SessionUser;
import 'package:coco/session.dart' show BootstrapData;

class MemStore implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async {
    v[o] = s;
  }
}

const me = SessionUser(id: 7, username: 'wiwin', nickname: 'Wiwin Kurnia', roles: ['plantpemandu']);
final _now = DateTime(2026, 11, 16, 9, 15);

BootstrapData boot({int petani = 0, int kebun = 0, int kampung = 0, String fetchedAt = '2026-10-01T08:00:00Z'}) =>
    BootstrapData(
      userId: me.id,
      fetchedAt: fetchedAt,
      kampung: [for (var i = 0; i < kampung; i++) {'id': 'kp$i'}],
      jenisLahan: const [],
      petani: [for (var i = 0; i < petani; i++) {'id': 'p$i'}],
      kebun: [for (var i = 0; i < kebun; i++) {'id': 'b$i'}],
    );

DopTask task(String id, String code, String day) => DopTask(
  id: id,
  code: code,
  tanggal: day,
  activityType: 'MONEV',
  status: 'OPEN',
  assigneeId: me.id,
  kebunIds: const ['k1'],
);

GapDraft gapDraft() => GapDraft(kebunId: 'b1', kebunLabel: 'Kebun 1', scope: 's', packageVersion: 1, configId: 'c');

Future<void> _pumpData(
  WidgetTester tester,
  MemStore store, {
  SessionUser? user,
  BootstrapData? data,
  VoidCallback? onSync,
  VoidCallback? onFlush,
  bool syncing = false,
}) async {
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: DataPage(
        owner: 'fx',
        store: store,
        user: user,
        data: data,
        onSync: onSync,
        onFlush: onFlush,
        syncing: syncing,
        now: _now,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

String _valueOf(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(Key(key))).data!;

void main() {
  testWidgets('ringkasan: Terakhir diperbarui dari data.fetchedAt + Perbarui memanggil onSync', (tester) async {
    var synced = false;
    await _pumpData(tester, MemStore(), user: me, data: boot(fetchedAt: '2026-10-01T08:00:00Z'), onSync: () => synced = true);

    final updated = _valueOf(tester, 'dataUpdated');
    expect(updated, startsWith('Terakhir diperbarui: '));
    expect(updated, isNot(contains('Belum pernah')), reason: 'nilai berasal dari fetchedAt');

    await tester.tap(find.byKey(const Key('dataRefresh')));
    await tester.pumpAndSettle();
    expect(synced, isTrue);
  });

  testWidgets('ringkasan: tanpa data tertulis Belum pernah; tombol disabled saat syncing', (tester) async {
    await _pumpData(tester, MemStore(), user: me, syncing: true);
    expect(find.text('Terakhir diperbarui: Belum pernah'), findsOneWidget);
    expect(find.text('Memperbarui...'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('dataRefresh'))).onPressed, isNull);
  });

  testWidgets('data pokok kosong -> tiap baris "belum ada"', (tester) async {
    await _pumpData(tester, MemStore(), user: me);
    for (final k in ['dataRow_petani', 'dataRow_kebun', 'dataRow_kampung', 'dataRow_agenda', 'dataRow_pengajuan', 'dataRow_gap']) {
      expect(_valueOf(tester, k), 'belum ada', reason: k);
    }
  });

  testWidgets('data pokok terisi -> jumlah tersimpan benar (pengajuan + tugas + gap)', (tester) async {
    final store = MemStore();
    store.v['fx'] = jsonEncode({'drafts': [{}, {}]});
    store.v['gap:fx'] = encodeGapDrafts([gapDraft(), gapDraft()]);
    await DopStore(store, me.id).writeTasks([task('t1', 'DOP-001', '2026-11-16'), task('t2', 'DOP-002', '2026-11-16')], 'at');
    await _pumpData(tester, store, user: me);

    expect(_valueOf(tester, 'dataRow_pengajuan'), '2 tersimpan');
    expect(_valueOf(tester, 'dataRow_agenda'), '2 tersimpan');
    expect(_valueOf(tester, 'dataRow_gap'), '2 tersimpan');
    expect(_valueOf(tester, 'dataRow_petani'), 'belum ada', reason: 'data server tidak diisi di tes ini');
  });

  testWidgets('tugas & kiriman: antrean dihitung + Kirim sekarang memanggil onFlush', (tester) async {
    final store = MemStore();
    final t = task('t1', 'DOP-001', '2026-11-16');
    await DopStore(store, me.id).writeQueue([
      DopAction.create(kind: 'DOP_DONE', t: t, text: 'a'),
      DopAction.create(kind: 'DOP_REASON', t: t, text: 'b'),
    ]);
    var flushed = false;
    await _pumpData(tester, store, user: me, onFlush: () => flushed = true);

    expect(_valueOf(tester, 'dataQueue'), '2');
    await tester.tap(find.byKey(const Key('dataQueueSend')));
    await tester.pumpAndSettle();
    expect(flushed, isTrue);
  });

  testWidgets('peta offline: wilayah tampil; hapus lewat dialog (batal ≠ hapus, konfirmasi hapus)', (tester) async {
    final store = MemStore();
    await writeSavedMapArea(store, me.id, const SavedMapArea(id: 'a1', name: 'Kebun A', tiles: 120));
    await _pumpData(tester, store, user: me);

    expect(find.byKey(const Key('dataMapArea_0')), findsOneWidget);
    expect(find.textContaining('120 tile'), findsOneWidget);

    // Batal: dialog tertutup, wilayah tetap ada.
    await tester.ensureVisible(find.byKey(const Key('dataMapDelete_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dataMapDelete_0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dataMapDeleteConfirm')), findsOneWidget);
    await tester.tap(find.byKey(const Key('dataMapDeleteCancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dataMapDeleteConfirm')), findsNothing);
    expect(find.byKey(const Key('dataMapArea_0')), findsOneWidget, reason: 'batal tidak menghapus');

    // Konfirmasi: wilayah hilang.
    await tester.tap(find.byKey(const Key('dataMapDelete_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dataMapDeleteConfirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dataMapArea_0')), findsNothing);
    expect(find.text('Belum ada peta tersimpan'), findsOneWidget);
  });
}
