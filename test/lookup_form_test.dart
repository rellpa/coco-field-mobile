import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coco/lookups.dart';
import 'package:coco/main.dart';

import 'form_driver.dart';

class MemoryDraftStore implements DraftStore {
  final values = <String, String>{};
  @override Future<String?> read(String owner) async => values[owner];
  @override Future<void> write(String owner, String value) async { values[owner] = value; }
}

Map<String, dynamic> savedDraft(MemoryDraftStore s) =>
    ((jsonDecode(s.values['fixture']!) as Map)['drafts'] as List).first as Map<String, dynamic>;

Future<MemoryDraftStore> pumpForm(WidgetTester tester, [MemoryDraftStore? store]) async {
  store ??= MemoryDraftStore();
  await tester.pumpWidget(MaterialApp(
      home: AcquisitionDraftPage(owner: 'fixture', store: store, mapTiles: false)));
  await tester.pumpAndSettle();
  return store;
}

Future<void> save(WidgetTester tester) => saveForm(tester);

void main() {
  group('FixtureLookups', () {
    const l = FixtureLookups();
    test('jenis lahan sama dengan master staging (label/kode, urut)', () {
      expect(l.jenisLahan.map((j) => j.code), ['KBK', 'BUFFER', 'MASYARAKAT']);
    });
    test('cari petani lewat nama atau NIK, tak peka huruf', () {
      expect(l.searchPetani('contoh a').map((p) => p.id), ['fx-pt-1']);
      expect(l.searchPetani('0000000000000003').map((p) => p.id), ['fx-pt-3']);
      expect(l.searchPetani('zzz'), isEmpty);
      expect(l.searchPetani('', limit: 2), hasLength(2));
    });
  });

  testWidgets('pilih petani/kampung/jenis dari daftar tersimpan dengan ID', (tester) async {
    final store = await pumpForm(tester);
    await pickPetani(tester, 'uji', 'fx-pt-3');
    await pickKampung(tester, 'dua', 'fx-kp-2');
    await pickJenis(tester, 'Buffer');
    await tester.enterText(find.byKey(const Key('notes')), 'dekat sungai');
    await goStep(tester, 3);
    await tester.enterText(find.byKey(const Key('keterangan')), 'kunjungan 14/10');
    await save(tester);
    final d = savedDraft(store);
    expect(d['petani'], 'Petani Uji C');
    expect(d['petaniId'], 'fx-pt-3');
    expect(d['kampung'], 'Kampung Contoh Dua');
    expect(d['kampungId'], 'fx-kp-2');
    expect(d['jenis'], 'Buffer');
    expect(d['jenisId'], 'fx-jl-buffer');
    expect(d['notes'], 'dekat sungai');
    expect(d['keterangan'], 'kunjungan 14/10');

    // buka ulang: pilihan + teks kembali
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpForm(tester, store);
    expect(tileValue(tester, 'kampung'), 'Kampung Contoh Dua');
    expect(find.byIcon(Icons.check_circle_outline), findsNWidgets(2)); // petani + kampung
    expect(find.byKey(const Key('step-0')), findsOneWidget);
    await goStep(tester, 1);
    expect(find.text('Buffer'), findsOneWidget);
  });

  testWidgets('kampung teks bebas dari draft lama ditandai, pilih ulang mengisi ID', (tester) async {
    final store = await pumpForm(tester, MemoryDraftStore()
      ..values['fixture'] = jsonEncode({'kampung': 'Kampung Karangan Sendiri'}));
    expect(tileValue(tester, 'kampung'), 'Kampung Karangan Sendiri');
    expect(find.text('Pilih kampung dari daftar'), findsOneWidget);
    await pickKampung(tester, 'satu', 'fx-kp-1');
    await save(tester);
    expect(savedDraft(store)['kampungId'], 'fx-kp-1');
    expect(savedDraft(store)['kampung'], 'Kampung Contoh Satu');
  });

  testWidgets('petani belum cocok SIDX tetap boleh jadi draft dengan penanda', (tester) async {
    final store = await pumpForm(tester, MemoryDraftStore()
      ..values['fixture'] = jsonEncode({'petani': 'Petani Baru Belum SIDX'}));
    expect(find.text('belum dicocokkan ke data SIDX'), findsOneWidget);
    await tester.tap(find.byKey(const Key('petani')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sheetSearch')), 'zzz tidak ada');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sheetEmpty')), findsOneWidget);
    expect(find.byKey(const Key('addPetaniBaru')), findsOneWidget);
    await tester.tap(find.text('Tutup'));
    await tester.pumpAndSettle();
    await save(tester);
    expect(savedDraft(store)['petaniId'], '');
    expect(savedDraft(store)['petani'], 'Petani Baru Belum SIDX');
  });

  testWidgets('kartu kelengkapan menyebut yang kurang lalu jadi lengkap', (tester) async {
    await pumpForm(tester, MemoryDraftStore()..values['fixture'] = jsonEncode({'tahun': '2026-13-01'}));
    await goStep(tester, 4);
    final card = find.byKey(const Key('readiness'));
    expect(find.descendant(of: card, matching: find.text('Belum lengkap untuk diajukan')), findsOneWidget);
    for (final t in ['Petani', 'Kampung kebun (pilih dari daftar)', 'Tahun tanam (format salah)',
        'Jenis lahan (pilih dari daftar)']) {
      expect(find.descendant(of: card, matching: find.text(t)), findsOneWidget, reason: t);
    }
    // Polygon opsional di HP (owner 2026-11-19): kosong bukan kekurangan.
    expect(find.descendant(of: card, matching: find.text('Polygon kebun (isi belum sah)')), findsNothing);
    // stepper: langkah yang dilewati & belum lengkap jadi tanda seru
    expect(find.descendant(of: find.byKey(const Key('step-0')), matching: find.text('!')), findsOneWidget);
    // "Isi" di kartu membawa ke langkah yang kurang
    await tester.tap(find.descendant(of: card, matching: find.text('Tahun tanam (format salah)')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tahun')), findsOneWidget);
    await pickPetani(tester, 'contoh a', 'fx-pt-1');
    await pickKampung(tester, 'satu', 'fx-kp-1');
    await pickJenis(tester, 'Lahan KBK');
    await setTahun(tester, '2020');
    await setPolygon(tester, '117.0,2.0\n117.001,2.0\n117.001,2.001\n117.0,2.001');
    await goStep(tester, 4);
    expect(find.descendant(of: card, matching: find.text('Lengkap · siap diajukan')), findsOneWidget);
    for (var j = 0; j < 3; j++) {
      expect(find.descendant(of: find.byKey(Key('step-$j')), matching: find.byIcon(Icons.check)), findsOneWidget);
    }
    // belum login: Ajukan tetap mati
    expect(tester.widget<FilledButton>(find.byKey(const Key('submitDraft'))).onPressed, isNull);
  });

  testWidgets('polygon opsional: tanpa gambar batas pun kartu kelengkapan bilang LENGKAP', (tester) async {
    // Owner 2026-11-19: polygon tidak wajib di HP. Server tetap mewajibkan
    // (pengajuan akan tertahan di review) — yang diuji di sini hanya sisi HP.
    await pumpForm(tester);
    await pickPetani(tester, 'contoh a', 'fx-pt-1');
    await pickKampung(tester, 'satu', 'fx-kp-1');
    await pickJenis(tester, 'Lahan KBK');
    await setTahun(tester, '2020');
    await goStep(tester, 4);
    final card = find.byKey(const Key('readiness'));
    expect(find.descendant(of: card, matching: find.text('Lengkap · siap diajukan')), findsOneWidget);
    // Ringkasan langkah Batas menyebut opsional, bukan memaksa.
    expect(find.text('– (opsional)'), findsOneWidget);
    // stepper langkah Batas (2) tetap centang walau tidak digambar.
    expect(find.descendant(of: find.byKey(const Key('step-2')), matching: find.byIcon(Icons.check)), findsOneWidget);
  });

  testWidgets('draft siap diajukan hanya bila kampung & jenis dari master', (tester) async {
    final d = AcquisitionDraft.fromJson({
      'petani': 'X', 'kampung': 'K', 'tahun': '2020', 'jenis': 'KBK',
      'polygon': [[117.0, 2.0], [117.1, 2.0], [117.0, 2.1], [117.0, 2.0]],
    });
    expect(d.readyToSubmit, isFalse);
    expect(AcquisitionDraft.fromJson({...d.toJson(), 'kampungId': 'k', 'jenisId': 'j'}).readyToSubmit, isTrue);
  });

  testWidgets('draft baru dari task DOP Akuisisi: petani & kampung target sudah terisi', (tester) async {
    // Owner 2026-11-20: tombol "Kerjakan" pada task Akuisisi membuka form ini dengan target task,
    // jadi petugas lapangan (PFF/Pemandu) tidak perlu memilih ulang petani/kampung.
    final store = MemoryDraftStore();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(
        owner: 'fixture', store: store, mapTiles: false, startNew: true,
        initialPetaniId: 'fx-pt-3', initialPetani: 'Petani Uji C',
        initialKampungId: 'fx-kp-2', initialKampung: 'Kampung Contoh Dua')));
    await tester.pumpAndSettle();
    expect(tileValue(tester, 'petani'), 'Petani Uji C');
    expect(tileValue(tester, 'kampung'), 'Kampung Contoh Dua');
    expect(find.text('cocok data SIDX'), findsOneWidget);
    await save(tester);
    expect(savedDraft(store)['petaniId'], 'fx-pt-3');
    expect(savedDraft(store)['kampungId'], 'fx-kp-2');
  });

  testWidgets('ubah catatan saja dianggap perubahan belum disimpan', (tester) async {
    await pumpForm(tester);
    await goStep(tester, 1);
    await tester.enterText(find.byKey(const Key('notes')), 'baru');
    await newDraft(tester);
    expect(find.text('Perubahan belum disimpan'), findsOneWidget);
  });
}
