// Tes penyusun payload bundel (doc 140 langkah 3).
//
// Yang paling penting diuji: BENTUK payload harus sama dengan yang dibaca p1e_bundle.js & p1c_monev.js.
// Kalau bentuknya melenceng, bundel ditolak server dengan pesan yang membingungkan.
import 'package:coco/acquisition_rules.dart' show uuidV4Pattern;
import 'package:coco/bundle_send.dart';
import 'package:coco/bundle_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final today = DateTime.utc(2026, 11, 16);

  KebunBundle mk({Map<String, dynamic>? sections, String tahun = '2018', BundleStatus? st}) => KebunBundle(
        localId: 'bd-abc',
        status: st ?? BundleStatus.lokal,
        createdAt: '2026-11-16T01:00:00Z',
        acquisition: {
          'petani': {'mode': 'SIDX', 'beneficiary_id': '123', 'nama': 'Pak Tani'},
          'kebun': {'kampung_id': 'kg-1', 'jenis_lahan_id': 'jl-1', 'tahun_tanam': tahun},
        },
        sections: sections ?? {},
      );

  group('bentuk payload', () {
    test('akuisisi + sections sejajar, tanpa kebun_id', () {
      final b = mk(sections: {
        'lp': {'date': '2026-11-18', 'pct': 40, 'notes': 'gulma'},
        'lt': {'date': '2026-11-18', 'n': 3},
      });
      final p = bundlePayload(b, clientSubmissionId: 'cid-1', userId: 7, username: 'ian');

      expect(p['kind'], 'BUNDLE');
      expect(p['client_submission_id'], 'cid-1');
      expect(p['bundle_local_id'], 'bd-abc');
      expect(p.containsKey('kebun_id'), isFalse,
          reason: 'bundel untuk kebun yang belum terdaftar, kebun_id harus absen');
      expect(p['acquisition'], b.acquisition);
      // bagian ditaruh SEJAJAR, bukan bersarang di bawah 'sections'
      expect(p['sections'], ['lp', 'lt']);
      expect(p['lp'], {'date': '2026-11-18', 'pct': 40, 'notes': 'gulma'});
      expect(p['lt'], {'date': '2026-11-18', 'n': 3});
      // urutan section mengikuti AVAIL, bukan urutan penyimpanan
      expect(p['sections'], ['lp', 'lt']);
    });

    test('urutan bagian selalu AVAIL, bukan urutan input', () {
      final b = mk(sections: {
        'vt': {'lines': [{'line_id': 'l1', 'h': 1, 'm': 0, 't': 0}]},
        'gap': {'answers': {'p1': 'r1'}},
        'lp': {'date': '2026-11-18', 'pct': 10},
      });
      final p = bundlePayload(b, clientSubmissionId: 'cid', userId: 1, username: 'u');
      expect(p['sections'], ['gap', 'lp', 'vt'],
          reason: 'gap lebih dulu dari lp, lp lebih dulu dari vt');
    });

    test('bagian kosong TIDAK dikirim (server menolak bagian kosong)', () {
      final b = mk(sections: {
        'lp': {'date': '2026-11-18', 'pct': 10},
        'gap': <String, dynamic>{},
        'req': <dynamic>[],
        'yield': '',
      });
      final p = bundlePayload(b, clientSubmissionId: 'cid', userId: 1, username: 'u');
      expect(p['sections'], ['lp']);
      expect(p.containsKey('gap'), isFalse);
      expect(p.containsKey('req'), isFalse);
      expect(p.containsKey('yield'), isFalse);
    });

    test('bagian tak dikenal diabaikan (tidak meneruskan sampah ke server)', () {
      final b = mk(sections: {'lp': {'date': '2026-11-18', 'notes': 'x'}, 'zzz': {'a': 1}, 'acquisition': {'x': 1}});
      final p = bundlePayload(b, clientSubmissionId: 'cid', userId: 1, username: 'u');
      expect(p['sections'], ['lp']);
      expect(p.containsKey('zzz'), isFalse);
      expect(p['acquisition'], b.acquisition, reason: 'acquisition tidak boleh tertimpa sections');
    });

    test('app meta hanya ikut bila ada (bentuk sama dengan kiriman lain)', () {
      final b = mk(sections: {'lp': {'date': '2026-11-18', 'notes': 'x'}});
      final p1 = bundlePayload(b, clientSubmissionId: 'cid', userId: 1, username: 'u');
      expect(p1.containsKey('app'), isFalse);
      final p2 = bundlePayload(b, clientSubmissionId: 'cid', userId: 1, username: 'u',
          app: {'version': '1.2.16', 'build': 19, 'env': 'stg'});
      expect(p2['app'], {'version': '1.2.16', 'build': 19, 'env': 'stg'});
    });

    test('submitted_by berisi id + username', () {
      final p = bundlePayload(mk(), clientSubmissionId: 'cid', userId: 42, username: 'petugas');
      expect(p['submitted_by'], {'id': 42, 'username': 'petugas'});
    });
  });

  group('bagian yang tercatat', () {
    test('bundleFilledSections mengikuti AVAIL dan membuang yang kosong', () {
      final b = mk(sections: {
        'vt': {'lines': [{'line_id': 'l1', 'h': 1}]},
        'gap': {'answers': {'p1': 'r1'}},
        'dmp': <String, dynamic>{},
      });
      expect(bundleFilledSections(b), ['gap', 'vt']);
    });

    test('bundel tanpa bagian: sections kosong, tetap sah (akuisisi saja)', () {
      final p = bundlePayload(mk(), clientSubmissionId: 'cid', userId: 1, username: 'u');
      expect(p['sections'], isEmpty);
      expect(p['acquisition'], isNotNull);
    });
  });

  group('kapan boleh diajukan', () {
    test('LOKAL tanpa akuisisi: ditolak', () {
      final b = KebunBundle(localId: 'bd-x', createdAt: '2026-11-16T00:00:00Z', acquisition: {});
      expect(bundleSubmitBlocker(b), 'Akuisisi belum diisi');
    });

    test('LOKAL dengan akuisisi: boleh', () {
      expect(bundleSubmitBlocker(mk(), today: today), isNull);
    });

    test('MENUNGGU_ACC: ditahan (jangan kirim dobel)', () {
      expect(bundleSubmitBlocker(mk(st: BundleStatus.menungguAcc), today: today),
          'Bundle sudah diajukan, menunggu ACC');
    });

    test('DITOLAK: boleh diajukan ulang setelah dikoreksi', () {
      expect(bundleSubmitBlocker(mk(st: BundleStatus.ditolak), today: today), isNull);
    });
  });

  group('status setelah kirim & review', () {
    test('kirim sukses -> MENUNGGU_ACC + submissionId', () {
      final b = bundleMarkSubmitted(mk(), 'sub-1', now: '2026-11-16T02:00:00Z');
      expect(b.status, BundleStatus.menungguAcc);
      expect(b.submissionId, 'sub-1');
      expect(b.updatedAt, '2026-11-16T02:00:00Z');
    });

    test('REJECTED dari server -> DITOLAK', () {
      expect(bundleApplyReview(mk(), 'REJECTED', now: 'x').status, BundleStatus.ditolak);
    });

    test('PENDING_REVIEW / kosong: status tidak berubah', () {
      for (final s in ['PENDING_REVIEW', '', '  ']) {
        expect(bundleApplyReview(mk(), s, now: 'x').status, BundleStatus.lokal, reason: '"$s"');
      }
    });

    test('APPROVED: tetap menungguAcc (kebun sudah pindah ke server), tidak jadi hilang', () {
      final b = bundleApplyReview(mk(st: BundleStatus.menungguAcc), 'APPROVED', now: 'x');
      expect(b.status, BundleStatus.menungguAcc);
    });
  });

  group('penyerapan bagian ke bundel', () {
    test('GAP diserap ke bentuk yang dibaca server (version_no, scope, answers peta)', () {
      final b = mk(tahun: '2018');
      bundleAbsorbGap(b, {
        'kind': 'GAP', 'client_submission_id': 'g1',
        'kebun_id': 'bd-abc', 'scope_code': 'FULL',
        'formula_version': 3, 'answers': [
          {'parameter_id': 'p1', 'rubric_id': 'r2'},
          {'parameter_id': 'p2', 'rubric_id': 'r1'},
        ],
        'notes': '  agak kering  ',
      }, now: '2026-11-16T05:00:00Z');
      expect(b.sections['gap'], {
        'version_no': 3, 'scope': 'FULL',
        'answers': {'p1': 'r2', 'p2': 'r1'}, 'note': 'agak kering',
      });
      expect(bundleFilledSections(b), ['gap']);
      expect(b.updatedAt, '2026-11-16T05:00:00Z');
    });

    test('Monev: hanya bagian yang ada isinya, ditaruh sejajar', () {
      final b = mk(tahun: '2018');
      bundleAbsorbMonev(b, {
        'kind': 'MONEV', 'sections': ['lp', 'req', 'vt'],
        'lp': {'date': '2026-11-16', 'pct': 40, 'notes': 'gulma'},
        'req': [{'item': 'a'}],
        'vt': <String, dynamic>{},   // kosong -> jangan diserap
        'tanggal_monev': '2026-11-16',
      }, now: 'now');
      expect(bundleFilledSections(b), ['req', 'lp'], reason: 'vt kosong, _tanggal bukan bagian');
      expect(b.sections['lp'], {'date': '2026-11-16', 'pct': 40, 'notes': 'gulma'});
      expect(b.sections['_tanggal_monev'], '2026-11-16');
    });

    test('Monev kedua menimpa bagian yang sama, tidak menduplikasi', () {
      final b = mk(tahun: '2018');
      bundleAbsorbMonev(b, {'sections': ['lp'], 'lp': {'pct': 10}}, now: 'n1');
      bundleAbsorbMonev(b, {'sections': ['lp'], 'lp': {'pct': 90}}, now: 'n2');
      expect(b.sections['lp'], {'pct': 90});
      expect(bundleFilledSections(b), ['lp']);
    });

    test('tanggal kunjungan tidak ditimpa oleh Monev berikutnya', () {
      final b = mk();
      bundleAbsorbMonev(b, {'sections': ['lp'], 'lp': {'pct': 10}, 'tanggal_monev': '2026-11-16'}, now: 'n');
      bundleAbsorbMonev(b, {'sections': ['lp'], 'lp': {'pct': 20}, 'tanggal_monev': '2026-12-01'}, now: 'n');
      expect(b.sections['_tanggal_monev'], '2026-11-16');
    });

    test('bagian asing di payload Monev diabaikan', () {
      final b = mk();
      bundleAbsorbMonev(b, {'sections': ['zzz', 'acquisition'], 'zzz': {'a': 1}}, now: 'n');
      expect(bundleFilledSections(b), isEmpty);
    });

    test('payload yang diserap DITERIMA penyusun payload bundel', () {
      final b = mk(tahun: '2018');
      bundleAbsorbGap(b, {'scope_code': 'FULL', 'formula_version': 1,
        'answers': [{'parameter_id': 'p1', 'rubric_id': 'r1'}], 'notes': ''}, now: 'n');
      bundleAbsorbMonev(b, {'sections': ['lp'], 'lp': {'date': '2026-11-16', 'pct': 5, 'notes': 'x'}}, now: 'n');
      final p = bundlePayload(b, clientSubmissionId: 'cid', userId: 1, username: 'u');
      expect(p['sections'], ['gap', 'lp']);
      expect(p['gap']['scope'], 'FULL');
      expect(p['gap']['answers'], {'p1': 'r1'});
      expect(p['lp']['pct'], 5);
      // _tanggal_monev tidak boleh ikut sebagai kunci bagian
      expect(p.containsKey('_tanggal_monev'), isFalse);
    });
  });

  group('clientSubmissionId bundel stabil', () {
    test('id sama saat dipanggil berkali-kali (retry tidak bikin pengajuan ganda)', () {
      final b = mk();
      final a = bundleClientId(b);
      final c = bundleClientId(b);
      expect(a, c);
      expect(uuidV4Pattern.hasMatch(a), isTrue);
    });

    test('id bertahan setelah bundel disimpan & dibaca ulang', () {
      final b = mk();
      final a = bundleClientId(b);
      final again = KebunBundle.fromJson(b.toJson())!;
      expect(bundleClientId(again), a);
    });

    test('submissionId yang sudah ada dipakai lebih dulu', () {
      final b = mk();
      b.submissionId = 'sub-existing';
      expect(bundleClientId(b), 'sub-existing');
    });

    test('id tidak pernah muncul sebagai bagian Monev', () {
      final b = mk(sections: {'lp': {'pct': 10}});
      bundleClientId(b);
      expect(bundleFilledSections(b), ['lp'], reason: '_client_submission_id bukan bagian');
      final p = bundlePayload(b, clientSubmissionId: bundleClientId(b), userId: 1, username: 'u');
      expect(p.containsKey('_client_submission_id'), isFalse);
    });
  });
}
