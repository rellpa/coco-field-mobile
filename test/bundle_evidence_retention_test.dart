// L0 — retensi lampiran sebelum "Ajukan bundel" (doc 208 §M2/M3/M4).
//
// Dulu: lampiran kebun disimpan di folder `clientSubmissionId` draft akuisisi. "Jadikan bundel"
// membuat bundel `bd-...` lalu MENGHAPUS draft akuisisi; `removeOrphans` hanya menyebut id draft
// yang tersisa, jadi folder itu dianggap yatim dan dihapus rekursif. Akibatnya "Ajukan bundel"
// nanti gagal di `SubmitService.uploadAll` dengan `File ... hilang dari perangkat`.
//
// Sekarang: bundel mencatat folder lampiran yang masih ia rujuk (`evidenceDirs`) dan folder dirinya
// sendiri. Daftar hidup = draft + calon + bundel yang belum terkirim.
//
// Tes ini menguji fungsi murni + `EvidenceStore` tiruan, bukan UI, supaya buktinya tidak bergantung
// pada tata letak form.
import 'dart:typed_data';

import 'package:coco/bundle_store.dart';
import 'package:coco/evidence.dart';
import 'package:coco/main.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tiruan `EvidenceStore` dengan semantik yang SAMA seperti `AppDirEvidenceStore`:
/// `removeOrphans` membuang seluruh folder yang tidak disebut.
class MemoryEvidenceStore implements EvidenceStore {
  final files = <String, Map<String, Uint8List>>{};
  @override
  Future<void> put(String draftId, EvidenceFile f, Uint8List bytes) async =>
      files[draftId] ??= {}..[f.id] = bytes;
  @override
  Future<Uint8List?> read(String draftId, EvidenceFile f) async => files[draftId]?[f.id];
  @override
  Future<void> prune(String draftId, Set<String> keepIds) async =>
      files[draftId]?.removeWhere((id, _) => !keepIds.contains(id));
  @override
  Future<void> removeOrphans(Set<String> liveIds) async =>
      files.removeWhere((id, _) => !liveIds.contains(id));
}

EvidenceFile _file(String id) => EvidenceFile(
      id: id, name: '$id.jpg', sizeBytes: 4, sha256: 'x', mime: 'image/jpeg', source: 'camera',
    );

const _draftId = '11111111-2222-4333-8444-555555555555';

AcquisitionDraft _draft(String id) => AcquisitionDraft(clientSubmissionId: id, petani: 'Petani Contoh A');

KebunBundle _bundle({
  String localId = 'bd-aaaa',
  List<String> evidenceDirs = const [],
  BundleStatus status = BundleStatus.lokal,
}) =>
    KebunBundle(
      localId: localId,
      createdAt: '2026-12-09T00:00:00Z',
      acquisition: const {'petani': {'mode': 'SIDX', 'nama': 'Petani Contoh A'}},
      evidenceDirs: evidenceDirs,
      status: status,
    );

void main() {
  group('L0 · folder lampiran tidak dibersihkan sebelum bundel terkirim', () {
    test('folder draft dipertahankan selama draftnya masih ada', () async {
      final ev = MemoryEvidenceStore();
      await ev.put(_draftId, _file('f1'), Uint8List.fromList([1, 2, 3]));

      await ev.removeOrphans(liveEvidenceIds([_draft(_draftId)], const [], const []));

      expect(ev.files.containsKey(_draftId), isTrue);
    });

    test('draft yang benar-benar dihapus petugas -> foldernya ikut dibersihkan', () async {
      final ev = MemoryEvidenceStore();
      await ev.put(_draftId, _file('f1'), Uint8List.fromList([1, 2, 3]));

      await ev.removeOrphans(liveEvidenceIds(const [], const [], const []));

      expect(ev.files.containsKey(_draftId), isFalse,
          reason: 'jangan dilonggarkan: ini yang mencegah sampah menumpuk di HP');
    });

    test('INTI L0: draft jadi bundel -> folder evidence TETAP ada karena dirujuk bundel', () async {
      final ev = MemoryEvidenceStore();
      await ev.put(_draftId, _file('f1'), Uint8List.fromList([0xFF, 0xD8, 1, 2]));

      // "Jadikan bundel": bundel mencatat folder draft yang diserap, lalu draftnya dihapus.
      final b = _bundle(evidenceDirs: [_draftId]);
      expect(b.status, BundleStatus.lokal);

      await ev.removeOrphans(liveEvidenceIds(const [], const [], [b]));

      expect(ev.files.containsKey(_draftId), isTrue,
          reason: 'bundel belum terkirim dan belum pernah unggah -> filenya wajib masih ada');
    });

    test('evidence di folder bundel sendiri juga dipertahankan', () async {
      final ev = MemoryEvidenceStore();
      const bundleId = 'bd-sendiri';
      await ev.put(bundleId, _file('f1'), Uint8List.fromList([1, 2, 3]));

      await ev.removeOrphans(liveEvidenceIds(const [], const [], [_bundle(localId: bundleId)]));

      expect(ev.files.containsKey(bundleId), isTrue,
          reason: 'Monev/GAP yang diisi dari hub bundel menaruh evidence di folder id bundel');
    });

    test('bundel sudah terkirim -> rujukan lokalnya dilepas', () async {
      final ev = MemoryEvidenceStore();
      await ev.put(_draftId, _file('f1'), Uint8List.fromList([1, 2, 3]));

      await ev.removeOrphans(liveEvidenceIds(
        const [],
        const [],
        [_bundle(evidenceDirs: [_draftId], status: BundleStatus.menungguAcc)],
      ));

      expect(ev.files.containsKey(_draftId), isFalse,
          reason: 'isinya sudah ada di server, tidak perlu menahan file di HP');
    });

    test('bundel ditolak tetap menahan lampiran (harus bisa diajukan ulang)', () async {
      final ev = MemoryEvidenceStore();
      await ev.put(_draftId, _file('f1'), Uint8List.fromList([1, 2, 3]));

      await ev.removeOrphans(liveEvidenceIds(
        const [],
        const [],
        [_bundle(evidenceDirs: [_draftId], status: BundleStatus.ditolak)],
      ));

      expect(ev.files.containsKey(_draftId), isTrue);
    });

    test('evidenceDirs ikut tersimpan saat bundel dibaca ulang dari HP', () {
      final b = _bundle(evidenceDirs: [_draftId, 'calon-1']);
      final lagi = KebunBundle.fromJson(b.toJson());
      expect(lagi, isNotNull);
      expect(lagi!.evidenceDirs, [_draftId, 'calon-1']);
    });

    test('bundel lama tanpa evidenceDirs tetap terbaca (data di HP tidak rusak)', () {
      final lama = _bundle().toJson()..remove('evidenceDirs');
      final b = KebunBundle.fromJson(lama);
      expect(b, isNotNull);
      expect(b!.evidenceDirs, isEmpty);
    });
  });
}
