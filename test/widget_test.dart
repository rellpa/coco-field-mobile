import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coco/main.dart';

import '_geo_fake.dart';
import 'form_driver.dart';

class MemoryDraftStore implements DraftStore {
  final values = <String, String>{};
  @override Future<String?> read(String owner) async => values[owner];
  @override Future<void> write(String owner, String value) async { values[owner] = value; }
}

AcquisitionDraft firstSavedDraft(String value) {
  final data = jsonDecode(value) as Map<String, dynamic>;
  final draft = data['drafts'] is List
      ? (data['drafts'] as List).first as Map<String, dynamic>
      : data;
  return AcquisitionDraft.fromJson(draft);
}

class FailingDraftStore implements DraftStore {
  @override Future<String?> read(String owner) async => throw StateError('fixture read failed');
  @override Future<void> write(String owner, String value) async => throw StateError('fixture write failed');
}

void main() {
  test('polygon berpotongan dengan luas nonnol tetap kandidat tetapi perlu review', () {
    final ring = parsePolygonVertices('117,2\n118,3\n117,3\n118,2\n117,2.5');
    expect(ring, hasLength(6));
    expect(polygonNeedsReview(ring), isTrue);
  });

  test('polygon sederhana tidak ditandai perlu review', () {
    final ring = parsePolygonVertices('117,2\n118,2\n118,3\n117,3');
    expect(polygonNeedsReview(ring), isFalse);
  });

  testWidgets('draft polygon berpotongan memberi peringatan dan tetap menyimpan geometri', (tester) async {
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await setPolygon(tester, '117,2\n118,3\n117,3\n118,2\n117,2.5');
    await saveForm(tester);
    final saved = firstSavedDraft(store.values['fixture']!);
    expect(find.text('Draft tersimpan di perangkat · polygon perlu review'),
        findsOneWidget, reason: 'tersimpan: ${saved.polygonInput} / ${saved.polygon}');
    expect(saved.polygon, hasLength(6));
  });

  testWidgets('peringatan polygon berpotongan tetap terlihat setelah app dibuka ulang', (tester) async {
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await setPolygon(tester, '117,2\n118,3\n117,3\n118,2\n117,2.5');
    await saveForm(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await goStep(tester, 2);
    expect(find.text('Polygon tersimpan · perlu review geometri'), findsOneWidget);
  });

  testWidgets('perubahan belum disimpan tidak hilang saat pindah draft', (tester) async {
    final store = MemoryDraftStore()
      ..values['fixture'] = jsonEncode({'petani': 'Draft Lama'});
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await pickPetani(tester, 'uji', 'fx-pt-3');
    await newDraft(tester);
    expect(find.text('Perubahan belum disimpan'), findsOneWidget);
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(tileValue(tester, 'petani'), 'Petani Uji C');
    await newDraft(tester);
    await tester.tap(find.text('Buang perubahan'));
    await tester.pumpAndSettle();
    expect(tileValue(tester, 'petani'), isEmpty);
    expect(store.values['fixture'], contains('Draft Lama'));
  });

  testWidgets('draft lama format tunggal dapat dimigrasi saat disimpan', (tester) async {
    final store = MemoryDraftStore()
      ..values['fixture'] = jsonEncode({'petani': 'Legacy'});
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    expect(tileValue(tester, 'petani'), 'Legacy');
    await saveForm(tester);
    final data = jsonDecode(store.values['fixture']!) as Map<String, dynamic>;
    expect((data['drafts'] as List).length, 1);
    expect(firstSavedDraft(store.values['fixture']!).petani, 'Legacy');
  });

  testWidgets('draft baru tidak menimpa draft lama dan keduanya bisa dibuka', (tester) async {
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await pickPetani(tester, 'contoh a', 'fx-pt-1');
    await saveForm(tester);
    await newDraft(tester);
    expect(tileValue(tester, 'petani'), isEmpty);
    await pickPetani(tester, 'contoh b', 'fx-pt-2');
    await saveForm(tester);
    await openDrafts(tester);
    expect(find.text('Petani Contoh A'), findsOneWidget);
    await tester.tap(find.text('Petani Contoh A'));
    await tester.pumpAndSettle();
    expect(tileValue(tester, 'petani'), 'Petani Contoh A');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await openDrafts(tester);
    expect(find.descendant(of: find.byKey(const Key('draft-1')), matching: find.text('Petani Contoh B')), findsOneWidget);
  });

  test('tiga titik lon lat membentuk ring tertutup untuk draft lokal', () {
    final ring = parsePolygonVertices('117.0,2.0\n117.1,2.0\n117.0,2.1');
    expect(ring, [[117.0, 2.0], [117.1, 2.0], [117.0, 2.1], [117.0, 2.0]]);
  });

  test('input polygon dua titik ditolak, bukan dipromosikan', () {
    expect(() => parsePolygonVertices('117,2\n118,2'), throwsFormatException);
  });
  test('input polygon dengan angka non-finite ditolak', () {
    expect(() => parsePolygonVertices('NaN,2\n118,2\n117,3'), throwsFormatException);
  });
  test('input polygon di luar rentang koordinat ditolak', () {
    expect(() => parsePolygonVertices('200,2\n118,2\n117,3'), throwsFormatException);
  });
  test('input polygon format salah ditolak', () {
    expect(() => parsePolygonVertices('117;2\n118,2\n117,3'), throwsFormatException);
  });
  test('ring yang sudah tertutup tidak menambah titik duplikat', () {
    final ring = parsePolygonVertices('117,2\n118,2\n117,3\n117,2');
    expect(ring.length, 4);
  });
  test('tiga titik segaris tidak disimpan sebagai kandidat geometri', () {
    expect(() => parsePolygonVertices('117,2\n118,2\n119,2'), throwsFormatException);
  });
  test('ring tertutup dengan dua titik unik tidak jadi kandidat geometri', () {
    expect(() => parsePolygonVertices('117,2\n118,2\n117,2'), throwsFormatException);
  });

  testWidgets('titik segaris tetap catatan draft tanpa geometri dengan peringatan', (tester) async {
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await setPolygon(tester, '117,2\n118,2\n119,2');
    await saveForm(tester);
    final saved = firstSavedDraft(store.values['fixture']!);
    expect(saved.polygonInput, '117,2\n118,2\n119,2');
    expect(saved.polygon, isEmpty);
    expect(find.text('Draft tersimpan di perangkat · titik polygon belum valid'), findsOneWidget);
  });

  testWidgets('simpan titik valid menyimpan ring geometri bersama draft', (tester) async {
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await setPolygon(tester, '117,2\n118,2\n117,3');
    await saveForm(tester);
    final draft = firstSavedDraft(store.values['fixture']!);
    expect(draft.polygon, [[117, 2], [118, 2], [117, 3], [117, 2]]);
  });

  testWidgets('titik invalid tetap jadi catatan draft tanpa geometri', (tester) async {
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await setPolygon(tester, '117,2\ninvalid');
    await saveForm(tester);
    final draft = firstSavedDraft(store.values['fixture']!);
    expect(draft.polygonInput, '117,2\ninvalid');
    expect(draft.polygon, isEmpty);
    expect(find.text('Draft tersimpan di perangkat · titik polygon belum valid'), findsOneWidget);
  });

  testWidgets('draft polygon teks lokal bertahan setelah form dibuka ulang', (tester) async {
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    const vertices = '117.0,2.0\n117.1,2.0\n117.0,2.1';
    await setPolygon(tester, vertices);
    await saveForm(tester);
    expect(firstSavedDraft(store.values['fixture']!).polygonInput, vertices);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await goStep(tester, 2);
    await tester.tap(find.byKey(const Key('toggleCoords')));
    await tester.pumpAndSettle();
    expect(polygonText(tester), vertices);
  });

  testWidgets('gagal baca draft tetap menampilkan form dengan pesan jelas', (tester) async {
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: FailingDraftStore())));
    await tester.pumpAndSettle();
    expect(find.text('Draft tidak bisa dibaca di perangkat ini'), findsOneWidget);
    expect(find.byKey(const Key('petani')), findsOneWidget);
  });

  testWidgets('gagal tulis tidak mengaku draft tersimpan', (tester) async {
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: FailingDraftStore())));
    await tester.pumpAndSettle();
    await saveForm(tester);
    expect(find.text('Gagal menyimpan draft di perangkat'), findsOneWidget);
    expect(find.text('Draft tersimpan di perangkat'), findsNothing);
  });

  test('polygon malformed tidak membuat validasi crash', () {
    final draft = AcquisitionDraft(
      petani: 'Contoh', kampung: 'K1', tahun: '2023', jenis: 'KBK', kampungId: 'k1', jenisId: 'j1',
      polygon: const [[], [117, 2], [117.1, 2], []],
    );
    expect(draft.readyToSubmit, isFalse);
  });

  test('polygon bow-tie dengan luas nol tidak lolos guard awal', () {
    // Ini belum membuktikan semua self-intersection tertangkap; B3b
    // membedakan status REVIEW dari validasi luas nol.
    final draft = AcquisitionDraft(
      petani: 'Contoh', kampung: 'K1', tahun: '2023', jenis: 'KBK', kampungId: 'k1', jenisId: 'j1',
      polygon: const [[117, 2], [118, 3], [117, 3], [118, 2], [117, 2]],
    );
    expect(draft.readyToSubmit, isFalse);
  });

  testWidgets('draft rusak tidak membuat layar crash', (tester) async {
    final store = MemoryDraftStore()..values['fixture'] = '{broken-json';
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    expect(find.text('Draft tidak bisa dibaca di perangkat ini'), findsOneWidget);
    expect(find.byKey(const Key('petani')), findsOneWidget);
  });

  testWidgets('draft akuisisi tersimpan saat halaman dibuat ulang dan terpisah per akun', (tester) async {
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture-pff', store: store)));
    await tester.pumpAndSettle();
    await pickPetani(tester, 'contoh a', 'fx-pt-1');
    await pickKampung(tester, 'satu', 'fx-kp-1');
    await setTahun(tester, '2023');
    await pickJenis(tester, 'Lahan KBK');
    await saveForm(tester);
    expect(find.text('Draft tersimpan di perangkat'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture-pff', store: store)));
    await tester.pumpAndSettle();
    expect(tileValue(tester, 'petani'), 'Petani Contoh A');
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture-pemandu', store: store)));
    await tester.pumpAndSettle();
    expect(tileValue(tester, 'petani'), isEmpty);
  });

  testWidgets('draft parsial boleh disimpan tanpa dikirim ke server', (tester) async {
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture', location: const NoGps(), store: store)));
    await tester.pumpAndSettle();
    await pickPetani(tester, 'contoh a', 'fx-pt-1');
    await saveForm(tester);
    expect(store.values['fixture'], contains('Petani Contoh A'));
    expect(find.text('Belum login · data contoh'), findsOneWidget);
  });

  testWidgets('draft akun berbeda tidak ditampilkan saat halaman berganti tanpa unmount', (tester) async {
    final store = MemoryDraftStore()..values['fixture-pff'] = '{"petani":"PFF fixture"}';
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture-pff', store: store)));
    await tester.pumpAndSettle();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fixture-pemandu', store: store)));
    await tester.pumpAndSettle();
    expect(tileValue(tester, 'petani'), isEmpty);
    expect(find.text('PFF fixture'), findsNothing);
  });

  test('form siap diajukan walau polygon belum digambar (polygon opsional di HP)', () {
    expect(AcquisitionDraft.fromJson({'petani': 'Contoh', 'kampung': 'K1', 'tahun': '2023', 'jenis': 'KBK', 'kampungId': 'k1', 'jenisId': 'j1'}).readyToSubmit, isTrue);
  });

  test('form tidak siap jika polygon belum memenuhi syarat geometri', () {
    final draft = AcquisitionDraft.fromJson({'petani': 'Contoh', 'kampung': 'K1', 'tahun': '2023', 'jenis': 'KBK', 'kampungId': 'k1', 'jenisId': 'j1', 'polygon': <List<double>>[[117, 2], [117.1, 2]]});
    expect(draft.readyToSubmit, isFalse);
  });

  test('form lengkap dan polygon tertutup siap diperiksa reviewer, belum sync', () {
    final draft = AcquisitionDraft.fromJson({'petani': 'Contoh', 'kampung': 'K1', 'tahun': '2023', 'jenis': 'KBK', 'kampungId': 'k1', 'jenisId': 'j1', 'polygon': <List<double>>[[117, 2], [117.1, 2], [117, 2.1], [117, 2]]});
    expect(draft.readyToSubmit, isTrue);
  });
  test('tahun tanam masa depan tidak siap diajukan', () {
    final draft = AcquisitionDraft.fromJson({'petani': 'Contoh', 'kampung': 'K1', 'tahun': '9999', 'jenis': 'KBK', 'kampungId': 'k1', 'jenisId': 'j1', 'polygon': <List<double>>[[117, 2], [117.1, 2], [117, 2.1], [117, 2]]});
    expect(draft.readyToSubmit, isFalse);
  });
  test('tahun tanam tidak numerik tidak siap diajukan', () {
    final draft = AcquisitionDraft.fromJson({'petani': 'Contoh', 'kampung': 'K1', 'tahun': 'abc', 'jenis': 'KBK', 'kampungId': 'k1', 'jenisId': 'j1', 'polygon': <List<double>>[[117, 2], [117.1, 2], [117, 2.1], [117, 2]]});
    expect(draft.readyToSubmit, isFalse);
  });
  test('titik koordinat saja: polygon yang sudah diisi tapi belum sah tetap tidak siap', () {
    final draft = AcquisitionDraft.fromJson({'petani': 'Contoh', 'kampung': 'K1', 'tahun': '2023', 'jenis': 'KBK', 'kampungId': 'k1', 'jenisId': 'j1', 'polygon': <List<double>>[[117, 2]]});
    expect(draft.readyToSubmit, isFalse);
  });
  test('kelengkapan tidak cukup bila tahun tidak dipilih', () {
    final draft = AcquisitionDraft.fromJson({'petani': 'Contoh', 'kampung': 'K1', 'jenis': 'KBK', 'kampungId': 'k1', 'jenisId': 'j1', 'polygon': <List<double>>[[117, 2], [117.1, 2], [117, 2.1], [117, 2]]});
    expect(draft.readyToSubmit, isFalse);
  });
  test('kelengkapan tidak cukup bila jenis lahan kosong', () {
    final draft = AcquisitionDraft.fromJson({'petani': 'Contoh', 'kampung': 'K1', 'tahun': '2023', 'polygon': <List<double>>[[117, 2], [117.1, 2], [117, 2.1], [117, 2]]});
    expect(draft.readyToSubmit, isFalse);
  });
  test('draft dengan koordinat di luar rentang tidak siap diajukan', () {
    final draft = AcquisitionDraft.fromJson({'petani': 'Contoh', 'kampung': 'K1', 'tahun': '2023', 'jenis': 'KBK', 'kampungId': 'k1', 'jenisId': 'j1', 'polygon': <List<double>>[[200, 2], [201, 2], [200, 2.1], [200, 2]]});
    expect(draft.readyToSubmit, isFalse);
  });
  test('draft bisa round-trip JSON termasuk geometri', () {
    final original = AcquisitionDraft.fromJson({'petani': 'Contoh', 'kampung': 'K1', 'tahun': '2023', 'jenis': 'KBK', 'kampungId': 'k1', 'jenisId': 'j1', 'polygon': <List<double>>[[117, 2], [117.1, 2], [117, 2.1], [117, 2]]});
    expect(AcquisitionDraft.fromJson(original.toJson()).toJson(), original.toJson());
  });
}
