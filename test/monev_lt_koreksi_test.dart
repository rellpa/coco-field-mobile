import 'package:flutter_test/flutter_test.dart';
import 'package:coco/monev_dev.dart';

// Koreksi lubang tanam opsi A (owner 2026-11-16):
// data lama TIDAK diubah. Catatan baru dibuat, lalu menggantikan hitungan lama.
// Test ini mengunci: (1) parsing riwayat + titik, (2) catatan VOIDED tidak jadi acuan,
// (3) nilai terakhir bisa disalin untuk prefill, (4) payload kiriman tetap membawa
// jumlah + koordinat + alasan (bukan update).
void main() {
  Map<String, dynamic> ltm({
    String id = 'lt1',
    String code = 'LT-KBN-20260101-1',
    String date = '2026-11-10',
    int? n = 816,
    String status = 'SAVED',
    List<List<double>>? pts,
    String reason = 'hitung ulang',
  }) =>
      {
        'id': id,
        'lt_code': code,
        'tanggal_lt_actual': date,
        'jumlah_lt_aktual': n,
        'status': status,
        'void_reason': status == 'VOIDED' ? 'salah input' : '',
        'change_reason': reason,
        'catatan_lt': 'catatan',
        'lt_points': pts == null ? null : {'type': 'MultiPoint', 'coordinates': pts},
        'ltSpecSpecId': null,
        'ltSizeSpecId': 's-30',
        'ltDistanceSpecId': 'd-3',
        'createdAt': '2026-11-10T02:00:00.000Z',
      };

  test('LtHist: titik dibaca dari GeoJSON MultiPoint (baris server apa adanya)', () {
    final h = LtHist.fromRow(ltm(pts: [
      [119.601, -4.101],
      [119.602, -4.102],
    ]));
    expect(h.n, 816);
    expect(h.pts.length, 2);
    expect(h.pts.first, [119.601, -4.101]);
    expect(h.alive, isTrue);
    expect(h.code, 'LT-KBN-20260101-1');
    expect(h.date, '2026-11-10');
  });

  test('LtHist: lt_points berbentuk string JSON juga terbaca', () {
    final raw = ltm();
    raw['lt_points'] = '{"type":"MultiPoint","coordinates":[[119.6,-4.1]]}';
    final h = LtHist.fromRow(raw);
    expect(h.n, 816);
    expect(h.pts, [
      [119.6, -4.1],
    ]);
  });

  test('LtHist: lt_points kosong/rusak tidak melempar', () {
    final raw = ltm();
    raw['lt_points'] = 'bukan json';
    expect(LtHist.fromRow(raw).pts, isEmpty);
    raw['lt_points'] = null;
    expect(LtHist.fromRow(raw).pts, isEmpty);
  });

  test('DevMeta: catatan VOIDED tidak dipakai sebagai acuan, tapi tetap terlihat', () {
    // Urutan seperti hasil fetchDevMeta: terbaru dulu. Yang terbaru VOIDED -> acuan jatuh ke yang SAVED.
    final meta = DevMeta(ltHist: [
      LtHist(id: 'c', date: '2026-11-16', n: 900, status: 'VOIDED', voidReason: 'salah input'),
      LtHist(id: 'b', date: '2026-11-12', n: 800, status: 'SAVED', pts: [
        [119.6, -4.1],
      ]),
      LtHist(id: 'a', date: '2026-11-10', n: 816, status: 'SAVED'),
    ]);
    expect(meta.ltLast?.id, 'b', reason: 'VOIDED tidak boleh jadi acuan');
    expect(meta.ltLastNNow, 800);
    expect(meta.ltHist.length, 3, reason: 'jejak lama harus tetap ada');
    expect(meta.ltHist.first.alive, isFalse);
  });

  test('DevMeta: tanpa riwayat -> ltLast null, tidak error', () {
    const meta = DevMeta();
    expect(meta.ltLast, isNull);
    expect(meta.ltLastN, isNull);
  });

  test('DevMeta: tahan cache lama yang belum punya ltHist', () {
    final m = DevMeta.fromJson({
      'lpN': 2, 'lpStart': '2026-11-01', 'lpLastPct': 50, 'lpLastDate': '2026-11-05',
      'specs': const [], 'geo': null, 'need': true, 'ltLastN': 700, 'ltLastDate': '2026-11-02',
      'lines': const [],
    });
    expect(m, isNotNull);
    expect(m!.ltHist, isEmpty);
    expect(m.ltLast, isNull);
    expect(m.ltLastN, 700, reason: 'nilai lama tetap terbaca dari cache versi sebelumnya');
  });

  test('payload koreksi: jumlah + koordinat + alasan ikut, hanya bagian lt', () {
    final lt = LtDraft(
      date: '2026-11-16',
      n: 800,
      size: 's-30',
      dist: 'd-3',
      reason: 'koreksi jumlah setelah diukur ulang',
      pts: [
        [119.601, -4.101],
        [119.602, -4.102],
      ],
    );
    final p = lt.payload(const {});
    expect(p['n'], 800);
    expect(p['points'], [
      [119.601, -4.101],
      [119.602, -4.102],
    ]);
    expect(p['reason'], 'koreksi jumlah setelah diukur ulang');
    expect(p['size_id'], 's-30');
    expect(p['dist_id'], 'd-3');
  });

  test('payload koreksi: titik saja tanpa jumlah juga sah (revisi koordinat)', () {
    final lt = LtDraft(date: '2026-11-16', pts: [
      [119.61, -4.11],
    ], reason: 'geser titik sesuai lapangan');
    final p = lt.payload(const {});
    expect(p['n'], isNull);
    expect(p['points'].length, 1);
    expect(p['reason'], 'geser titik sesuai lapangan');
  });
}
