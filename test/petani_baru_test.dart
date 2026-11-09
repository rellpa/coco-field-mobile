import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coco/calon_petani.dart';
import 'package:coco/evidence.dart';
import 'package:coco/lookups.dart';
import 'package:coco/main.dart';
import 'package:coco/polygon_editor.dart';

import 'form_driver.dart';

class MemStore implements DraftStore {
  final v = <String, String>{};
  @override Future<String?> read(String o) async => v[o];
  @override Future<void> write(String o, String s) async { v[o] = s; }
}

class MemEv implements EvidenceStore {
  final files = <String, Map<String, Uint8List>>{};
  @override
  Future<void> put(String d, EvidenceFile f, Uint8List b) async => (files[d] ??= {})[f.id] = b;
  @override
  Future<Uint8List?> read(String d, EvidenceFile f) async => files[d]?[f.id];
  @override
  Future<void> prune(String d, Set<String> keep) async => files[d]?.removeWhere((k, _) => !keep.contains(k));
  @override
  Future<void> removeOrphans(Set<String> live) async => files.removeWhere((k, _) => !live.contains(k));
}

class OnePicker implements EvidencePicker {
  final camQ = <PickedBytes?>[];
  final fileQ = <List<PickedBytes>>[];
  @override Future<PickedBytes?> camera() async => camQ.removeAt(0);
  @override Future<List<PickedBytes>> files({required int max}) async => fileQ.removeAt(0);
}

class FixedLoc implements LocationSource {
  FixedLoc(this.fix);
  GpsFix? fix;
  int calls = 0;
  @override
  Future<GpsFix> current() async {
    calls++;
    if (fix == null) throw const LocationUnavailable('GPS mati · nyalakan lokasi di HP');
    return fix!;
  }
}

Uint8List _png() => Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x60, 0x00, 0x02, 0x00,
  0x00, 0x05, 0x00, 0x01, 0xE9, 0xFA, 0xDC, 0xD8, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44,
  0xAE, 0x42, 0x60, 0x82,
]);

Uint8List jpg([int seed = 0]) => Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, seed, 1, 2, 3]);

