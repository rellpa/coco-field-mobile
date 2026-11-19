// Aturan baru Sekolah Lapang (doc 151 K1/K2/K6/K7) yang harus diikuti mobile.
//
// Owner 2026-11-19: "karena ada beberapa perubahan aturan untuk Sekolah Lapang, mungkin kita bisa
// ubah juga untuk yg di mobile ini sesuai dengan aturan dan beberapa catatan-catatan baru."
//
// Yang dikunci di sini:
//   1. K1 — satu sesi boleh BANYAK modul. Draft lama (hanya `topicId`) tetap terbaca sebagai 1 modul.
//   2. K6 — modul dari stream lain boleh dipilih, tapi harus diperingatkan (tidak memblokir).
//   3. `topicId`/`topicLabel` tetap = modul PERTAMA, supaya `sl_event.topicId` dan W-SL-EV tidak berubah.
//   4. Payload membawa `topik_ids` untuk workflow apply, plus `topic_id` untuk kompatibilitas.
import 'package:coco/sl.dart';
import 'package:coco/sl_page.dart' show KModulePicker;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _dev = 's1';
const _rehab = 's2';

SlMaster _m() => SlMaster(
      fetchedAt: '2026-11-19T00:00:00Z',
      streams: const [
        SlStream(id: _dev, code: 'DEVELOPMENT', label: 'Development'),
        SlStream(id: _rehab, code: 'REHABILITATION', label: 'Rehabilitasi'),
      ],
      topics: const [
        SlTopic(id: 't-dev', code: 'DEV', label: 'Modul Development', streamId: _dev, sort: 1),
        SlTopic(id: 't-reh', code: 'REH', label: 'Modul Rehabilitasi', streamId: _rehab, sort: 1),
        SlTopic(id: 't-umum', code: 'UMUM', label: 'Buku Saku', sort: 0),
        SlTopic(id: 't-off', code: 'OFF', label: 'Modul Nonaktif', streamId: _dev, active: false),
      ],
      passing: 80,
      fac: const [SlFac(id: 'f1', name: 'Fajar')],
    );

SlDraft _d({List<String>? topicIds, List<String>? topicLabels, String topicId = '', String streamId = _dev}) =>
    SlDraft(id: 'd1', date: '2026-11-19', at: '2026-11-19T00:00:00Z', streamId: streamId,
        streamCode: streamId == _dev ? 'DEVELOPMENT' : 'REHABILITATION', topicId: topicId,
        topicIds: topicIds, topicLabels: topicLabels, kampung: 'Meraang');

