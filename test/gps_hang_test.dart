// Tes: GPS tidak boleh membuat form macet (owner 2026-11-17).
//
// Gejala yang dilaporkan: "aku coba final ajukan tapi loading terus nih (baik kondisi online atau
// offline)". Dua kondisi sama = bukan jaringan.
//
// Akar masalahnya `geolocator_web` 4.1.4: `timeLimit` diteruskan ke `PositionOptions.timeout` dalam
// MIKRODETIK padahal API browser mengharapkan MILIDETIK. Dengan `timeLimit: 30 detik` browser
// menunggu ~8,3 jam. Karena GPS dipanggil di `_save()` — yang jalan sebelum pengajuan — form
// menggantung dengan `_saving = true` dan tombol Ajukan mati, online maupun offline.
//
// Tes di bawah memakai sumber lokasi yang MENGGANTUNG SELAMANYA (meniru bug itu) untuk membuktikan
// lapisan kita sendiri sudah membatasi waktunya, bukan bergantung pada plugin.
import 'dart:async';

import 'package:coco/main.dart';
import 'package:coco/polygon_editor.dart';
import 'package:coco/server.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _HangGps implements LocationSource {
  const _HangGps();
  @override
  Future<GpsFix> current() => Completer<GpsFix>().future; // tidak pernah selesai
}

class _Mem implements DraftStore {
  final values = <String, String>{};
  @override Future<String?> read(String o) async => values[o];
  @override Future<void> write(String o, String v) async => values[o] = v;
}

void main() {
  test('sumber lokasi yang menggantung dibatasi, tidak selamanya', () async {
    const src = GeolocatorSource(timeLimit: Duration(milliseconds: 50));
    // GeolocatorSource sendiri sudah membungkus tiap panggilan dengan timeout.
    // Di lingkungan tes tanpa plugin, panggilan pertama gagal cepat — yang penting TIDAK menggantung.
    final started = DateTime.now();
    await expectLater(
      src.current().catchError((Object _) => const GpsFix(0, 0, 0)),
      completes,
    );
    expect(DateTime.now().difference(started).inSeconds, lessThan(5),
        reason: 'tidak boleh menunggu berjam-jam seperti bug timeLimit mikrodetik');
  });

  testWidgets('Simpan draft TIDAK macet saat GPS menggantung', (tester) async {
    // Inti perbaikan: GPS menggantung -> penyimpanan tetap selesai, tombol tidak mati.
    final store = _Mem();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(
      owner: 'fixture', store: store, mapTiles: false,
      location: const _HangGps(),
      user: const SessionUser(id: 7, username: 'ian', roles: ['plant_ff']),
    )));
    await tester.pumpAndSettle();

    // Inti: GPS menggantung, penyimpanan tetap selesai.
    await tester.tap(find.byKey(const Key('saveDraft')));
    // Batas waktu lokasi 30 detik; di tes kita majukan waktu supaya tidak benar-benar menunggu.
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();

    // Penyimpanan harus tetap terjadi walau lokasi tidak pernah kembali.
    expect(store.values.containsKey('fixture'), isTrue,
        reason: 'lokasi tidak boleh menahan penyimpanan draft');
  });

  testWidgets('pesan lokasi gagal ditulis, bukan diam', (tester) async {
    final store = _Mem();
    await tester.pumpWidget(MaterialApp(home: AcquisitionDraftPage(
      owner: 'fixture', store: store, mapTiles: false,
      location: const _HangGps(),
      user: const SessionUser(id: 7, username: 'ian', roles: ['plant_ff']),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('saveDraft')));
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.textContaining('Lokasi belum didapat'), findsWidgets);
  });
}
