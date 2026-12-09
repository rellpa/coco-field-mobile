// L2/L3 (doc 208 §M2/§M3) — lampiran modul harus ikut bundel, walau belum diunggah.
//
// Aturan yang dikunci di sini:
//   • serap ke bundel TIDAK mengunggah apa pun (harus bisa offline);
//   • tiap file dicatat di `attachmentMeta` (folder HP + metadata) dan diwakili placeholder negatif;
//   • payload bagian memakai placeholder itu, bukan `[]` — kalau `[]`, server menerima bundel tanpa
//     lampiran dan foto petugas hilang tanpa jejak;
//   • saat Ajukan, placeholder ditukar jadi id server;
//   • serap berulang tidak menggandakan metadata.
import 'package:coco/bundle_send.dart';
import 'package:coco/bundle_store.dart';
import 'package:coco/evidence.dart';
import 'package:flutter_test/flutter_test.dart';

EvidenceFile _f(String id, {String name = 'x.jpg'}) => EvidenceFile(
      id: id,
      name: name,
      sizeBytes: 10,
      sha256: 'a' * 64,
      mime: 'image/jpeg',
      source: 'camera',
    );

KebunBundle _bundle() => KebunBundle(
      localId: 'bd-uji',
      createdAt: '2026-12-09T00:00:00Z',
      acquisition: const {'petani': {'mode': 'SIDX', 'nama': 'A'}},
    );

const _fid1 = '11111111-2222-4333-8444-555555555551';
const _fid2 = '11111111-2222-4333-8444-555555555552';

