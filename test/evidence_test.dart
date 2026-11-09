import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coco/acquisition_rules.dart';
import 'package:coco/evidence.dart';
import 'package:coco/main.dart';

import 'form_driver.dart';

import '_geo_fake.dart';

class MemoryDraftStore implements DraftStore {
  final values = <String, String>{};
  @override Future<String?> read(String owner) async => values[owner];
  @override Future<void> write(String owner, String value) async { values[owner] = value; }
}

class MemoryEvidenceStore implements EvidenceStore {
  final files = <String, Map<String, Uint8List>>{};
  @override
  Future<void> put(String draftId, EvidenceFile f, Uint8List bytes) async =>
      (files[draftId] ??= {})[f.id] = bytes;
  @override
  Future<Uint8List?> read(String draftId, EvidenceFile f) async => files[draftId]?[f.id];
  @override
  Future<void> prune(String draftId, Set<String> keepIds) async =>
      files[draftId]?.removeWhere((id, _) => !keepIds.contains(id));
  @override
  Future<void> removeOrphans(Set<String> liveIds) async =>
      files.removeWhere((id, _) => !liveIds.contains(id));
}

class FakePicker implements EvidencePicker {
  final cameraQueue = <PickedBytes?>[];
  final fileQueue = <List<PickedBytes>>[];
  int? lastMax;
  @override
  Future<PickedBytes?> camera() async => cameraQueue.removeAt(0);
  @override
  Future<List<PickedBytes>> files({required int max}) async {
    lastMax = max;
    return fileQueue.removeAt(0);
  }
}

Uint8List jpg([int n = 1]) => Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, n, n >> 8, ...List.filled(20, n & 0xff)]);
Uint8List png() => Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3]);
Uint8List pdf() => Uint8List.fromList(utf8.encode('%PDF-1.7 test'));
Uint8List heic(String brand) => Uint8List.fromList([0, 0, 0, 24, ...utf8.encode('ftyp$brand'), 0, 0, 0, 0]);

List<Map<String, dynamic>> savedDrafts(MemoryDraftStore s) =>
    ((jsonDecode(s.values['fixture']!) as Map<String, dynamic>)['drafts'] as List)
        .cast<Map<String, dynamic>>();

