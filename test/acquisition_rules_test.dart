import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coco/acquisition_rules.dart';
import 'package:coco/main.dart';

import '_geo_fake.dart';
import 'form_driver.dart';

class MemoryDraftStore implements DraftStore {
  final values = <String, String>{};
  @override Future<String?> read(String owner) async => values[owner];
  @override Future<void> write(String owner, String value) async { values[owner] = value; }
}

List<Map<String, dynamic>> savedDrafts(String value) =>
    ((jsonDecode(value) as Map<String, dynamic>)['drafts'] as List)
        .cast<Map<String, dynamic>>();

Future<void> tapSave(WidgetTester tester) => saveForm(tester);

void main() {
  final today = DateTime.utc(2026, 11, 4);

  group('parseTanam (B3b kbCheckTanam)', () {
    test('kosong = belum diisi, bukan error', () {
      final t = parseTanam('  ', today: today);
      expect(t.ok, isTrue);
      expect(t.filled, isFalse);
    });
    test('tahun saja', () {
      final t = parseTanam('2023', today: today);
      expect(t.precision, TanamPrecision.yearOnly);
      expect(t.year, 2023);
    });
    test('tanggal lengkap', () {
      final t = parseTanam('2026-03-14', today: today);
      expect(t.precision, TanamPrecision.exactDate);
      expect(t.date, DateTime.utc(2026, 3, 14));
    });
    test('tanggal tidak ada di kalender ditolak', () {
      expect(parseTanam('2025-02-30', today: today).ok, isFalse);
    });
    test('format lain ditolak dengan pesan B3b', () {
      expect(parseTanam('14/03/2026', today: today).error,
          'Isi tahun (2026) atau tanggal (2026-03-14)');
    });
    test('tahun dan tanggal masa depan ditolak', () {
      expect(parseTanam('2027', today: today).ok, isFalse);
      expect(parseTanam('2026-11-05', today: today).ok, isFalse);
      expect(parseTanam('2026-11-04', today: today).ok, isTrue);
    });
  });

  group('deriveStream (B3b kbDeriveStream)', () {
    StreamCandidate s(String v) => deriveStream(parseTanam(v, today: today), today: today);
    test('batas 6 dan 36 bulan', () {
      expect(s('2026-05-05'), StreamCandidate.development); // 5 bulan
      expect(s('2026-05-04'), StreamCandidate.preservation); // tepat 6
      expect(s('2023-11-05'), StreamCandidate.preservation); // 35 bulan
      expect(s('2023-11-04'), StreamCandidate.rehabilitation); // tepat 36
    });
    test('tahun saja dihitung dari 1 Januari', () {
      expect(s('2026'), StreamCandidate.preservation); // 10 bulan
      expect(s('2023'), StreamCandidate.rehabilitation);
    });
    test('kosong atau invalid = belum diketahui', () {
      expect(s(''), StreamCandidate.unknown);
      expect(s('abc'), StreamCandidate.unknown);
    });
  });

  group('luas polygon (B3b kbRingAreaSigned)', () {
    test('kotak 0.01° di khatulistiwa = nilai referensi B3b JS', () {
      final ring = [[117.0, 0.0], [117.01, 0.0], [117.01, 0.01], [117.0, 0.01], [117.0, 0.0]];
      expect(ringAreaHa(ring), 123.92);
    });
    test('urutan titik terbalik memberi luas sama', () {
      final a = [[117.0, 2.0], [117.001, 2.0], [117.001, 2.001], [117.0, 2.001]];
      expect(ringAreaM2(a), ringAreaM2(a.reversed.toList()));
      expect(ringAreaHa(a), 1.24); // referensi B3b JS
    });
    test('kurang dari 3 titik = 0', () {
      expect(ringAreaM2([[117.0, 2.0], [118.0, 2.0]]), 0);
    });
    test('polygon terlalu kecil (<0.005 ha) tidak siap diajukan', () {
      final draft = AcquisitionDraft(
        petani: 'Contoh', kampung: 'K1', tahun: '2023', jenis: 'KBK', kampungId: 'k1', jenisId: 'j1',
        polygon: const [[117.0, 2.0], [117.00001, 2.0], [117.0, 2.00001], [117.0, 2.0]],
      );
      expect(draft.areaHa, 0);
      expect(draft.readyToSubmit, isFalse);
    });
  });

  group('client_submission_id', () {
    test('UUID v4 valid dan unik', () {
      final ids = {for (var i = 0; i < 200; i++) newClientSubmissionId()};
      expect(ids.length, 200);
      expect(ids.every(uuidV4Pattern.hasMatch), isTrue);
    });
    test('deterministik dengan seed (untuk tes)', () {
      expect(newClientSubmissionId(math.Random(1)), newClientSubmissionId(math.Random(1)));
    });
    test('ID rusak di storage dibuang, tidak dipakai', () {
      expect(AcquisitionDraft.fromJson({'clientSubmissionId': 'bukan-uuid'}).clientSubmissionId, isEmpty);
    });
  });

  testWidgets('ID draft dibuat sekali dan tetap saat draft diedit ulang', (tester) async {
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await pickPetani(tester, 'contoh a', 'fx-pt-1');
    await tapSave(tester);
    final id1 = savedDrafts(store.values['fixture']!).single['clientSubmissionId'] as String;
    expect(uuidV4Pattern.hasMatch(id1), isTrue);

    await pickKampung(tester, 'satu', 'fx-kp-1');
    await tapSave(tester);
    expect(savedDrafts(store.values['fixture']!).single['clientSubmissionId'], id1);

    // reopen app, edit lagi: ID tetap
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await pickJenis(tester, 'Lahan KBK');
    await tapSave(tester);
    expect(savedDrafts(store.values['fixture']!).single['clientSubmissionId'], id1);

    // draft baru dapat ID berbeda
    await newDraft(tester);
    await pickPetani(tester, 'contoh b', 'fx-pt-2');
    await tapSave(tester);
    final drafts = savedDrafts(store.values['fixture']!);
    expect(drafts, hasLength(2));
    expect(drafts[1]['clientSubmissionId'], isNot(id1));
  });

  testWidgets('draft lama tanpa ID mendapat ID saat disimpan ulang', (tester) async {
    final store = MemoryDraftStore()..values['fixture'] = jsonEncode({'petani': 'Legacy'});
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await tapSave(tester);
    expect(uuidV4Pattern.hasMatch(
        savedDrafts(store.values['fixture']!).single['clientSubmissionId'] as String), isTrue);
  });

  testWidgets('tahun tanam invalid tetap disimpan sebagai draft dengan peringatan', (tester) async {
    // Picker hanya menghasilkan nilai valid; nilai rusak datang dari draft lama.
    final store = MemoryDraftStore()..values['fixture'] = jsonEncode({'tahun': '14/03/2026'});
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await goStep(tester, 1);
    expect(find.text('Isi tahun (2026) atau tanggal (2026-03-14)'), findsOneWidget);
    await tapSave(tester);
    expect(savedDrafts(store.values['fixture']!).single['tahun'], '14/03/2026');
    expect(find.textContaining('Draft tersimpan di perangkat · tahun tanam:'), findsOneWidget);
  });

  testWidgets('tahun tanam valid menampilkan kandidat stream', (tester) async {
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: MemoryDraftStore())));
    await tester.pumpAndSettle();
    await setTahun(tester, '2015');
    expect(tileValue(tester, 'tahun'), 'Tahun 2015');
    expect(find.descendant(of: find.byKey(const Key('streamHint')), matching: find.text('Rehabilitation')),
        findsOneWidget);
  });

  testWidgets('luas ha tampil setelah polygon disimpan, peringatan >10 ha', (tester) async {
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await setPolygon(tester,
        '117.0,0.0\n117.01,0.0\n117.01,0.01\n117.0,0.01');
    await tapSave(tester);
    expect(find.byKey(const Key('areaInfo'), skipOffstage: false), findsOneWidget);
    expect(find.text('Luas polygon tersimpan: 123.92 ha', skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('areaWarn'), skipOffstage: false), findsOneWidget);
  });

  testWidgets('kalender tanam: masa depan terkunci, tanggal lengkap tersimpan', (tester) async {
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await goStep(tester, 1);
    await tester.tap(find.byKey(const Key('tahun')));
    await tester.pumpAndSettle();
    final now = DateTime.now();
    String iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    expect(tester.widget<IconButton>(find.byKey(const Key('monthNext'))).onPressed, isNull);
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    if (tomorrow.month == now.month) {
      expect(tester.widget<InkWell>(find.byKey(Key('day-${iso(tomorrow)}'))).onTap, isNull);
    }
    expect(find.byKey(Key('year-${now.year + 1}')), findsNothing);
    final first = DateTime(now.year, now.month, 1);
    await tester.tap(find.byKey(Key('day-${iso(first)}')));
    await tester.pumpAndSettle();
    await tapSave(tester);
    expect(savedDrafts(store.values['fixture']!).single['tahun'], iso(first));
  });

  testWidgets('polygon kecil tidak memunculkan peringatan luas', (tester) async {
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await setPolygon(tester,
        '117.0,2.0\n117.001,2.0\n117.001,2.001\n117.0,2.001');
    await tapSave(tester);
    expect(find.byKey(const Key('areaInfo'), skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('areaWarn'), skipOffstage: false), findsNothing);
  });

  // Owner 2026-11-16: opsi "Hanya tahun" TETAP ADA, tetapi user harus sadar dampaknya.
  testWidgets('tahun berjalan: warning Hanya tahun tampil, stream tetap terlihat', (tester) async {
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: MemoryDraftStore())));
    await tester.pumpAndSettle();
    await setTahun(tester, '${DateTime.now().year}');
    expect(find.byKey(const Key('streamHint'), skipOffstage: false), findsOneWidget,
        reason: 'stream tetap ditampilkan, tidak disembunyikan');
    expect(find.byKey(const Key('streamWarn'), skipOffstage: false), findsOneWidget,
        reason: 'tahun berjalan harus ada warning');
    expect(find.textContaining('Hanya tahun:', skipOffstage: false), findsOneWidget);
  });

  testWidgets('tahun lampau: tidak ada warning (pilihan itu aman)', (tester) async {
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: MemoryDraftStore())));
    await tester.pumpAndSettle();
    await setTahun(tester, '2015');
    expect(find.byKey(const Key('streamHint'), skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('streamWarn'), skipOffstage: false), findsNothing,
        reason: 'tahun lampau tidak perlu warning');
  });

  testWidgets('warning tidak menghalangi simpan draft', (tester) async {
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await setTahun(tester, '${DateTime.now().year}');
    expect(find.byKey(const Key('streamWarn'), skipOffstage: false), findsOneWidget);
    await tapSave(tester);
    expect(savedDrafts(store.values['fixture']!), isNotEmpty);
  });
}