void main() {
  group('L2 · lampiran yang diserap tidak boleh hilang', () {
    test('bundleAttachFiles mencatat file + memberi placeholder negatif', () {
      final b = _bundle();
      final ph = bundleAttachFiles(b, 'draft-1', [_f(_fid1), _f(_fid2)]);

      expect(ph, hasLength(2));
      expect(ph.values.every((v) => v < 0), isTrue,
          reason: 'placeholder negatif supaya tidak pernah bentrok dengan id server');
      expect(ph.values.toSet(), hasLength(2), reason: 'tiap file dapat placeholder berbeda');
      expect(b.attachmentMeta, hasLength(2));
      expect(b.attachmentMeta.first['dir'], 'draft-1');
    });

    test('serap berulang tidak menggandakan metadata', () {
      final b = _bundle();
      final a = bundleAttachFiles(b, 'draft-1', [_f(_fid1)]);
      final c = bundleAttachFiles(b, 'draft-1', [_f(_fid1)]);

      expect(b.attachmentMeta, hasLength(1));
      expect(c[_fid1], a[_fid1], reason: 'placeholder yang sama dipakai ulang');
    });

    test('file baru setelah file lama dapat placeholder berbeda', () {
      final b = _bundle();
      final a = bundleAttachFiles(b, 'd', [_f(_fid1)]);
      final c = bundleAttachFiles(b, 'd', [_f(_fid2)]);
      expect(a[_fid1], isNot(c[_fid2]));
      expect(b.attachmentMeta, hasLength(2));
    });

    test('bundleUploadRefs: folder HP ikut, jadi byte-nya bisa dibaca saat Ajukan', () {
      final b = _bundle();
      bundleAttachFiles(b, 'draft-1', [_f(_fid1)]);
      final refs = bundleUploadRefs(b);

      expect(refs, hasLength(1));
      expect(refs.single.$1, 'draft-1');
      expect(refs.single.$2.id, _fid1);
    });

    test('metadata lampiran bertahan saat bundel dibaca ulang dari HP', () {
      final b = _bundle();
      bundleAttachFiles(b, 'draft-1', [_f(_fid1)]);
      final lagi = KebunBundle.fromJson(b.toJson());
      expect(lagi!.attachmentMeta, hasLength(1));
      expect(lagi.attachmentMeta.single['dir'], 'draft-1');
    });

    test('bundel lama tanpa attachmentMeta tetap terbaca', () {
      final json = _bundle().toJson()..remove('attachmentMeta');
      final b = KebunBundle.fromJson(json);
      expect(b, isNotNull);
      expect(b!.attachmentMeta, isEmpty);
    });
  });

  group('L4 · placeholder ditukar jadi id server sebelum kirim', () {
    test('placeholder di dalam struktur bersarang ikut diganti', () {
      final payload = {
        'sections': ['lt', 'util'],
        'lt': {'lampiran': [-1]},
        'util': [
          {'line_id': 'L1', 'lampiran': [-2]},
        ],
        'gap': {
          'evidence': [
            {'id': _fid1, 'attachment_id': -1},
          ],
        },
      };
      final out = bundleResolveAttachments(payload, {-1: 6770, -2: 6771});

      expect((out['lt'] as Map)['lampiran'], [6770]);
      expect(((out['util'] as List).first as Map)['lampiran'], [6771]);
      expect((((out['gap'] as Map)['evidence'] as List).first as Map)['attachment_id'], 6770);
    });

    test('placeholder tanpa padanan dibiarkan — server yang menolak, bukan diam-diam lolos', () {
      final out = bundleResolveAttachments({'lt': {'lampiran': [-9]}}, const {});
      expect((out['lt'] as Map)['lampiran'], [-9]);
    });

    test('angka positif & data lain tidak diusik', () {
      final out = bundleResolveAttachments({
        'lt': {'n': 12, 'lampiran': [7000]},
        'bundle_local_id': 'bd-uji',
      }, {-1: 1});
      expect((out['lt'] as Map)['n'], 12);
      expect((out['lt'] as Map)['lampiran'], [7000]);
      expect(out['bundle_local_id'], 'bd-uji');
    });
  });

  group('L3 · GAP: evidence ikut tercatat', () {
    test('bundleAbsorbGap membawa evidence dari payload GAP', () {
      final b = _bundle();
      bundleAbsorbGap(b, {
        'kind': 'GAP',
        'formula_version': 3,
        'scope_code': 'FULL',
        'notes': 'catatan',
        'answers': [
          {'parameter_id': 'p1', 'rubric_id': 'r1'},
        ],
        'evidence': [
          {'id': _fid1, 'attachment_id': -1},
        ],
      }, now: '2026-12-09T00:00:00Z');

      final gap = b.sections['gap'] as Map;
      final ev = gap['evidence'] as List;
      expect(ev, hasLength(1));
      expect((ev.first as Map)['attachment_id'], -1);
      expect(gap['answers'], {'p1': 'r1'});
    });

    test('GAP tanpa evidence tetap membentuk bagian yang sah', () {
      final b = _bundle();
      bundleAbsorbGap(b, {
        'formula_version': 1,
        'scope_code': 'FULL',
        'answers': [
          {'parameter_id': 'p1', 'rubric_id': 'r1'},
        ],
      }, now: '2026-12-09T00:00:00Z');
      expect((b.sections['gap'] as Map).containsKey('evidence'), isFalse);
    });
  });

  group('L2 · bagian Monev memakai placeholder, bukan array kosong', () {
    test('bagian yang diserap tetap "terisi" walau lampirannya baru placeholder', () {
      final b = _bundle();
      b.sections['lt'] = {
        'date': '2026-12-09',
        'n': 10,
        'points': [],
        'lampiran': [-1],
      };
      expect(bundleSectionFilled('lt', b.sections['lt']), isTrue);
      expect(bundleFilledSections(b), contains('lt'));
    });
  });
  group('L2 · bagian yang dihapus tidak boleh meninggalkan lampiran yatim', () {
    test('bundleRemoveSection membuang metadata lampiran bagian itu', () {
      final b = _bundle();
      final ph = bundleAttachFiles(b, 'd-monev', [_f(_fid1)], store: 'evidence_monev');
      b.sections['lt'] = {'date': '2026-12-09', 'n': 4, 'lampiran': [ph[_fid1]]};
      expect(b.attachmentMeta, hasLength(1));

      bundleRemoveSection(b, 'lt');

      expect(b.sections.containsKey('lt'), isFalse);
      expect(b.attachmentMeta, isEmpty, reason: 'kalau tidak, file ikut terunggah tanpa bagiannya');
    });

    test('lampiran akuisisi tidak ikut terbuang saat bagian modul dihapus', () {
      final b = _bundle();
      bundleAttachFiles(b, 'd-acq', [_f(_fid1)]);
      // Akuisisi memang menaruh placeholder di payload akuisisi; tiru bentuk itu.
      b.acquisition = {
        ...b.acquisition,
        'evidence': [
          {'id': _fid1, 'attachment_id': b.attachmentMeta.single['p']},
        ],
      };
      final ph = bundleAttachFiles(b, 'd-monev', [_f(_fid2)], store: 'evidence_monev');
      b.sections['lt'] = {'date': '2026-12-09', 'n': 4, 'lampiran': [ph[_fid2]]};

      bundleRemoveSection(b, 'lt');

      expect(b.attachmentMeta, hasLength(1));
      expect((b.attachmentMeta.single['file'] as Map)['id'], _fid1);
    });
  });
}