void main() {
  useNoGps();
  group('sniffMime', () {
    test('mengenali tipe dari isi file', () {
      expect(sniffMime(jpg()), 'image/jpeg');
      expect(sniffMime(png()), 'image/png');
      expect(sniffMime(pdf()), 'application/pdf');
      expect(sniffMime(heic('heic')), 'image/heic');
      expect(sniffMime(heic('mif1')), 'image/heif');
      expect(sniffMime(heic('isom')), isNull); // mp4
      expect(sniffMime(Uint8List.fromList(utf8.encode('hello'))), isNull);
    });
  });

  group('safeFileName', () {
    test('buang path dan karakter aneh, ekstensi tetap', () {
      expect(safeFileName('/storage/emulated/0/DCIM/IMG 01.jpg'), 'IMG 01.jpg');
      expect(safeFileName(r'C:\x\..\a<b>.pdf'), 'a_b_.pdf');
      final long = safeFileName('${'a' * 200}.jpeg');
      expect(long.length, 80);
      expect(long, endsWith('.jpeg'));
    });
  });

  group('validateEvidence (5 MB, JPG/PNG/HEIC/HEIF/PDF; dokumentasi 3, total 8)', () {
    EvidenceFile ok(String name, Uint8List b, [List<EvidenceFile> ex = const []]) =>
        validateEvidence(rawName: name, bytes: b, existing: ex, source: 'file');
    String err(String name, Uint8List b, [List<EvidenceFile> ex = const []]) {
      try {
        ok(name, b, ex);
      } on EvidenceRejected catch (e) {
        return e.message;
      }
      fail('tidak ditolak');
    }

    test('tipe valid diterima dengan manifest lengkap', () {
      final f = ok('Foto.JPG', jpg());
      expect(uuidV4Pattern.hasMatch(f.id), isTrue);
      expect(f.mime, 'image/jpeg');
      expect(f.sha256, hasLength(64));
      expect(f.sizeBytes, jpg().length);
      expect(ok('a.png', png()).mime, 'image/png');
      expect(ok('a.pdf', pdf()).mime, 'application/pdf');
      expect(ok('a.heic', heic('heic')).mime, 'image/heic');
      expect(ok('a.heif', heic('heic')).mime, 'image/heic'); // ekstensi bertukar boleh
    });
    test('ekstensi tidak didukung ditolak', () {
      expect(err('a.docx', jpg()), contains('tipe tidak didukung'));
      expect(err('noext', jpg()), contains('tipe tidak didukung'));
    });
    test('isi tidak cocok dengan ekstensi ditolak (bukan cuma cek nama)', () {
      expect(err('a.jpg', pdf()), contains('isi file tidak cocok'));
      expect(err('a.pdf', Uint8List.fromList(utf8.encode('bukan pdf'))), contains('isi file tidak cocok'));
    });
    test('kosong dan >5 MB ditolak, tepat 5 MB diterima', () {
      expect(err('a.jpg', Uint8List(0)), contains('kosong'));
      final big = Uint8List(evMaxBytes + 1)..setAll(0, jpg());
      expect(err('a.jpg', big), contains('lebih dari 5 MB'));
      final exact = Uint8List(evMaxBytes)..setAll(0, jpg());
      expect(ok('a.jpg', exact).sizeBytes, evMaxBytes);
    });
    test('dokumentasi ke-4 ditolak, dokumen 1 per kategori, total 8, file kembar ditolak', () {
      EvidenceFile doc(String cat, int seed, List<EvidenceFile> ex) => validateEvidence(
          rawName: '$cat.jpg', bytes: jpg(seed), existing: ex, source: 'file', category: cat);
      final list = [for (var i = 1; i <= 3; i++) ok('f$i.jpg', jpg(i))];
      expect(err('f4.jpg', jpg(4), list), 'Maksimal 3 file dokumentasi kegiatan');
      for (final (i, c) in ['ktp', 'kk', 'foto_petani', 'surat_tanah', 'lainnya'].indexed) {
        list.add(doc(c, 10 + i, list));
      }
      expect(list, hasLength(evMaxFiles));
      expect(list.where((e) => e.category == 'ktp').single.category, 'ktp');
      expect(() => doc('kk', 30, list), throwsA(isA<EvidenceRejected>()
          .having((e) => e.message, 'm', 'Maksimal 8 file per pengajuan')));
      expect(() => doc('ktp', 31, [list[3]]), throwsA(isA<EvidenceRejected>()
          .having((e) => e.message, 'm', contains('KTP sudah ada'))));
      expect(err('lain.jpg', jpg(1), [list.first]), contains('sudah dilampirkan'));
    });
    test('draft lama tanpa kategori dibaca sebagai dokumentasi; kategori asing juga', () {
      final f = ok('a.jpg', jpg());
      final j = f.toJson()..remove('category');
      expect(EvidenceFile.fromJson(j)!.category, catDokumentasi);
      expect(EvidenceFile.fromJson({...f.toJson(), 'category': 'paspor'})!.category, catDokumentasi);
    });
  });

  group('EvidenceFile.fromJson', () {
    test('round-trip dan entri rusak dibuang', () {
      final f = validateEvidence(rawName: 'a.jpg', bytes: jpg(), existing: const [], source: 'camera');
      expect(EvidenceFile.fromJson(f.toJson())!.toJson(), f.toJson());
      expect(EvidenceFile.fromJson({...f.toJson(), 'id': 'x'}), isNull);
      expect(EvidenceFile.fromJson({...f.toJson(), 'name': 'a.exe'}), isNull);
      expect(EvidenceFile.fromJson({...f.toJson(), 'sizeBytes': evMaxBytes + 1}), isNull);
      expect(EvidenceFile.fromJson('rusak'), isNull);
    });
  });

  Future<(MemoryDraftStore, MemoryEvidenceStore, FakePicker)> pumpPage(WidgetTester tester,
      {MemoryDraftStore? store, MemoryEvidenceStore? ev, FakePicker? picker}) async {
    final s = store ?? MemoryDraftStore();
    final e = ev ?? MemoryEvidenceStore();
    final p = picker ?? FakePicker();
    await tester.pumpWidget(MaterialApp(
      home: AcquisitionDraftPage(owner: 'fixture', store: s, mapTiles: false,
          picker: p, evidenceStore: e),
    ));
    await tester.pumpAndSettle();
    await goStep(tester, 3);
    return (s, e, p);
  }

  Future<void> scrollTo(WidgetTester tester, Finder f) async {
    await tester.scrollUntilVisible(f, 200,
        scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    if (key == 'evCamera' || key == 'evFile') await tapKey(tester, 'evAdd'); // F1: 1 tombol → sheet
    final f = find.byKey(Key(key));
    await scrollTo(tester, f);
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) => saveForm(tester);

  testWidgets('pilih file: valid masuk, invalid ditolak dengan alasan, lalu disimpan', (tester) async {
    final (store, ev, picker) = await pumpPage(tester);
    picker.fileQueue.add([
      PickedBytes('kebun.jpg', jpg(1)),
      PickedBytes('surat.pdf', pdf()),
      PickedBytes('virus.exe', jpg(2)),
      PickedBytes('palsu.png', pdf()),
    ]);
    await tapKey(tester, 'evFile');
    expect(picker.lastMax, 3);
    expect(find.text(skipOffstage: false, 'Dokumentasi kegiatan (opsional) · 2/3'), findsOneWidget);
    expect(find.textContaining('2 dokumentasi ditambah'), findsOneWidget);
    expect(find.textContaining('virus.exe: tipe tidak didukung'), findsOneWidget);
    expect(find.textContaining('palsu.png: isi file tidak cocok'), findsOneWidget);

    await save(tester);
    final d = savedDrafts(store).single;
    final evs = (d['evidence'] as List).cast<Map<String, dynamic>>();
    expect(evs.map((e) => e['name']), ['kebun.jpg', 'surat.pdf']);
    expect(ev.files[d['clientSubmissionId']]!.keys.toSet(), evs.map((e) => e['id']).toSet());
  });

  testWidgets('foto kamera, batal kamera tidak menambah apa-apa', (tester) async {
    final (store, _, picker) = await pumpPage(tester);
    picker.cameraQueue..add(null)..add(PickedBytes('IMG_1.jpg', jpg(3)));
    await tapKey(tester, 'evCamera');
    expect(find.text(skipOffstage: false, 'Dokumentasi kegiatan (opsional) · 0/3'), findsOneWidget);
    await tapKey(tester, 'evCamera');
    expect(find.text(skipOffstage: false, 'Dokumentasi kegiatan (opsional) · 1/3'), findsOneWidget);
    expect(find.text('IMG_1.jpg'), findsOneWidget); // caption ubin
    await save(tester);
    expect((savedDrafts(store).single['evidence'] as List).single['source'], 'camera');
  });

  testWidgets('sisa slot dihormati; tombol mati saat 3 dokumentasi', (tester) async {
    final (_, _, picker) = await pumpPage(tester);
    picker.fileQueue.add([for (var i = 1; i <= 2; i++) PickedBytes('a$i.jpg', jpg(i))]);
    await tapKey(tester, 'evFile');
    picker.fileQueue.add([for (var i = 4; i <= 7; i++) PickedBytes('a$i.jpg', jpg(i))]);
    await tapKey(tester, 'evFile');
    expect(picker.lastMax, 1);
    expect(find.text(skipOffstage: false, 'Dokumentasi kegiatan (opsional) · 3/3'), findsOneWidget);
    expect(find.textContaining('Maksimal 3 file dokumentasi kegiatan'), findsOneWidget);
    // Slot dokumentasi penuh: ubin tambah hilang.
    expect(find.byKey(const Key('evAdd'), skipOffstage: false), findsNothing);
  });

  testWidgets('lepas file lalu simpan: manifest dan file fisik ikut bersih', (tester) async {
    final (store, ev, picker) = await pumpPage(tester);
    picker.fileQueue.add([PickedBytes('a.jpg', jpg(1)), PickedBytes('b.png', png())]);
    await tapKey(tester, 'evFile');
    await save(tester);
    final id = savedDrafts(store).single['clientSubmissionId'] as String;
    expect(ev.files[id], hasLength(2));

    await scrollTo(tester, find.byTooltip('Lepas a.jpg'));
    await tester.tap(find.byTooltip('Lepas a.jpg'));
    await tester.pumpAndSettle();
    expect(find.text(skipOffstage: false, 'Dokumentasi kegiatan (opsional) · 1/3'), findsOneWidget);
    await save(tester);
    final evs = savedDrafts(store).single['evidence'] as List;
    expect(evs.single['name'], 'b.png');
    expect(ev.files[id]!.keys.single, evs.single['id']);
  });

  testWidgets('evidence belum disimpan dihitung perubahan (minta konfirmasi)', (tester) async {
    final (_, _, picker) = await pumpPage(tester);
    picker.fileQueue.add([PickedBytes('a.jpg', jpg(1))]);
    await tapKey(tester, 'evFile');
    await newDraft(tester);
    expect(find.text('Perubahan belum disimpan'), findsOneWidget);
    await tester.tap(find.text('Buang perubahan'));
    await tester.pumpAndSettle();
    await goStep(tester, 3);
    expect(find.text(skipOffstage: false, 'Dokumentasi kegiatan (opsional) · 0/3'), findsOneWidget);
  });

  testWidgets('evidence & ID tetap setelah app dibuka ulang; folder pakai ID draft', (tester) async {
    final (store, ev, picker) = await pumpPage(tester);
    picker.fileQueue.add([PickedBytes('a.jpg', jpg(1))]);
    await tapKey(tester, 'evFile');
    await save(tester);
    final id = savedDrafts(store).single['clientSubmissionId'];
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpPage(tester, store: store, ev: ev);
    expect(find.text(skipOffstage: false, 'Dokumentasi kegiatan (opsional) · 1/3'), findsOneWidget);
    expect(find.text('a.jpg', skipOffstage: false), findsOneWidget);
    await save(tester);
    expect(savedDrafts(store).single['clientSubmissionId'], id);
    expect(ev.files.keys, [id]);
  });

  testWidgets('pesan panjang dibatasi tingginya dan bisa ditutup', (tester) async {
    final (_, _, picker) = await pumpPage(tester);
    picker.fileQueue.add([
      PickedBytes('a.jpg', jpg(1)),
      for (var i = 0; i < 6; i++) PickedBytes('x$i.exe', jpg(i + 2)),
    ]);
    await tapKey(tester, 'evFile');
    expect(tester.getSize(find.byKey(const Key('messageBox'))).height, lessThanOrEqualTo(64));
    await tester.tap(find.byKey(const Key('closeMessage')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('messageBox')), findsNothing);
    expect(find.text('Dokumentasi kegiatan (opsional) · 1/3', skipOffstage: false), findsOneWidget);
  });

  testWidgets('picker error tidak membuat app crash', (tester) async {
    final picker = _ThrowingPicker();
    await tester.pumpWidget(MaterialApp(
      home: AcquisitionDraftPage(owner: 'fixture', store: MemoryDraftStore(), mapTiles: false,
          picker: picker, evidenceStore: MemoryEvidenceStore()),
    ));
    await tester.pumpAndSettle();
    await goStep(tester, 3);
    await tapKey(tester, 'evFile');
    expect(find.text('File tidak bisa dibuka'), findsOneWidget);
    await tapKey(tester, 'evCamera');
    expect(find.text('Kamera tidak bisa dibuka'), findsOneWidget);
  });
}

class _ThrowingPicker implements EvidencePicker {
  @override
  Future<PickedBytes?> camera() async => throw Exception('no camera');
  @override
  Future<List<PickedBytes>> files({required int max}) async => throw Exception('denied');
}
