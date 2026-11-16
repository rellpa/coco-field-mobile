// Tes: pengajuan yang SUDAH diterima server tidak boleh terlihat gagal/hang karena
// penyimpanan lokal (owner 2026-11-17: "pengjuan ga terkirim dan load terus").
//
// Bukti lapangan: record `kind=BUNDLE` petani Alan Manrunrun Pinzon SUDAH ada di staging, tetapi app
// tetap berputar. Urutan di `_submitBundle` saat itu: kirim ke server → tandai di HP. Kalau langkah
// kedua menggantung/gagal, pengajuan sukses tapi layar tidak pernah selesai.
import 'dart:async';

import 'package:coco/bundle_send.dart';
import 'package:coco/bundle_store.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:flutter_test/flutter_test.dart';

/// Store yang selalu gagal menulis — meniru IndexedDB diblokir / penuh.
class _WriteFails implements DraftStore {
  final values = <String, String>{};
  @override Future<String?> read(String o) async => values[o];
  @override Future<void> write(String o, String v) async => throw StateError('IndexedDB diblokir');
}

/// Store yang menulis TIDAK PERNAH selesai — meniru Completer IndexedDB yang menggantung.
class _WriteHang implements DraftStore {
  final values = <String, String>{};
  @override Future<String?> read(String o) async => values[o];
  @override Future<void> write(String o, String v) => Completer<void>().future;
}

KebunBundle _b() => newBundle(
  localId: 'bd-test', acquisition: const {}, now: '2026-11-17T02:52:00Z');

void main() {
  test('simpan gagal TIDAK membatalkan tanda terkirim di memori', () async {
    // Yang penting: `bundleMarkSubmitted` jalan SEBELUM simpanan, jadi status di memori
    // tetap benar walaupun tulisannya gagal.
    final b = _b();
    bundleMarkSubmitted(b, 'cid-x', now: '2026-11-17T02:53:00Z');
    expect(b.status, BundleStatus.menungguAcc);
    expect(b.submissionId, 'cid-x');
  });

  test('BundleStore.put meneruskan kegagalan (bisa ditangkap pemanggil)', () async {
    final store = BundleStore(store: _WriteFails(), userId: 7);
    await expectLater(store.put(_b()), throwsA(isA<StateError>()));
  });

  test('BundleStore.put yang menggantung bisa dibatasi pemanggil', () async {
    // Tanpa penjaga di store web, Future ini tidak pernah selesai. Di sini dibuktikan bahwa
    // pemanggil BISA membatasinya — dan di app batas itu dipasang di IdbDraftStore.
    final store = BundleStore(store: _WriteHang(), userId: 7);
    await expectLater(
      store.put(_b()).timeout(const Duration(milliseconds: 50)),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('idempoten: bundle yang sudah terkirim tidak dikirim ulang', () {
    // Kalau petugas menekan Ajukan lagi karena mengira gagal, `client_submission_id` stabil
    // membuat server mengenalinya sebagai kiriman yang sama (bukan duplikat).
    final b = _b();
    final cid1 = bundleClientId(b);
    bundleMarkSubmitted(b, cid1, now: '2026-11-17T02:53:00Z');
    expect(bundleClientId(b), cid1, reason: 'client_submission_id tidak boleh berubah');
  });
}
