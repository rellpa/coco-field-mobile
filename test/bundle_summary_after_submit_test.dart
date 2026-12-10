// Owner 2026-12-10 (flow bundel):
//  1. "setelah selesai input dan simpan dan berhasil terunggah semua dari bundle, formnya balik ke
//     homepage";
//  2. "pengajuan yang sudah berhasil itu ketika dibuka hanya berupa summary aja bukan berupa form
//     lagi yang bisa diresubmit edit dll";
//  3. dua alur (langsung dari awal / simpan dulu lalu buka lagi) diperlakukan sama;
//  tambahan: ringkasan menampilkan detail tiap bagian yang diisi + lampirannya.
import 'package:coco/bundle_hub.dart';
import 'package:coco/bundle_send.dart';
import 'package:coco/bundle_store.dart';
import 'package:coco/bundle_summary.dart';
import 'package:coco/evidence.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

EvidenceFile _file(String name, {int size = 12345, String category = catDokumentasi, String source = 'camera'}) =>
    EvidenceFile(
      id: '11111111-1111-4111-8111-111111111111',
      name: name,
      sizeBytes: size,
      sha256: 'a' * 64,
      mime: 'image/jpeg',
      source: source,
      category: category,
    );

KebunBundle _bundle({
  BundleStatus status = BundleStatus.lokal,
  Map<String, dynamic> sections = const {},
  List<Map<String, dynamic>> meta = const [],
}) =>
    KebunBundle(
      localId: 'bd-x',
      status: status,
      submissionId: status == BundleStatus.menungguAcc ? 'sub-1' : '',
      createdAt: '2026-12-10T01:00:00Z',
      updatedAt: status == BundleStatus.menungguAcc ? '2026-12-10T03:30:00Z' : '',
      acquisition: {
        'petani': {
          'mode': 'BARU',
          'nama': 'Budi',
          'nik': '6271000000000001',
          'dokumen': [
            {'name': 'ktp.jpg', 'sizeBytes': 9000, 'category': 'ktp', 'source': 'camera'},
          ],
        },
        'kebun': {
          'kampung': 'Sukamaju',
          'tahun_tanam': '2026-11-10',
          'jenis_lahan': 'Lahan KBK',
          'area_ha_hp': 1.4,
          'polygon': {
            'type': 'Polygon',
            'coordinates': [
              [
                [1.0, 2.0],
                [1.1, 2.1],
                [1.2, 2.2],
              ]
            ],
          },
        },
        'evidence': [
          {'name': 'kebun.jpg', 'attachment_id': -2},
        ],
      },
      sections: sections,
      attachmentMeta: meta,
    );

Map<String, dynamic> _meta(int p, EvidenceFile f, {String store = 'evidence_monev'}) =>
    {'p': p, 'dir': 'draft-1', 'store': store, 'file': f.toJson()};