void main() {
  group('K1 — banyak modul per sesi', () {
    test('bundleOwn = modul milik stream sendiri, modul umum tidak ikut', () {
      final own = _m().bundleOwn(_dev).map((t) => t.id).toList();
      expect(own, ['t-dev'], reason: 'modul umum dan modul nonaktif bukan bagian bundle stream');
    });

    test('bundleSet = modul stream + modul umum', () {
      final set = _m().bundleSet(_dev).map((t) => t.id).toSet();
      expect(set, {'t-dev', 't-umum'});
    });

    test('setModules menyimpan semua modul TAPI topicId = modul pertama', () {
      final d = _d();
      final m = _m();
      d.setModules([m.topics[0], m.topics[2]]);
      expect(d.topicIds, ['t-dev', 't-umum']);
      expect(d.topicLabels, ['Modul Development', 'Buku Saku']);
      expect(d.topicId, 't-dev', reason: 'sl_event.topicId & W-SL-EV tetap menunjuk satu modul');
      expect(d.topicLabel, 'Modul Development');
    });

    test('draft lama tanpa topicIds tetap terbaca sebagai satu modul', () {
      final d = _d(topicId: 't-dev');
      expect(d.modules, ['t-dev']);
    });

    test('json bolak-balik mempertahankan daftar modul', () {
      final d = _d();
      d.setModules([_m().topics[0], _m().topics[1]]);
      final back = SlDraft.fromJson(d.toJson())!;
      expect(back.modules, ['t-dev', 't-reh']);
      expect(back.topicId, 't-dev');
    });
  });

  group('K6 — modul stream lain diperingatkan, bukan ditolak', () {
    test('modul stream lain terdeteksi', () {
      final cross = _m().modulesCrossStream(['t-dev', 't-reh'], _dev);
      expect(cross.map((t) => t.id), ['t-reh']);
    });

    test('modul umum bukan modul lintas stream', () {
      expect(_m().modulesCrossStream(['t-umum'], _dev), isEmpty);
    });

    test('peringatan menyebut nama modul dan akibatnya ke kelulusan', () {
      final w = slModuleWarnings(cross: _m().modulesCrossStream(['t-reh'], _dev));
      expect(w, hasLength(1));
      expect(w.single, contains('Modul Rehabilitasi'));
      expect(w.single, contains('Kelulusan'));
    });

    test('tanpa modul lintas stream, tidak ada peringatan', () {
      expect(slModuleWarnings(cross: const []), isEmpty);
    });

    test('modul lintas stream TIDAK memblokir validasi', () {
      final e = slValidate(date: '2026-11-19', streamId: _dev, topicId: 't-reh', topicIds: ['t-reh'],
          kampung: 'Meraang', facIds: const ['f1'], passing: 80,
          parts: [SlPart(kebunId: 'k1', petaniId: 'p1', code: 'KBN-1', petaniName: 'Budi',
              kampung: 'X', stream: 'DEVELOPMENT', att: 'PRESENT', pre: 60, post: 90)],
          nFiles: 1, today: '2026-11-19');
      expect(e, isEmpty, reason: 'K6: web hanya memperingatkan, server juga tidak menolak');
    });
  });

  group('Validasi dengan daftar modul', () {
    test('topicId kosong tapi topicIds ada = lolos syarat topik', () {
      final e = slValidate(date: '2026-11-19', streamId: _dev, topicId: '', topicIds: ['t-dev'],
          kampung: 'Meraang', facIds: const ['f1'], passing: 80,
          parts: [SlPart(kebunId: 'k1', petaniId: 'p1', code: 'KBN-1', petaniName: 'Budi',
              kampung: 'X', stream: 'DEVELOPMENT', att: 'PRESENT', pre: 60, post: 90)],
          nFiles: 1, today: '2026-11-19');
      expect(e, isEmpty);
    });

    test('tanpa modul sama sekali tetap ditolak', () {
      final e = slValidate(date: '2026-11-19', streamId: _dev, topicId: '', topicIds: const [],
          kampung: 'Meraang', facIds: const ['f1'], passing: 80,
          parts: [SlPart(kebunId: 'k1', petaniId: 'p1', code: 'KBN-1', petaniName: 'Budi',
              kampung: 'X', stream: 'DEVELOPMENT', att: 'PRESENT', pre: 60, post: 90)],
          nFiles: 1, today: '2026-11-19');
      expect(e, contains('Topik wajib dipilih.'));
    });
  });

  group('Payload untuk workflow apply', () {
    test('membawa topik_ids + topic_id modul pertama', () {
      final d = _d();
      d.setModules([_m().topics[1], _m().topics[2]]);
      final p = d.payload(const {}, userId: 7, username: 'pp');
      expect(p['topik_ids'], ['t-reh', 't-umum']);
      expect(p['topik_labels'], ['Modul Rehabilitasi', 'Buku Saku']);
      expect(p['topic_id'], 't-reh', reason: 'kompatibilitas W-SL-EV');
      expect(p['kind'], 'SL');
    });
  });

  group('Pemilih modul (widget)', () {
    Future<void> pump(WidgetTester t, SlDraft d, SlMaster m, ValueChanged<List<String>> onChanged,
        {bool locked = false}) =>
        t.pumpWidget(MaterialApp(home: Scaffold(body: KModulePicker(
          picked: d.modules, streamId: d.streamId, topics: m.topicsFor(d.streamId, keepIds: d.modules.toSet()),
          onChanged: onChanged, locked: locked))));

    testWidgets('modul ditambah lewat sheet, chip tampil di form', (t) async {
      List<String>? got;
      final d = _d();
      await pump(t, d, _m(), (v) => got = v);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('slModEmpty')), findsOneWidget, reason: 'belum ada modul dipilih');

      await t.tap(find.byKey(const Key('slAddMod')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('slMod-t-dev')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('slModDone')));
      await t.pumpAndSettle();
      expect(got, ['t-dev']);
    });

    testWidgets('modul terpilih jadi chip dan bisa dihapus per chip', (t) async {
      List<String>? got;
      final d = _d(topicIds: ['t-dev', 't-umum']);
      await pump(t, d, _m(), (v) => got = v);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('slModChip-t-dev')), findsOneWidget);
      expect(find.byKey(const Key('slModChip-t-umum')), findsOneWidget);

      await t.tap(find.descendant(of: find.byKey(const Key('slModChip-t-dev')),
          matching: find.byType(Icon)).first);
      expect(got, ['t-umum']);
    });

    testWidgets('modul nonaktif tidak ditawarkan', (t) async {
      final d = _d();
      await pump(t, d, _m(), (_) {});
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('slAddMod')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('slMod-t-off')), findsNothing);
    });

    testWidgets('modul stream lain ditandai "stream lain"', (t) async {
      final d = _d(topicIds: ['t-reh']);
      await pump(t, d, _m(), (_) {});
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('slAddMod')));
      await t.pumpAndSettle();
      expect(find.text('stream lain'), findsOneWidget);
    });

    testWidgets('terkunci: tidak ada tombol tambah, chip tanpa tombol hapus', (t) async {
      final d = _d(topicIds: ['t-dev']);
      await pump(t, d, _m(), (_) {}, locked: true);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('slAddMod')), findsNothing);
      expect(find.byKey(const Key('slModChip-t-dev')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('slModChip-t-dev')),
          matching: find.byType(Icon)), findsNothing);
    });
  });
}
