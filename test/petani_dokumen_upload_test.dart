// Dokumen petani (KTP/KK/foto) harus IKUT terunggah saat Ajukan, dan tersimpan sebagai baris
// `petani_dokumen_files` yang tertaut ke pengajuan (owner 2026-12-10).
//
// Bukti sebelum perbaikan: 13 pengajuan di staging membawa `petani.dokumen` dengan
// `upload: LOCAL_ONLY` + `attachment_id: null`, dan `petani_dokumen_files` hanya berisi baris probe.
//
// Yang dikunci tes ini:
//   1. dokumen petani dicatat lewat `bundleAttachPetaniDocs` — helper yang dipakai produksi.
//      Memakai `bundleAttachFiles` untuk dokumen petani HARUS gagal (dulu lolos diam-diam: bundel
//      jadi, `bundlePetaniRefs` kosong, tidak ada upload sama sekali — submission a50c4e49);
//   2. unggahnya ke resource `petani_dokumen_files`, bukan `attachments`;
//   3. setelah terunggah, barisnya ditautkan (update) dengan submissionId + kategori + beneficiaryId;
//   4. payload membawa `petani_file_id` + `upload: UPLOADED`;
//   5. gagal unggah = exception (pengajuan tidak boleh jalan tanpa dokumen).
import 'dart:convert';
import 'dart:typed_data';

import 'package:coco/bundle_send.dart';
import 'package:coco/bundle_store.dart';
import 'package:coco/evidence.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/server.dart';
import 'package:coco/session.dart';
import 'package:flutter_test/flutter_test.dart';

class MemEv implements EvidenceStore {
  final files = <String, Map<String, Uint8List>>{};
  @override
  Future<void> put(String d, EvidenceFile f, Uint8List b) async => (files[d] ??= {})[f.id] = b;
  @override
  Future<Uint8List?> read(String d, EvidenceFile f) async => files[d]?[f.id];
  @override
  Future<void> prune(String d, Set<String> keep) async =>
      files[d]?.removeWhere((k, _) => !keep.contains(k));
  @override
  Future<void> removeOrphans(Set<String> live) async =>
      files.removeWhere((k, _) => !live.contains(k));
}

class MemStore implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async => v[o] = s;
}

class FakeApi implements ApiTransport {
  final uploaded = <Map<String, String>>[];
  final updates = <Map<String, dynamic>>[];
  bool offline = false;

  @override
  Future<ApiResponse> send(String method, String path,
      {Map<String, String> query = const {}, Object? body, String? token,
      Map<String, String> headers = const {}}) async {
    if (path.endsWith(':update')) {
      updates.add({'path': path, 'query': query, 'body': body});
      return ApiResponse(200, {'data': body});
    }
    if (path == 'auth:check') {
      return ApiResponse(200, {'data': {'id': 7, 'username': 'ff', 'nickname': 'FF', 'roles': [{'name': 'plant_ff'}]}});
    }
    return ApiResponse(404, {'errors': [{'message': 'tidak dipakai di tes ini: $path'}]});
  }

  @override
  Future<ApiResponse> upload(String path,
      {required String filename, required String mime, required List<int> bytes, String? token}) async {
    if (offline) return ApiResponse(503, {'errors': [{'message': 'putus'}]});
    final id = 'pdk-${uploaded.length + 1}';
    uploaded.add({'path': path, 'filename': filename, 'mime': mime});
    return ApiResponse(200, {
      'data': {'id': id, 'url': '/uploads/$filename', 'filename': filename}
    });
  }
}

var _n = 0;
EvidenceFile _doc(String name, String category) => EvidenceFile(
      // `EvidenceFile.fromJson` menolak id non-UUID, dan bundel menyimpan file sebagai JSON.
      id: '00000000-0000-4000-8000-${'${++_n}'.padLeft(12, '0')}',
      name: name,
      sizeBytes: 4,
      sha256: 'b' * 64,
      mime: 'image/jpeg',
      source: 'camera',
      category: category,
    );

