// Ekspor payload bundel hasil penyusun app ke JSON, supaya bisa diuji validator server yang asli
// (seed/p1e_bundle_payload.test.js). Tes ini membuktikan bentuk payload app == bentuk yang dibaca server.
import 'dart:convert';
import 'dart:io';

import 'package:coco/bundle_send.dart';
import 'package:coco/bundle_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ekspor payload bundel untuk validasi server', () {
    KebunBundle mk({Map<String, dynamic>? sections, String tahun = '2018'}) => KebunBundle(
          localId: 'bd-abc',
          createdAt: '2026-11-16T01:00:00Z',
          acquisition: {
            'petani': {'mode': 'SIDX', 'beneficiary_id': '123', 'nama': 'Pak Tani'},
            'kebun': {
              'kampung_id': 'kg-1',
              'jenis_lahan_id': 'jl-1',
              'tahun_tanam': tahun,
              'polygon': {
                'type': 'Polygon',
                'coordinates': [
                  [
                    [100, -1],
                    [101, -1],
                    [101, -2],
                    [100, -2],
                    [100, -1]
                  ]
                ],
              },
            },
            'evidence': <dynamic>[],
            'tanggal_akuisisi': '2026-11-16',
          },
          sections: sections ?? {},
        );

    Map<String, dynamic> p(Map<String, dynamic>? s, {String tahun = '2018'}) =>
        bundlePayload(mk(sections: s, tahun: tahun),
            clientSubmissionId: 'cid-1', userId: 7, username: 'ian',
            app: {'version': '1.2.16', 'build': 19, 'env': 'stg'});

    final cases = [
      // kebun lama -> REHABILITATION, semua bagian tersedia
      {
        'name': 'rehab-akuisisi-saja',
        'payload': p(null),
        'expectAccept': true,
        'expectStream': 'REHABILITATION',
      },
      {
        'name': 'rehab-dengan-lp',
        'payload': p({
          // bentuk lp yang sah menurut lpEval: date, pct 0-100, notes wajib
          'lp': {'date': '2026-11-16', 'pct': 40, 'notes': 'Bersih gulma baris 1-3'}
        }),
        'expectAccept': true,
        'expectStream': 'REHABILITATION',
      },
      // Catatan (owner 2026-11-20): kasus "kebun baru (DEVELOPMENT) + bagian GAP harus ditolak AVAIL"
      // SUDAH TIDAK BERLAKU -- penilaian GAP kini boleh ikut untuk semua stream di jalur bundel, jadi
      // pembangun payload app pun tidak lagi membuang bagian GAP untuk kebun baru.
      // Penerimaan DEV+GAP diuji di sisi server: seed/p1e_bundle_build.test.js (kasus 8b + kasus 9).
      // Di harness ini tidak bisa diuji karena payload GAP-nya harus lengkap dulu (konteks semu tanpa
      // versi GAP), sehingga lebih jujur diuji di tempat yang memang punya konteks itu.
      // tahun tanpa tanggal -> PRESERVATION
      {
        'name': 'tahun-saja-preservation',
        'payload': p(null, tahun: '2024'),
        'expectAccept': true,
        'expectStream': 'PRESERVATION',
      },
      // tahun kosong -> ditolak aturan akuisisi (wajib)
      {
        'name': 'tahun-kosong-ditolak',
        'payload': p(null, tahun: ''),
        'expectErr': 'Tahun tanam wajib diisi',
      },
    ];

    final out = File('build/bundle_payload.json');
    out.parent.createSync(recursive: true);
    out.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(cases));
    expect(out.existsSync(), isTrue);
    // ignore: avoid_print
    print('ditulis: ${out.path} (${cases.length} kasus)');
  });
}
