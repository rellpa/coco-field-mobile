import 'dart:convert';
import 'dart:typed_data';

import 'package:coco/evidence.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/server.dart' show SessionUser;
import 'package:coco/sl.dart';
import 'package:coco/sl_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async => v[o] = s;
}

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

SlPart _p(String kebun, String petani, {String att = 'PRESENT', num? pre = 60, num? post = 85,
    String stream = 'DEVELOPMENT', String name = 'Budi'}) =>
    SlPart(kebunId: kebun, petaniId: petani, code: 'KBN-$kebun', petaniName: name, kampung: 'Suka Maju',
        stream: stream, att: att, pre: pre, post: post);

SlMaster _master({num? passing = 80}) => SlMaster(
  fetchedAt: '2026-11-14T00:00:00Z',
  streams: const [SlStream(id: 's1', code: 'DEVELOPMENT', label: 'Development')],
  topics: const [
    SlTopic(id: 't1', code: 'OKULASI', label: 'Okulasi', streamId: 's1', sort: 2),
    SlTopic(id: 't2', code: 'SAMBUNG', label: 'Sambung pucuk', streamId: 's1', sort: 1),
    SlTopic(id: 't3', code: 'UMUM', label: 'Umum', sort: 0),
    SlTopic(id: 't4', code: 'OFF', label: 'Nonaktif', streamId: 's1', active: false),
  ],
  passing: passing,
  fac: const [SlFac(id: 'u9', name: 'Fajar')],
);

