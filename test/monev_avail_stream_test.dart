import 'package:flutter_test/flutter_test.dart';
import 'package:coco/monev.dart';
import 'package:coco/monev_dev.dart';

// Owner 2026-11-16: pencatatan per stream dibuka (opsi A).
// LT/LP/VT tidak lagi hanya DEVELOPMENT dan sifatnya OPSIONAL: tersedia untuk stream apa pun,
// tapi tidak wajib dipilih. Stream UNKNOWN (kebun belum ada data tahun tanam) disamakan dengan
// stream lain.
// Owner 2026-11-16 (v32): 'dmp' DIBUKA untuk semua stream. Master aktivitas dampingan hanya punya
// baris PRESERVATION/REHABILITATION, tetapi bagian dmp juga memuat hama & penyakit yang tidak
// difilter stream -> untuk stream tanpa master, bagian ini tetap dipakai mencatat hama/penyakit.
// Patokan: web B9 v32 + server p1c_monev.js AVAIL (sama persis).
// Test ini mengunci paritas ketiga tempat itu supaya tidak mundur diam-diam.
void main() {
  const lpv = ['lp', 'lt', 'vt'];

  test('AVAIL: LP/LT/VT tersedia untuk semua stream', () {
    for (final s in ['DEVELOPMENT', 'PRESERVATION', 'REHABILITATION', 'UNKNOWN']) {
      final av = monevAvail[s]!;
      for (final x in lpv) {
        expect(av.contains(x), isTrue, reason: '$s harus punya bagian $x');
      }
    }
  });

  test('AVAIL: bagian khusus stream tetap tidak bocor', () {
    // Bagian budidaya Preservation tidak boleh muncul di kebun Development.
    // v32: 'dmp' DIKELUARKAN dari daftar ini karena sekarang tersedia untuk semua stream.
    for (final x in ['gap', 'req', 'yield']) {
      expect(monevAvail['DEVELOPMENT']!.contains(x), isFalse, reason: 'DEVELOPMENT tidak boleh punya $x');
      expect(monevAvail['PRESERVATION']!.contains(x), isTrue, reason: 'PRESERVATION harus punya $x');
    }
    // UTIL global (tidak terikat stream): ada di semua stream termasuk UNKNOWN.
    for (final s in ['DEVELOPMENT', 'PRESERVATION', 'REHABILITATION', 'UNKNOWN']) {
      expect(monevAvail[s]!.contains('util'), isTrue, reason: '$s harus punya util');
    }
  });

  test('AVAIL v32: dmp tersedia untuk semua stream (hama/penyakit tetap bisa dicatat)', () {
    for (final s in ['DEVELOPMENT', 'PRESERVATION', 'REHABILITATION', 'UNKNOWN']) {
      expect(monevAvail[s]!.contains('dmp'), isTrue, reason: '$s harus punya dmp');
    }
    // DEVELOPMENT hanya bertambah dmp; tidak ada bagian budidaya lain yang bocor.
    expect(monevAvail['DEVELOPMENT'], ['lp', 'lt', 'vt', 'util', 'dmp']);
  });

  test('AVAIL: stream tak dikenal ikut aturan stream lain (8 bagian)', () {
    // UNKNOWN = kebun yang belum ada data tahun tanam. Aturannya sama persis dengan stream lain;
    // v32 tidak ada lagi bagian yang dikecualikan.
    expect(monevAvail['UNKNOWN'], ['gap', 'req', 'yield', 'util', 'lp', 'lt', 'vt', 'dmp']);
  });

  test('LP/LT/VT opsional: tidak memilihnya bukan pelanggaran aturan', () {
    // sections kosong -> yang gagal hanya "wajib pilih minimal satu", bukan karena stream.
    final d = MonevDraft(
      id: 'e1000000-0000-4000-8000-000000000009',
      kebunId: 'kb', kebunLabel: 'KB', stream: 'PRESERVATION',
      date: '2026-11-16', sections: <String>{},
    );
    final p = d.payload({}, userId: 7, username: 'u');
    expect(p['sections'], isEmpty);
    expect(p.containsKey('lt'), isFalse);
    expect(p.containsKey('lp'), isFalse);
  });

  test('LP/LT/VT bisa dipakai tanpa bagian stream lain', () {
    final d = MonevDraft(
      id: 'e1000000-0000-4000-8000-00000000000a',
      kebunId: 'kb', kebunLabel: 'KB', stream: 'PRESERVATION',
      date: '2026-11-16', sections: {'lt'},
      lt: LtDraft(
        date: '2026-11-16', n: 120,
        pts: [
          [119.6, -4.1],
        ],
        reason: 'koreksi hasil ukur lapangan',
      ),
    );
    final p = d.payload({}, userId: 7, username: 'u');
    expect(p['sections'], ['lt']);
    final lt = p['lt'] as Map;
    expect(lt['n'], 120);
    expect(lt['points'], [
      [119.6, -4.1],
    ]);
    expect(lt['reason'], 'koreksi hasil ukur lapangan');
  });
}