void main() {
  group('aturan calon petani', () {
    test('normalizeHp', () {
      expect(normalizeHp('0812-3456-7890'), '081234567890');
      expect(normalizeHp('+62 812 3456 789'), '08123456789');
      expect(normalizeHp('6281234567'), '081234567');
      expect(normalizeHp('021555666'), isNull);
      expect(normalizeHp('0812'), isNull);
      expect(normalizeHp('08123456789012345'), isNull);
    });
    test('NIK opsional tapi kalau diisi 16 digit', () {
      expect(nikError(''), isNull);
      expect(nikError('6403012345678901'), isNull);
      expect(nikError('640301'), isNotNull);
      expect(nikError('640301234567890x'), isNotNull);
    });
    test('missing: nama & HP wajib', () {
      expect(calonPetaniMissing(nama: '', hp: '', nik: ''), ['Nama lengkap petani', 'Nomor HP petani']);
      expect(calonPetaniMissing(nama: 'Budi Santoso', hp: '12', nik: '123'),
          ['Nomor HP petani (format salah)', 'NIK petani (16 digit)']);
      expect(calonPetaniMissing(nama: 'Budi Santoso', hp: '081234567', nik: ''), isEmpty);
    });
    test('JSON round-trip; dokumen non-petani dibuang', () {
      final ktp = validateEvidence(rawName: 'ktp.jpg', bytes: jpg(1), existing: const [],
          source: 'camera', category: 'ktp');
      final surat = validateEvidence(rawName: 's.jpg', bytes: jpg(2), existing: const [],
          source: 'file', category: 'surat_tanah');
      final c = CalonPetani(nama: 'A', hp: '081234567', jk: 'P', dokumen: [ktp, surat]);
      final back = decodeCalon(encodeCalon([c])).single;
      expect(back.dokumen.map((e) => e.category), ['ktp']);
      expect(back.jk, 'P');
      expect(decodeCalon('rusak'), isEmpty);
    });
    test('kampung terdekat ≤10 km; tanpa titik acuan diabaikan', () {
      const k = FixtureLookups();
      expect(nearestKampung(k.kampung, 2.2005, 117.6005)!.item.id, 'fx-kp-1');
      expect(nearestKampung(k.kampung, 2.151, 117.501)!.item.id, 'fx-kp-2');
      expect(nearestKampung(k.kampung, 0.5, 115.0), isNull);
      expect(haversineKm(0, 0, 0, 1), closeTo(111.19, 0.1));
    });
  });

  group('form petani baru', () {
    late MemStore store;
    late MemEv ev;
    late OnePicker picker;
    late FixedLoc loc;

    Future<void> pump(WidgetTester t) async {
      await t.pumpWidget(MaterialApp(home: AcquisitionDraftPage(owner: 'fx', store: store,
          mapTiles: false, picker: picker, evidenceStore: ev, location: loc)));
      await t.pumpAndSettle();
    }

    Future<void> tapKey(WidgetTester t, String k) async {
      final f = find.byKey(Key(k));
      await t.scrollUntilVisible(f, 200,
          scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    Future<void> save(WidgetTester t) => saveForm(t);

    /// Isi kartu kelengkapan di langkah Ajukan, lalu kembali ke Petani.
    Future<String> readinessText(WidgetTester t) async {
      await goStep(t, 4);
      final s = t.widgetList<Text>(find.descendant(
          of: find.byKey(const Key('readiness')), matching: find.byType(Text))).map((x) => x.data).join('|');
      await goStep(t, 0);
      return s;
    }

    Future<void> modeBaru(WidgetTester t) async {
      await goStep(t, 0);
      await t.tap(find.byKey(const Key('petani')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('addPetaniBaru')));
      await t.pumpAndSettle();
    }

    setUp(() {
      store = MemStore(); ev = MemEv(); picker = OnePicker();
      loc = FixedLoc(const GpsFix(2.2005, 117.6005, 5));
    });

    testWidgets('isi petani baru + kampung dari GPS + dokumen → tersimpan terpisah', (t) async {
      await pump(t);
      await modeBaru(t);
      expect(loc.calls, 1);
      expect(tileValue(t, 'cpKampung'), 'Kampung Contoh Satu');
      expect(find.textContaining('Saran dari lokasi sekarang'), findsOneWidget);
      final r0 = await readinessText(t);
      expect(r0, contains('Nama lengkap petani'));
      expect(r0, contains('Nomor HP petani'));

      await t.enterText(find.byKey(const Key('cpNama')), 'Budi Santoso');
      await t.enterText(find.byKey(const Key('cpHp')), '0812-3456-789');
      await t.enterText(find.byKey(const Key('cpNik')), '123');
      await t.pumpAndSettle();
      expect(find.text('NIK harus 16 digit angka'), findsOneWidget);
      expect(await readinessText(t), contains('NIK petani (16 digit)'));
      await t.enterText(find.byKey(const Key('cpNik')), '');
      await tapKey(t, 'cpJk');
      await t.tap(find.text('Laki-laki').last);
      await t.pumpAndSettle();

      picker.camQ.add(PickedBytes('ktp.jpg', jpg(1)));
      await tapKey(t, 'docCamera-ktp');
      expect(find.byKey(const Key('docRemove-ktp')), findsOneWidget);
      await goStep(t, 3);
      picker.fileQ.add([PickedBytes('skt.jpg', jpg(2))]);
      await tapKey(t, 'docFile-surat_tanah');
      expect(find.descendant(of: find.byKey(const Key('filesMeter')), matching: find.text('2/8')), findsOneWidget);
      expect(await readinessText(t), isNot(contains('petani')));
      await save(t);

      final calon = decodeCalon(store.v['calon:fx']).single;
      expect(calon.nama, 'Budi Santoso');
      expect(calon.hp, '08123456789');
      expect(calon.jk, 'L');
      expect(calon.kampungId, 'fx-kp-1');
      expect(calon.kampungDariGps, isTrue);
      expect(calon.dokumen.single.category, 'ktp');
      expect(ev.files[calon.id]!.keys, [calon.dokumen.single.id]);
      final d = (jsonDecode(store.v['fx']!)['drafts'] as List).single as Map<String, dynamic>;
      expect(d['petaniMode'], 'baru');
      expect(d['calonPetaniId'], calon.id);
      expect(d['petani'], 'Budi Santoso');
      expect((d['evidence'] as List).single['category'], 'surat_tanah');

      // dibuka ulang: semua kembali
      await t.pumpWidget(const SizedBox.shrink());
      await pump(t);
      expect(t.widget<TextFormField>(find.byKey(const Key('cpNama'))).controller!.text, 'Budi Santoso');
      expect(find.byKey(const Key('docRemove-ktp'), skipOffstage: false), findsOneWidget);
      await goStep(t, 3);
      expect(find.byKey(const Key('docRemove-surat_tanah')), findsOneWidget);
      await openDrafts(t);
      expect(find.text('Budi Santoso · petani baru'), findsOneWidget);
    });

    testWidgets('petani baru dipakai ulang di kebun kedua tanpa input ulang', (t) async {
      final c = CalonPetani(nama: 'Siti Aminah', hp: '081299990000', kampung: 'Kampung Contoh Dua', kampungId: 'fx-kp-2');
      store.v['calon:fx'] = encodeCalon([c]);
      await pump(t);
      await modeBaru(t);
      await tapKey(t, 'cpPakai');
      await t.tap(find.byKey(Key('cp-${c.id}')));
      await t.pumpAndSettle();
      expect(t.widget<TextFormField>(find.byKey(const Key('cpHp'))).controller!.text, '081299990000');
      expect(find.byKey(const Key('cpPakai')), findsNothing);
      await save(t);
      expect(decodeCalon(store.v['calon:fx']), hasLength(1));
      final d = (jsonDecode(store.v['fx']!)['drafts'] as List).single;
      expect(d['calonPetaniId'], c.id);
    });

    testWidgets('GPS mati: pesan jelas, kampung tetap bisa dipilih manual', (t) async {
      loc.fix = null;
      await pump(t);
      await modeBaru(t);
      expect(find.text('GPS mati · nyalakan lokasi di HP · pilih kampung manual'), findsOneWidget);
      expect(tileValue(t, 'cpKampung'), isEmpty);
      await pickFromSheet(t, 'cpKampung', 'dua', 'fx-kp-2');
      expect(tileValue(t, 'cpKampung'), 'Kampung Contoh Dua');
    });

    testWidgets('kampung kebun dari titik polygon, bukan posisi petugas', (t) async {
      await pump(t);
      await setPolygon(t, '117.5000,2.1500\n117.5010,2.1500\n117.5010,2.1510\n117.5000,2.1500');
      await goStep(t, 0);
      await tapKey(t, 'kampungGps');
      expect(loc.calls, 0);
      expect(tileValue(t, 'kampung'), 'Kampung Contoh Dua');
      expect(find.textContaining('Saran dari polygon'), findsOneWidget);
    });

    testWidgets('preview: gambar tampil, file hilang ada pesan', (t) async {
      await pump(t);
      await goStep(t, 3);
      picker.fileQ.add([PickedBytes('k.png', _png())]);
      await tapKey(t, 'docFile-surat_tanah');
      await tapKey(t, 'doc-surat_tanah');
      expect(find.byKey(const Key('previewDialog')), findsOneWidget);
      expect(find.byKey(const Key('previewImage')), findsOneWidget);
      expect(find.textContaining('k.png ·'), findsWidgets);
      await t.tap(find.text('Tutup'));
      await t.pumpAndSettle();
      ev.files.clear();
      await tapKey(t, 'doc-surat_tanah');
      expect(find.byKey(const Key('previewMissing')), findsOneWidget);
    });

    testWidgets('hapus draft: lampiran & calon ikut hilang; calon dipakai bersama tetap', (t) async {
      final c = CalonPetani(nama: 'Siti Aminah', hp: '081299990000');
      store.v['calon:fx'] = encodeCalon([c]);
      ev.files[c.id] = {'x': Uint8List(1)};
      const a = '11111111-1111-4111-8111-111111111111', b = '22222222-2222-4222-8222-222222222222';
      const orphan = '33333333-3333-4333-8333-333333333333';
      ev.files[a] = {'y': Uint8List(1)};
      ev.files[b] = {'z': Uint8List(1)};
      ev.files[orphan] = {'w': Uint8List(1)};
      store.v['fx'] = jsonEncode({'drafts': [
        {'petani': 'Siti Aminah', 'petaniMode': 'baru', 'calonPetaniId': c.id, 'clientSubmissionId': a},
        {'petani': 'Siti Aminah', 'petaniMode': 'baru', 'calonPetaniId': c.id, 'clientSubmissionId': b},
      ], 'activeIndex': 0});
      await pump(t);
      expect(ev.files.containsKey(orphan), isFalse, reason: 'folder yatim dibersihkan saat load');

      await t.tap(find.byKey(const Key('deleteDraft')));
      await t.pumpAndSettle();
      expect(find.textContaining('tetap disimpan karena dipakai draft kebun lain'), findsOneWidget);
      await t.tap(find.text('Batal'));
      await t.pumpAndSettle();
      expect((jsonDecode(store.v['fx']!)['drafts'] as List), hasLength(2));

      await t.tap(find.byKey(const Key('deleteDraft')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('confirmDelete')));
      await t.pumpAndSettle();
      expect(find.text('Draft dihapus'), findsOneWidget);
      expect(find.byKey(const Key('deleteDraft')), findsNothing);
      expect((jsonDecode(store.v['fx']!)['drafts'] as List).single['clientSubmissionId'], b);
      expect(ev.files.keys.toSet(), {c.id, b});
      expect(decodeCalon(store.v['calon:fx']), hasLength(1));

      await openDrafts(t);
      await t.tap(find.text('Siti Aminah · petani baru'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('deleteDraft')));
      await t.pumpAndSettle();
      expect(find.textContaining('Siti Aminah ikut dihapus'), findsOneWidget);
      await t.tap(find.byKey(const Key('confirmDelete')));
      await t.pumpAndSettle();
      expect(jsonDecode(store.v['fx']!)['drafts'], isEmpty);
      expect(decodeCalon(store.v['calon:fx']), isEmpty);
      expect(ev.files, isEmpty);
    });

    testWidgets('ganti petani baru → terdaftar menandai perubahan; draft lama tetap terbaca', (t) async {
      store.v['fx'] = jsonEncode({'drafts': [{'petani': 'Lama', 'petaniId': 'fx-pt-1'}], 'activeIndex': 0});
      await pump(t);
      expect(tileValue(t, 'petani'), 'Lama');
      await modeBaru(t);
      await newDraft(t);
      expect(find.text('Perubahan belum disimpan'), findsOneWidget);
    });
  });
}
