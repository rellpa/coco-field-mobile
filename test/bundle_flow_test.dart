// Tes integrasi alur bundle (doc 140 langkah 3) — tanpa UI, tapi lewat lapisan yang sebenarnya
// dipakai app: BundleStore (simpanan) -> mergeKebunWithBundles (daftar kebun) -> bundleAbsorb* (isi)
// -> bundlePayload (kirim) -> bundleMarkSubmitted (status).
//
// Yang dibuktikan: bundel yang dibuat SETELAH sync tetap bisa dipilih & diisi, dan yang terkirim ke
// server bentuknya benar.
import 'package:coco/bundle_send.dart';
import 'package:coco/bundle_store.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:flutter_test/flutter_test.dart';

class _Mem implements DraftStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String owner) async => m[owner];
  @override
  Future<void> write(String owner, String value) async => m[owner] = value;
}

void main() {
  final today = DateTime.utc(2026, 11, 16);
  const uid = 7;

  // Baris kebun server yang sudah ter-sync sebelumnya.
  final serverRows = <Map<String, dynamic>>[
    {'id': 'kb-1', 'label': 'K-001 · Pak A', 'stream': 'PRESERVATION', 'streamCurrent': 'PRESERVATION',
      'devFinal': false, 'contDone': false},
  ];

  Future<(BundleStore, KebunBundle)> makeBundle(_Mem store, {String tahun = '2018'}) async {
    final bs = BundleStore(store: store, userId: uid);
    final b = newBundle(
      localId: '${bundleIdPrefix}test-1',
      now: '2026-11-16T01:00:00Z',
      acquisition: {
        'petani': {'mode': 'SIDX', 'beneficiary_id': '9', 'nama': 'Pak Baru'},
        'kebun': {'kampung_id': 'kg-1', 'jenis_lahan_id': 'jl-1', 'tahun_tanam': tahun},
      },
    );
    await bs.put(b);
    return (bs, b);
  }

  test('bundel baru langsung muncul di daftar kebun (paling atas)', () async {
    final store = _Mem();
    final (_, b) = await makeBundle(store);
    final reloaded = await BundleStore(store: store, userId: uid).load();
    final rows = mergeKebunWithBundles(serverRows, reloaded, today: today);

    expect(rows.length, 2);
    expect(rows.first['id'], b.localId, reason: 'bundel di atas');
    expect(rows.first['stream'], 'REHABILITATION');
    expect('${rows.first['label']}', contains('Pak Baru'));
    // baris server tetap utuh di bawahnya
    expect(rows.last['id'], 'kb-1');
  });

  test('bundel = kebun yang bisa diisi: id-nya dikenali sebagai bundel', () async {
    final store = _Mem();
    final (_, b) = await makeBundle(store);
    expect(isBundleKebunId(b.localId), isTrue);
    expect(isBundleKebunId('kb-1'), isFalse, reason: 'kebun server bukan bundel');
  });

  test('GAP + Monev diserap, lalu satu payload siap kirim', () async {
    final store = _Mem();
    final (bs, b) = await makeBundle(store);

    // 1. petugas isi GAP (payload bentuk layar GAP)
    bundleAbsorbGap(b, {
      'kind': 'GAP', 'client_submission_id': 'g-1', 'kebun_id': b.localId,
      'scope_code': 'FULL', 'formula_version': 2,
      'answers': [{'parameter_id': 'p1', 'rubric_id': 'r1'}], 'notes': 'kering',
    }, now: '2026-11-16T02:00:00Z');

    // 2. petugas isi Monev dengan LP
    bundleAbsorbMonev(b, {
      'kind': 'MONEV', 'sections': ['lp'], 'tanggal_monev': '2026-11-16',
      'lp': {'date': '2026-11-16', 'pct': 30, 'notes': 'babat'},
    }, now: '2026-11-16T03:00:00Z');
    await bs.put(b);

    // 3. susun payload kirim
    final again = (await BundleStore(store: store, userId: uid).get(b.localId))!;
    final cid = bundleClientId(again);
    final p = bundlePayload(again, clientSubmissionId: cid, userId: uid, username: 'ian');

    expect(p['sections'], ['gap', 'lp']);
    expect(p['gap']['scope'], 'FULL');
    expect(p['gap']['answers'], {'p1': 'r1'});
    expect(p['lp']['pct'], 30);
    expect(p['acquisition'], again.acquisition);
    expect(p.containsKey('kebun_id'), isFalse);
    // tanggal kunjungan tercatat tapi tidak jadi bagian
    expect(bundleVisitDate(again), '2026-11-16');
    expect(p['sections'], isNot(contains('_tanggal_monev')));
  });

  test('habis diajukan: status MENUNGGU_ACC, tombol Ajukan hilang, tidak bisa dobel', () async {
    final store = _Mem();
    final (bs, b) = await makeBundle(store);
    expect(bundleSubmitBlocker(b, today: today), isNull);

    final cid = bundleClientId(b);
    bundleMarkSubmitted(b, cid, now: '2026-11-16T04:00:00Z');
    await bs.put(b);

    final again = (await BundleStore(store: store, userId: uid).get(b.localId))!;
    expect(again.status, BundleStatus.menungguAcc);
    expect(again.submissionId, cid);
    expect(bundleSubmitBlocker(again, today: today), 'Bundle sudah diajukan, menunggu ACC');
  });

  test('ditolak: bisa dikoreksi lalu diajukan ulang dengan id yang sama', () async {
    final store = _Mem();
    final (bs, b) = await makeBundle(store);
    final cid = bundleClientId(b);
    bundleMarkSubmitted(b, cid, now: 'n1');
    bundleApplyReview(b, 'REJECTED', now: 'n2');
    await bs.put(b);

    final again = (await BundleStore(store: store, userId: uid).get(b.localId))!;
    expect(again.status, BundleStatus.ditolak);
    expect(bundleSubmitBlocker(again, today: today), isNull, reason: 'boleh diajukan ulang');
    expect(bundleClientId(again), cid, reason: 'id kiriman tetap, tidak bikin pengajuan ganda');
    // koreksi isi tetap bisa
    bundleAbsorbMonev(again, {'sections': ['lp'], 'lp': {'pct': 99}}, now: 'n3');
    expect(again.sections['lp'], {'pct': 99});
  });

  test('data bundel rusak tidak mematikan daftar kebun', () async {
    final store = _Mem();
    store.m['bundle:$uid'] = '{bukan json';
    final bundles = await BundleStore(store: store, userId: uid).load();
    expect(bundles, isEmpty);
    final rows = mergeKebunWithBundles(serverRows, bundles, today: today);
    expect(rows.length, 1, reason: 'baris server tetap tampil');
    expect(rows.first['id'], 'kb-1');
  });

  test('tanpa bundel: daftar kebun tidak berubah sama sekali', () async {
    final rows = mergeKebunWithBundles(serverRows, const [], today: today);
    expect(rows.length, serverRows.length);
    expect(rows.first['id'], 'kb-1');
  });
}
