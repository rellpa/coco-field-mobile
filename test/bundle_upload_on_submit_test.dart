// L4 (doc 208 §M4) — "Ajukan bundel" WAJIB mengunggah lampiran dulu.
//
// Sebelum perbaikan, tombol Ajukan langsung `submit` tanpa unggah: semua `attachment_id` tetap
// null/LOCAL_ONLY di NocoBase, jadi foto petugas tidak pernah sampai (dibuktikan data staging:
// bundel 78c706d7 punya 3 evidence dengan attachment_id 0).
//
// Tes ini menguji jalur yang dipakai layar Ajukan (`bundleUploadAll` + `bundleResolveAttachments`)
// dengan pengunggah tiruan, jadi tidak butuh jaringan.
import 'package:coco/bundle_send.dart';
import 'package:coco/bundle_store.dart';
import 'package:coco/evidence.dart';
import 'package:coco/server.dart' show ApiOffline;
import 'package:coco/session.dart';
import 'package:flutter_test/flutter_test.dart';

const _fidA = '11111111-2222-4333-8444-5555555555a1';
const _fidB = '11111111-2222-4333-8444-5555555555b2';

EvidenceFile _f(String id) => EvidenceFile(
      id: id, name: 'f.jpg', sizeBytes: 10, sha256: 'a' * 64, mime: 'image/jpeg', source: 'camera',
    );

KebunBundle _bundle() => KebunBundle(
      localId: 'bd-ajukan',
      createdAt: '2026-12-09T00:00:00Z',
      acquisition: const {'petani': {'mode': 'SIDX', 'nama': 'A'}},
    );

void main() {
  group('L4 · Ajukan bundel mengunggah lampiran lalu mengisi id server', () {
    test('happy path: placeholder ditukar jadi id server di payload akhir', () async {
      final b = _bundle();
      final ph = bundleAttachFiles(b, 'draft-monev', [_f(_fidA)], store: 'evidence_monev');
      b.sections['lt'] = {'date': '2026-12-09', 'n': 5, 'points': [], 'lampiran': [ph[_fidA]]};

      final diunggah = <String>[];
      final byPh = await bundleUploadAll(b, upload: (refs, store) async {
        for (final r in refs) {
          diunggah.add('${r.$1}/${r.$2.id}');
        }
        return {
          for (var i = 0; i < refs.length; i++) refs[i].$2.id: {'id': 6770 + i},
        };
      });

      expect(diunggah, ['draft-monev/$_fidA'], reason: 'file asalnya harus dari folder modul');

      final payload = bundleResolveAttachments(
        bundlePayload(b, clientSubmissionId: 'cid-1', userId: 7, username: 'ian'),
        byPh,
      );
      final lt = payload['lt'] as Map;
      expect(lt['lampiran'], [6770], reason: 'id negatif harus sudah jadi id attachment server');
      expect((payload['acquisition'] as Map).keys, contains('petani'));
    });

    test('beberapa ruang lampiran diunggah terpisah sesuai store-nya', () async {
      final b = _bundle();
      bundleAttachFiles(b, 'draft-acq', [_f(_fidA)]); // evidence (akuisisi)
      bundleAttachFiles(b, 'draft-monev', [_f(_fidB)], store: 'evidence_monev');
      b.sections['lt'] = {'date': '2026-12-09', 'n': 5, 'lampiran': [b.attachmentMeta.last['p']]};

      final perStore = <String, int>{};
      final byPh = await bundleUploadAll(b, upload: (refs, store) async {
        perStore[store] = refs.length;
        return {for (final r in refs) r.$2.id: {'id': 7000 + refs.indexOf(r)}};
      });

      expect(perStore.keys.toSet(), {'evidence', 'evidence_monev'});
      expect(perStore['evidence'], 1);
      expect(perStore['evidence_monev'], 1);
      expect(byPh.values.every((v) => v >= 7000), isTrue);
    });

    test('unggah gagal (offline) -> exception naik, bundel tidak boleh terkirim', () async {
      final b = _bundle();
      bundleAttachFiles(b, 'draft-monev', [_f(_fidA)], store: 'evidence_monev');

      expect(
        () => bundleUploadAll(b, upload: (refs, store) async => throw const ApiOffline('tanpa sinyal')),
        throwsA(isA<ApiOffline>()),
        reason: 'kalau ini ditelan, bundel terkirim tanpa lampiran — persis bug yang diperbaiki',
      );
    });

    test('server tidak mengembalikan sebagian id -> placeholder tetap, server yang menolak', () async {
      final b = _bundle();
      final ph = bundleAttachFiles(b, 'draft-monev', [_f(_fidA)], store: 'evidence_monev');
      b.sections['lt'] = {'date': '2026-12-09', 'n': 5, 'lampiran': [ph[_fidA]]};

      // Pengunggah mengaku sukses tapi tidak mengembalikan apa pun.
      final byPh = await bundleUploadAll(b, upload: (refs, store) async => <String, Map<String, dynamic>>{});
      final payload = bundleResolveAttachments(
        bundlePayload(b, clientSubmissionId: 'cid', userId: 7, username: 'ian'), byPh);

      expect((payload['lt'] as Map)['lampiran'], [ph[_fidA]],
          reason: 'placeholder negatif sengaja dibiarkan supaya p1c menolak dengan pesan jelas');
    });

    test('bundel tanpa lampiran tetap bisa diajukan', () async {
      final b = _bundle();
      b.sections['yield'] = [
        {'date': '2026-12-09', 'qty': 100, 'type_id': 'T1'},
      ];
      final byPh = await bundleUploadAll(b, upload: (refs, store) async => const {});
      expect(byPh, isEmpty);
      final payload = bundleResolveAttachments(
        bundlePayload(b, clientSubmissionId: 'cid', userId: 7, username: 'ian'), byPh);
      expect(payload['sections'], contains('yield'));
    });
  });
}
