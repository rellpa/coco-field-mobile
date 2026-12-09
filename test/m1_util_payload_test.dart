// M1 (doc 208/213) — regresi: menyusun payload TIDAK boleh melempar saat lampiran belum diunggah.
//
// Kenapa ini penting: penyerapan modul ke bundel (`monev_page.dart _absorbToBundle`) dan pembuatan
// bundel dari form akuisisi (`main.dart _makeBundle`) sama-sama memanggil penyusun payload dengan
// peta upload KOSONG — bundel harus bisa dibuat offline. Setiap `uploaded[id]!` di jalur itu menjadi
// crash: petugas melihat "Gagal menyimpan di HP: Null check operator used on a null value" dan
// isiannya tidak pernah masuk bundel.
//
// Pola yang benar sudah ada di `monev.dart` (`?uploaded[e.id]?['id']`) dan `monev_dev.dart` (`_ids`).
// `monev_ext.dart` (UtilVal) terlewat — tes ini mengunci perbaikannya.
import 'package:coco/evidence.dart';
import 'package:coco/monev.dart';
import 'package:coco/monev_ext.dart';
import 'package:flutter_test/flutter_test.dart';

EvidenceFile _f(String id) => EvidenceFile(
      id: id, name: '$id.jpg', sizeBytes: 3, sha256: 'x', mime: 'image/jpeg', source: 'camera',
    );

void main() {
  group('M1 · payload tanpa hasil upload', () {
    test('UtilVal.payload(peta kosong) tidak melempar dan lampiran kosong', () {
      final v = UtilVal(lineId: 'L1', statusId: 'S1', qty: 1, files: [_f('f1')]);

      late Map<String, dynamic> p;
      expect(() => p = v.payload(const {}), returnsNormally,
          reason: 'penyerapan ke bundel memanggil payload dengan peta upload kosong');
      expect(p['lampiran'], isEmpty);
      expect(p['line_id'], 'L1');
      expect(p['qty'], 1);
    });

    test('UtilVal.payload dengan file terunggah mengisi lampiran berisi id', () {
      final v = UtilVal(lineId: 'L1', statusId: 'S1', files: [_f('f1'), _f('f2')]);
      final p = v.payload(const {
        'f1': {'id': 11},
        'f2': {'id': 22},
      });
      expect(p['lampiran'], [11, 22]);
    });

    test('UtilVal.payload: sebagian terunggah -> hanya yang punya id ikut', () {
      final v = UtilVal(lineId: 'L1', statusId: 'S1', files: [_f('f1'), _f('f2')]);
      final p = v.payload(const {
        'f1': {'id': 11},
      });
      expect(p['lampiran'], [11]);
    });

    test('MonevDraft.payload(peta kosong) untuk stream ber-util tidak melempar', () {
      final d = MonevDraft(
        id: '11111111-2222-4333-8444-555555555555',
        kebunId: 'bd-x',
        kebunLabel: 'Petani Contoh A',
        stream: 'PRESERVATION',
        date: '2026-12-09',
        at: '2026-12-09T00:00:00Z',
        sections: {'util'},
        util: [UtilVal(lineId: 'L1', statusId: 'S1', qty: 2, files: [_f('f1')])],
      );

      late Map<String, dynamic> p;
      expect(() => p = d.payload(const {}, userId: 7, username: 'ian'), returnsNormally,
          reason: 'jalur yang sama dipakai _absorbToBundle di monev_page.dart');
      final util = (p['util'] as List).single as Map<String, dynamic>;
      expect(util['lampiran'], isEmpty);
    });
  });
}