void main() {
  group('ringkasan (fungsi)', () {
    test('hanya bagian yang DIISI yang muncul, urut bundle', () {
      final b = _bundle(sections: {
        'lp': {'date': '2026-12-10', 'pct': 40},
        'gap': {'answers': {'p1': 'r1'}, 'scope': 'FULL'},
        'lt': {'date': '2026-12-10'}, // cuma tanggal -> dianggap kosong
      });
      final s = bundleSummarySections(b);
      expect(s.map((x) => x.key), ['acquisition', 'gap', 'lp']);
      expect(s[1].rows.any((r) => r.label == 'Jawaban' && r.value.contains('1')), isTrue);
      expect(s[2].rows.any((r) => r.label == 'Lahan siap (%)' && r.value == '40'), isTrue);
    });

    test('lampiran per bagian diambil dari placeholder negatif di payload', () {
      final f = _file('foto_lp.jpg');
      final b = _bundle(
        sections: {
          'lp': {'date': '2026-12-10', 'pct': 40, 'lampiran': [-1]},
        },
        meta: [_meta(-1, f)],
      );
      final s = bundleSummarySections(b);
      final lp = s.firstWhere((x) => x.key == 'lp');
      expect(lp.files.map((x) => x.name), ['foto_lp.jpg']);
      expect(lp.files.single.sizeLabel, isNotEmpty);
      // ktp.jpg + kebun.jpg (akuisisi) + foto_lp.jpg (seksi LP)
      expect(bundleSummaryFileCount(s), 3);
    });

    test('akuisisi: dokumen petani ikut tampil walau belum terkirim ke server', () {
      final b = _bundle();
      final acq = bundleSummarySections(b).first;
      expect(acq.files.map((x) => x.name), containsAll(['ktp.jpg', 'kebun.jpg']));
      expect(acq.rows.any((r) => r.label == 'Batas kebun' && r.value == '3 titik'), isTrue);
      // nama dari payload tetap dipakai walau attachmentMeta tidak memuat placeholder-nya
      expect(acq.files.firstWhere((f) => f.name == 'kebun.jpg').sizeBytes, 0);
    });
  });

  group('hub setelah diajukan', () {
    Future<void> pumpHub(WidgetTester t, KebunBundle b,
        {Future<String?> Function(KebunBundle)? onSubmit, Future<void> Function(String)? onFill}) async {
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              key: const Key('openHub'),
              onPressed: () => Navigator.push(c, MaterialPageRoute(
                  builder: (_) => BundleHubPage(
                        bundle: b,
                        today: DateTime.utc(2026, 12, 10),
                        onFill: onFill ?? (_) async {},
                        onSubmit: onSubmit,
                        reload: () async => b,
                      ))),
              child: const Text('buka'),
            ),
          ),
        ),
      ));
      await t.tap(find.byKey(const Key('openHub')));
      await t.pumpAndSettle();
    }

    testWidgets('MENUNGGU_ACC: ringkasan berisi rincian bagian + lampiran, tanpa aksi edit', (t) async {
      final b = _bundle(
        status: BundleStatus.menungguAcc,
        sections: {
          'lp': {'date': '2026-12-10', 'pct': 40, 'lampiran': [-1]},
        },
        meta: [_meta(-1, _file('foto_lp.jpg'))],
      );
      await pumpHub(t, b);
      expect(find.text('Ringkasan pengajuan'), findsOneWidget);
      expect(find.byKey(const Key('sum-acquisition')), findsOneWidget);
      expect(find.byKey(const Key('sum-lp')), findsOneWidget);
      // bagian yang tidak diisi tidak muncul
      expect(find.byKey(const Key('sum-lt')), findsNothing);
      // detail + lampiran terbaca
      expect(find.textContaining('Lahan siap'), findsOneWidget);
      expect(find.text('foto_lp.jpg'), findsOneWidget);
      expect(find.byKey(const Key('sumFileTotal')), findsOneWidget);
      // tidak ada jalan untuk mengubah/mengirim ulang
      expect(find.byKey(const Key('hubSubmit')), findsNothing);
      expect(find.byKey(const Key('hubDelete')), findsNothing);
    });

    testWidgets('MENUNGGU_ACC: baris bagian tidak bisa diketuk', (t) async {
      final tapped = <String>[];
      final b = _bundle(
        status: BundleStatus.menungguAcc,
        sections: {
          'lp': {'date': '2026-12-10', 'pct': 40},
        },
      );
      await pumpHub(t, b, onFill: (k) async => tapped.add(k));
      expect(find.byKey(const Key('hub-lp')), findsNothing,
          reason: 'mode ringkasan tidak menampilkan baris yang bisa diisi');
      expect(tapped, isEmpty);
    });

    testWidgets('DITOLAK: tetap bisa diperbaiki dan diajukan ulang', (t) async {
      final tapped = <String>[];
      var sent = 0;
      final b = _bundle(
        status: BundleStatus.ditolak,
        sections: {
          'lp': {'date': '2026-12-10', 'pct': 40},
        },
      );
      await pumpHub(t, b,
          onFill: (k) async => tapped.add(k),
          onSubmit: (_) async {
            sent++;
            return null;
          });
      expect(find.text('Kunjungan ini'), findsOneWidget);
      await t.tap(find.byKey(const Key('hub-lp')));
      await t.pumpAndSettle();
      expect(tapped, ['lp']);
      expect(find.byKey(const Key('hubSubmit')), findsOneWidget);
      await t.tap(find.byKey(const Key('hubSubmit')));
      await t.pumpAndSettle();
      expect(sent, 1);
    });

    testWidgets('ajukan sukses dari alur mana pun: hub ditutup, kembali ke halaman asal', (t) async {
      final b = _bundle(sections: {
        'lp': {'date': '2026-12-10', 'pct': 40},
      });
      await pumpHub(t, b, onSubmit: (_) async => null);
      await t.tap(find.byKey(const Key('hubSubmit')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('hubSubmit')), findsNothing);
      expect(find.byKey(const Key('openHub')), findsOneWidget,
          reason: 'setelah sukses petugas harus mendarat lagi di halaman sebelumnya (beranda)');
    });

    testWidgets('ajukan gagal: tetap di hub, pesan error terbaca', (t) async {
      final b = _bundle(sections: {
        'lp': {'date': '2026-12-10', 'pct': 40},
      });
      await pumpHub(t, b, onSubmit: (_) async => 'Belum terkirim: sinyal hilang');
      await t.tap(find.byKey(const Key('hubSubmit')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('hubSendError')), findsOneWidget);
      expect(find.textContaining('Belum terkirim'), findsOneWidget);
    });

    test('alur "langsung" dan "simpan dulu" memakai aturan yang sama', () {
      // Keduanya berakhir sebagai KebunBundle dengan status yang sama, jadi perlakuan UI-nya
      // ditentukan oleh status — bukan oleh dari mana bundel itu dibuat.
      final draft = _bundle();
      final submitted = _bundle(status: BundleStatus.menungguAcc, sections: {
        'lp': {'date': '2026-12-10', 'pct': 40},
      });
      expect(bundleSubmitBlocker(draft), isNull);
      expect(bundleSubmitBlocker(submitted), isNotNull);
      expect(bundleFilledSections(draft), isEmpty);
      expect(bundleFilledSections(submitted), ['lp']);
    });
  });
}