void main() {
  group('bundel mencatat dokumen petani sebagai jalur sendiri', () {
    test('bundleAttachPetaniDocs -> bundlePetaniRefs, tidak ikut refs attachments', () {
      final b = newBundle(localId: 'bd-1', acquisition: const {}, now: 'x');
      final ktp = _doc('ktp.jpg', 'ktp');
      final kk = _doc('kk.jpg', 'kk');
      final fotoKebun = _doc('kebun.jpg', catDokumentasi);

      final phDoc = bundleAttachPetaniDocs(b, 'calon-1', [ktp, kk]);
      final phEv = bundleAttachFiles(b, 'draft-1', [fotoKebun]);

      expect(phDoc.length, 2);
      expect(phEv.length, 1);
      expect(bundlePetaniRefs(b).keys.toSet(), phDoc.values.toSet());
      expect(bundlePetaniRefs(b).values.map((r) => r.$2.name), ['ktp.jpg', 'kk.jpg']);

      final byStore = bundleUploadRefsByStore(b);
      expect(byStore['evidence']!.map((r) => r.$2.name), ['kebun.jpg'],
          reason: 'dokumen petani tidak boleh ikut jalur attachments');
    });

    test('dokumen petani lewat bundleAttachFiles = gagal keras (bug 2026-12-10)', () {
      final b = newBundle(localId: 'bd-1b', acquisition: const {}, now: 'x');
      expect(() => bundleAttachFiles(b, 'calon-1', [_doc('ktp.jpg', 'ktp')]),
          throwsA(isA<ArgumentError>()));
      expect(b.attachmentMeta, isEmpty, reason: 'tidak boleh ada metadata setengah jadi');
    });

    test('bundleUploadPetaniDocs memetakan placeholder ke id baris (uuid, bukan angka)', () async {
      final b = newBundle(localId: 'bd-2', acquisition: const {}, now: 'x');
      final ph = bundleAttachPetaniDocs(b, 'calon-1', [_doc('ktp.jpg', 'ktp')]);
      List<EvidenceRef>? diminta;
      final out = await bundleUploadPetaniDocs(b, upload: (refs) async {
        diminta = refs;
        return {refs.single.$2.id: {'id': '01c0-uuid', 'url': '/u'}};
      });
      expect(diminta!.single.$1, 'calon-1');
      expect(out, {ph.values.single: '01c0-uuid'});
    });
  });

  group('unggah dokumen petani ke petani_dokumen_files', () {
    late FakeApi tr;
    late NocoApi api;
    late SubmitService svc;
    late MemEv evs;

    setUp(() async {
      tr = FakeApi();
      api = NocoApi(tr);
      api.token = 't';
      svc = SubmitService(api: api, store: MemStore(), userId: 7);
      evs = MemEv();
      await svc.load();
    });

    test('create ke petani_dokumen_files, lalu update tautan submission', () async {
      final ktp = _doc('ktp.jpg', 'ktp');
      final kk = _doc('kk.jpg', 'kk');
      await evs.put('calon-1', ktp, Uint8List.fromList([1, 2, 3, 4]));
      await evs.put('calon-1', kk, Uint8List.fromList([5, 6, 7, 8]));

      final up = await svc.uploadPetaniDocs([('calon-1', ktp), ('calon-1', kk)], evs,
          submissionId: 'sub-9', beneficiaryId: 'B-77');

      expect(tr.uploaded.map((u) => u['path']), ['petani_dokumen_files:create', 'petani_dokumen_files:create'],
          reason: 'bukan `attachments`');
      expect(up[ktp.id]!['id'], 'pdk-1');
      expect(up[kk.id]!['id'], 'pdk-2');

      expect(tr.updates.length, 2);
      expect(tr.updates.first['path'], 'petani_dokumen_files:update');
      expect(tr.updates.first['query'], {'filterByTk': 'pdk-1'});
      final body = tr.updates.first['body'] as Map;
      expect(body['submissionId'], 'sub-9');
      expect(body['kategori'], 'KTP');
      expect(body['beneficiaryId'], 'B-77');
      expect((body['meta'] as Map)['name'], 'ktp.jpg');
      expect((tr.updates.last['body'] as Map)['kategori'], 'KK');
    });

    test('kategori foto_petani -> FOTO', () async {
      final foto = _doc('wajah.jpg', 'foto_petani');
      await evs.put('calon-1', foto, Uint8List.fromList([9]));
      await svc.uploadPetaniDocs([('calon-1', foto)], evs, submissionId: 'sub-1');
      expect((tr.updates.single['body'] as Map)['kategori'], 'FOTO');
    });

    test('dokumen yang sudah pernah terunggah tidak diunggah lagi (retry aman)', () async {
      final ktp = _doc('ktp.jpg', 'ktp');
      await evs.put('calon-1', ktp, Uint8List.fromList([1]));
      await svc.uploadPetaniDocs([('calon-1', ktp)], evs, submissionId: 'sub-1');
      await svc.uploadPetaniDocs([('calon-1', ktp)], evs, submissionId: 'sub-1');
      expect(tr.uploaded.length, 1);
      expect(tr.updates.length, 2, reason: 'tautan tetap dipastikan terpasang');
    });

    test('gagal unggah: exception naik (pengajuan tidak boleh dikirim tanpa dokumen)', () async {
      final ktp = _doc('ktp.jpg', 'ktp');
      await evs.put('calon-1', ktp, Uint8List.fromList([1]));
      tr.offline = true;
      await expectLater(
          svc.uploadPetaniDocs([('calon-1', ktp)], evs, submissionId: 'sub-1'),
          throwsA(isA<ApiOffline>()));
      expect(tr.updates, isEmpty);
    });

    test('file hilang dari perangkat: pesan jelas, bukan diam-diam dilewati', () async {
      final ktp = _doc('ktp.jpg', 'ktp'); // tidak di-put ke store
      await expectLater(
          svc.uploadPetaniDocs([('calon-1', ktp)], evs, submissionId: 'sub-1'),
          throwsA(predicate((e) => '$e'.contains('hilang dari perangkat'))));
      expect(tr.uploaded, isEmpty);
    });
  });

  group('payload pengajuan membawa tautan dokumen', () {
    test('evJsonPetani: UPLOADED + petani_file_id, tanpa attachment_id', () {
      final f = _doc('ktp.jpg', 'ktp');
      final belum = evJsonPetani(f, null);
      expect(belum['upload'], 'LOCAL_ONLY');
      expect(belum.containsKey('petani_file_id'), isFalse);

      // Placeholder negatif BUKAN bukti terunggah: dulu `att != null` sudah cukup untuk bilang
      // UPLOADED, padahal isinya masih angka negatif dan berkasnya di HP.
      final placeholder = evJsonPetani(f, {'id': -4});
      expect(placeholder['upload'], 'LOCAL_ONLY', reason: 'placeholder bukan bukti terunggah');
      expect(placeholder['petani_file_id'], -4, reason: 'placeholder tetap dibawa untuk ditukar saat Ajukan');

      final sudah = evJsonPetani(f, {'id': '01c0-uuid'});
      expect(sudah['upload'], 'UPLOADED');
      expect(sudah['petani_file_id'], '01c0-uuid');
      expect(sudah.containsKey('attachment_id'), isFalse,
          reason: 'attachment_id milik lampiran kegiatan; rv1_promote.js:199 menolak id non-angka');
    });

    test('pagar: payload yang masih menunjuk placeholder terdeteksi sebelum submit', () {
      final belum = {
        'petani': {'dokumen': [{'petani_file_id': -4}, {'petani_file_id': -5}]},
        'lp': {'lampiran': [-6]},
        'kebun': {'lat': -2.15, 'lng': 117.49}, // angka negatif sah, bukan rujukan
      };
      expect(bundleUnresolvedRefs(belum), [
        'payload.petani.dokumen[0].petani_file_id',
        'payload.petani.dokumen[1].petani_file_id',
        'payload.lp.lampiran[0]',
      ]);
      expect(bundleUnresolvedRefs({
        'petani': {'dokumen': [{'petani_file_id': '01c0-uuid'}]},
        'lp': {'lampiran': [6770]},
      }), isEmpty);
    });

    test('placeholder dokumen ditukar jadi id baris sebelum dikirim', () {
      final b = newBundle(localId: 'bd-3', acquisition: const {}, now: 'x');
      final ph = bundleAttachPetaniDocs(b, 'calon-1', [_doc('ktp.jpg', 'ktp')]);
      final payload = bundleResolveAttachments(
          {'petani': {'dokumen': [{'name': 'ktp.jpg', 'petani_file_id': ph.values.single}]}},
          {ph.values.single: '01c0-uuid'});
      final dok = ((payload['petani'] as Map)['dokumen'] as List).single as Map;
      expect(dok['petani_file_id'], '01c0-uuid');
      expect(jsonEncode(payload).contains('-1'), isFalse);
    });
  });
}