void main() {
  group('slValidate (port slValidate web, target SAVED)', () {
    test('form kosong: semua wajib dilaporkan', () {
      final e = slValidate(date: '', streamId: '', topicId: '', kampung: '', facIds: const [], passing: 80,
          parts: const [], nFiles: 0);
      expect(e, contains('Stream utama wajib dipilih.'));
      expect(e, contains('Topik wajib dipilih.'));
      expect(e, contains('Tanggal pelaksanaan wajib diisi.'));
      expect(e, contains('Kampung pelaksanaan wajib dipilih.'));
      expect(e, contains('Minimal 1 fasilitator wajib dipilih.'));
      expect(e, contains('Minimal 1 peserta wajib ada.'));
      expect(e, contains('Foto kegiatan wajib dilampirkan minimal 1.'));
    });

    test('batas lulus tidak terbaca diblokir', () {
      final e = slValidate(date: '2026-11-14', streamId: 's1', topicId: 't1', kampung: 'Suka Maju',
          facIds: const ['u1'], passing: null, parts: [_p('k1', 'p1')], nFiles: 1);
      expect(e, contains('Batas lulus aktif tidak terbaca (harus tepat 1). Hubungi admin.'));
    });

    test('tanggal setelah hari ini ditolak', () {
      final e = slValidate(date: '2026-11-20', streamId: 's1', topicId: 't1', kampung: 'Suka Maju',
          facIds: const ['u1'], passing: 80, parts: [_p('k1', 'p1')], nFiles: 1, today: '2026-11-14');
      expect(e, contains('Tanggal pelaksanaan tidak boleh setelah hari ini.'));
    });

    test('kehadiran wajib diisi', () {
      final e = slValidate(date: '2026-11-14', streamId: 's1', topicId: 't1', kampung: 'X', facIds: const ['u1'],
          passing: 80, parts: [_p('k1', 'p1', att: '', pre: null, post: null)], nFiles: 1, today: '2026-11-14');
      expect(e.any((x) => x.contains('kehadiran belum diisi')), isTrue);
    });

    test('tidak hadir tapi punya nilai ditolak', () {
      final e = slValidate(date: '2026-11-14', streamId: 's1', topicId: 't1', kampung: 'X', facIds: const ['u1'],
          passing: 80, parts: [_p('k1', 'p1', att: 'ABSENT', pre: 10, post: 90)], nFiles: 1);
      expect(e.any((x) => x.contains('tidak hadir tapi punya nilai')), isTrue);
    });

    test('nilai di luar 0-100 ditolak', () {
      final e = slValidate(date: '2026-11-14', streamId: 's1', topicId: 't1', kampung: 'X', facIds: const ['u1'],
          passing: 80, parts: [_p('k1', 'p1', pre: -1, post: 101)], nFiles: 1);
      expect(e.any((x) => x.contains('nilai harus 0–100')), isTrue);
    });

    test('lengkap = lolos', () {
      final e = slValidate(date: '2026-11-14', streamId: 's1', topicId: 't1', kampung: 'Suka Maju',
          facIds: const ['u1'], passing: 80, parts: [_p('k1', 'p1')], nFiles: 1, today: '2026-11-14');
      expect(e, isEmpty);
    });
  });

  group('slState / peringatan', () {
    test('status peserta', () {
      expect(_p('k1', 'p1', post: 80).state(80), 'FULFILLED');
      expect(_p('k1', 'p1', post: 79).state(80), 'NOT_PASSED');
      expect(_p('k1', 'p1', post: null).state(80), 'NO_POST_TEST');
      expect(_p('k1', 'p1', att: 'ABSENT', pre: null, post: null).state(80), 'NOT_PRESENT');
    });

    test('peringatan lintas stream + post < pre', () {
      final w = slWarnings(streamCode: 'DEVELOPMENT', parts: [
        _p('k1', 'p1', stream: 'PRESERVATION', pre: 90, post: 50),
      ]);
      expect(w.any((x) => x.contains('lintas stream')), isTrue);
      expect(w.any((x) => x.contains('lebih rendah dari pre-test')), isTrue);
    });
  });

  group('topik', () {
    test('filter stream, aktif, urut sort, keepId tetap muncul', () {
      final m = _master();
      final t = m.topicsFor('s1');
      expect([for (final x in t) x.id], ['t3', 't2', 't1']); // sort 0,1,2 — t4 nonaktif
      final keep = m.topicsFor('s1', keepId: 't4');
      expect(keep.any((x) => x.id == 't4'), isTrue);
    });
  });

  group('payload kind SL', () {
    test('kunci sesuai kontrak apply workflow', () {
      final d = SlDraft(id: 'sl-1', date: '2026-11-14', streamId: 's1', streamCode: 'DEVELOPMENT',
          topicId: 't1', topicLabel: 'Okulasi', kampung: ' Suka Maju ', notes: ' Materi okulasi ',
          facIds: const ['u1', 'u9'], facNames: const ['Saya', 'Fajar'], parts: [_p('k1', 'p1')],
          at: '2026-11-14T02:00:00Z');
      final f = EvidenceFile(id: 'ev1', name: 'foto.jpg', sizeBytes: 10, sha256: 'x', mime: 'image/jpeg',
          source: 'camera');
      d.files.add(f);
      final p = d.payload({'ev1': {'id': 'att-1'}}, userId: 7, username: 'pff.a');
      expect(p['kind'], 'SL');
      expect(p['client_submission_id'], 'sl-1');
      expect(p['tanggal'], '2026-11-14');
      expect(p['stream_code'], 'DEVELOPMENT');
      expect(p['topic_id'], 't1');
      expect(p['kampung'], 'Suka Maju');
      expect(p['catatan'], 'Materi okulasi');
      expect((p['fasilitator'] as List).length, 2);
      final ps = (p['peserta'] as List).cast<Map<String, dynamic>>();
      expect(ps.single['kebun_id'], 'k1');
      expect(ps.single['petani_id'], 'p1');
      expect(ps.single['hadir'], 'PRESENT');
      expect(ps.single['post'], 85);
      expect((p['lampiran'] as List).single, 'att-1');
      expect((p['submitted_by'] as Map)['id'], 7);
    });
  });

  group('SlStore', () {
    test('draft + master + kebun bolak-balik', () async {
      final st = _Store();
      final ms = SlStore(st, 3);
      final d = SlDraft(id: 'sl-1', date: '2026-11-14', streamId: 's1', topicId: 't1', parts: [_p('k1', 'p1')],
          at: '2026-11-14T02:00:00Z');
      await ms.write([d]);
      await ms.writeMaster(_master());
      await ms.writeKebun([const SlKebun(id: 'k1', code: 'KBN-1', petaniId: 'p1', petaniName: 'Budi',
          kampung: 'Suka Maju', stream: 'DEVELOPMENT')]);
      final d2 = (await ms.read()).single;
      expect(d2.topicId, 't1');
      expect(d2.parts.single.petaniId, 'p1');
      expect((await ms.readMaster())!.passing, 80);
      expect((await ms.readKebun()).single.stream, 'DEVELOPMENT');
    });

    test('json rusak tidak melempar', () async {
      final st = _Store()..v['sl:3'] = '{bukan json';
      expect(await SlStore(st, 3).read(), isEmpty);
    });
  });

  group('SlPage', () {
    Future<(SlPageState, _Store)> pump(WidgetTester w, {int parts = 0, String? date}) async {
      final st = _Store();
      final ms = SlStore(st, 3);
      await ms.writeMaster(_master());
      await ms.writeKebun([for (var i = 1; i <= 23; i++) SlKebun(id: 'k$i', code: 'KBN-$i',
          petaniId: 'p$i', petaniName: 'Petani $i', kampung: 'Suka Maju', stream: 'DEVELOPMENT')]);
      if (parts > 0) {
        final d = SlDraft(id: 'sl-x', date: '2026-11-14', streamId: 's1', streamCode: 'DEVELOPMENT',
            topicId: 't1', topicLabel: 'Okulasi', kampung: 'Suka Maju', facIds: const ['3'], facNames: const ['Saya'],
            parts: [for (var i = 1; i <= parts; i++) _p('k$i', 'p$i', name: 'Petani $i')],
            at: '2026-11-14T02:00:00Z');
        await ms.write([d]);
      }
      final key = GlobalKey<SlPageState>();
      await w.pumpWidget(MaterialApp(home: SlPage(key: key, store: st,
          user: const SessionUser(id: 3, username: 'pff.a', nickname: 'Saya', roles: ['plant_ff']),
          kampungs: const ['Suka Maju', 'Suka Duka'], now: () => DateTime(2026, 11, 14), date: date,
          evidenceStore: _Ev())));
      await w.pumpAndSettle();
      return (key.currentState!, st);
    }

    testWidgets('catat baru: form muncul dengan stream, peserta, dan kirim', (w) async {
      final (s, _) = await pump(w);
      await w.tap(find.byKey(const Key('slNew')));
      await w.pumpAndSettle();
      expect(s.debugDraft, isNotNull);
      expect(find.textContaining('Kegiatan'), findsWidgets);
      expect(find.textContaining('Fasilitator (1)'), findsWidgets);
      expect(find.byKey(const Key('slKirim')), findsOneWidget);
    });

    testWidgets('kirim tanpa peserta: pesan wajib muncul, draft tidak terkirim', (w) async {
      final (s, st) = await pump(w);
      await w.tap(find.byKey(const Key('slNew')));
      await w.pumpAndSettle();
      await w.tap(find.byKey(const Key('slKirim')));
      await w.pumpAndSettle();
      expect(find.textContaining('Minimal 1 peserta wajib ada.'), findsOneWidget);
      expect(s.debugDraft!.state, 'DRAFT');
      expect(st.v['sl:3'] ?? '', isEmpty);
    });

    testWidgets('tambah peserta lewat sheet, nomor urut + paginasi 10', (w) async {
      final (s, _) = await pump(w);
      await w.tap(find.byKey(const Key('slNew')));
      await w.pumpAndSettle();
      await w.tap(find.byKey(const Key('slAddPart')));
      await w.pumpAndSettle();
      expect(find.textContaining('Tambah peserta (23 kebun)'), findsOneWidget);
      await w.tap(find.byKey(const Key('slKebun_k1')));
      await w.pumpAndSettle();
      await w.tap(find.byKey(const Key('slKebunAdd')));
      await w.pumpAndSettle();
      expect(s.debugDraft!.parts.length, 1);
      expect(find.byKey(const Key('slPart_1')), findsOneWidget);
    });

    testWidgets('draft 23 peserta: halaman 1 menampilkan 10 + navigasi', (w) async {
      final (s, _) = await pump(w, parts: 23);
      await w.tap(find.byKey(const Key('slOpen_sl-x')));
      await w.pumpAndSettle();
      expect(s.debugDraft!.parts.length, 23);
      expect(find.byKey(const Key('slPart_10')), findsOneWidget);
      expect(find.byKey(const Key('slPart_11')), findsNothing);
      expect(find.text('1–10 dari 23'), findsOneWidget);
      await w.ensureVisible(find.byKey(const Key('slPtNext')));
      await w.pumpAndSettle();
      await w.tap(find.byKey(const Key('slPtNext')));
      await w.pumpAndSettle();
      expect(find.text('11–20 dari 23'), findsOneWidget);
      expect(find.byKey(const Key('slPart_11')), findsOneWidget);
    });

    testWidgets('hapus peserta menyesuaikan jumlah', (w) async {
      final (s, _) = await pump(w, parts: 3);
      await w.tap(find.byKey(const Key('slOpen_sl-x')));
      await w.pumpAndSettle();
      await w.tap(find.byKey(const Key('slPartDrop_2')));
      await w.pumpAndSettle();
      expect(s.debugDraft!.parts.length, 2);
      expect(find.byKey(const Key('slPart_3')), findsNothing);
    });

    testWidgets('tanggal dari task DOP dipakai kalau tidak di masa depan', (w) async {
      final (s, _) = await pump(w, date: '2026-11-10');
      await w.tap(find.byKey(const Key('slNew')));
      await w.pumpAndSettle();
      expect(s.debugDraft!.date, '2026-11-10');
    });

    testWidgets('tanggal task di masa depan diabaikan (pakai hari ini)', (w) async {
      final (s, _) = await pump(w, date: '2026-12-01');
      await w.tap(find.byKey(const Key('slNew')));
      await w.pumpAndSettle();
      expect(s.debugDraft!.date, '2026-11-14');
    });

    testWidgets('draft terkirim terkunci (tanpa tombol kirim)', (w) async {
      final st = _Store();
      final ms = SlStore(st, 3);
      await ms.writeMaster(_master());
      await ms.write([SlDraft(id: 'sl-sent', date: '2026-11-14', streamId: 's1', topicId: 't1',
          topicLabel: 'Okulasi', kampung: 'Suka Maju', parts: [_p('k1', 'p1')], state: 'SENT',
          at: '2026-11-14T02:00:00Z')]);
      await w.pumpWidget(MaterialApp(home: SlPage(store: st,
          user: const SessionUser(id: 3, username: 'pff.a', roles: ['plant_ff']),
          now: () => DateTime(2026, 11, 14), evidenceStore: _Ev())));
      await w.pumpAndSettle();
      await w.tap(find.byKey(const Key('slOpen_sl-sent')));
      await w.pumpAndSettle();
      expect(find.byKey(const Key('slKirim')), findsNothing);
      expect(find.textContaining('sudah terkirim'), findsOneWidget);
    });
  });

  test('slCanInput mengikuti CAN_INPUT web (pemandu = PFF)', () {
    expect(slCanInput('plant_ff'), isTrue);
    expect(slCanInput('plantpemandu'), isTrue);
    expect(slCanInput('plant_fieldCoor'), isTrue);
    expect(slCanInput('plantext'), isFalse);
    expect(slCanInput('root'), isTrue);
  });

  test('encode draft tidak kehilangan angka 0', () {
    final d = SlDraft(id: 'x', date: '2026-11-14', at: '', parts: [_p('k1', 'p1', pre: 0, post: 0)]);
    final j = jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>;
    final p = (j['parts'] as List).single as Map<String, dynamic>;
    expect(p['pre'], 0);
    expect(p['post'], 0);
  });
}