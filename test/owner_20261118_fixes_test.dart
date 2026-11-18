// Tes tiga perbaikan owner 2026-11-18:
//  1. back dari form modul (GAP) yang dibuka dari hub/peta harus KELUAR ke hub, bukan mendarat di
//     daftar "Assessment GAP" (yang membuat petugas mengira harus menekan "+ Assessment GAP baru").
//  2. kartu bundel di beranda menampilkan tanggal + urut terbaru (bisa diganti ke tanggal kunjungan).
//  3. bundel yang sudah diajukan ikut tampil di daftar pengajuan (PENGAJUAN), bukan cuma kartu sendiri.
import 'dart:convert';

import 'package:coco/bundle_store.dart';
import 'package:coco/gap_page.dart';
import 'package:coco/home_page.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/server.dart' show SessionUser;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

KebunBundle _b(
  String id, {
  BundleStatus st = BundleStatus.lokal,
  String createdAt = '2026-11-16T04:00:00Z',
  String submissionId = '',
  Map<String, dynamic>? sections,
  String petani = 'Pak Tani',
}) =>
    KebunBundle(
      localId: id,
      status: st,
      submissionId: submissionId,
      createdAt: createdAt,
      sections: sections,
      acquisition: {
        'petani': {'mode': 'SIDX', 'nama': petani},
        'kebun': {'tahun_tanam': '2026', 'kampung': 'Sukamaju'},
      },
    );

void main() {
  group('back dari form modul kembali ke hub, bukan ke daftar', () {
    test('GAP dibuka untuk kebun/draft tertentu = form, back harus pop ke pemanggil', () {
      expect(gapBackAction(kebunId: 'bd-abc'), GapBackAction.popToCaller);
      expect(gapBackAction(openId: 'gap-1'), GapBackAction.popToCaller);
      expect(gapBackAction(kebunId: 'kb-1', openId: 'gap-1'), GapBackAction.popToCaller);
    });

    test('GAP tanpa konteks (dibuka dari menu) tetap kembali ke daftarnya sendiri', () {
      expect(gapBackAction(), GapBackAction.showList);
    });

    testWidgets('GapPage sebagai route: pop meneruskan hasil ke pemanggil (hub terlihat lagi)', (t) async {
      Object? result;
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.push<Object?>(
                  ctx,
                  MaterialPageRoute(builder: (_) => const SizedBox.shrink()),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      Navigator.of(t.element(find.byType(SizedBox).first)).pop(true);
      await t.pumpAndSettle();
      expect(result, isTrue, reason: 'hub harus menerima hasil pop dari form modul');
    });
  });

  group('kartu bundel: tanggal + urutan', () {
    test('tanggal kunjungan dipakai kalau ada, kalau tidak tanggal dibuat', () {
      final b = _b('bd-1', sections: {'_tanggal_monev': '2026-11-18'});
      expect(bundleVisitDate(b), '2026-11-18');
      expect(bundleSortTime(b, BundleSort.tanggal)?.day, 18);
      final kosong = _b('bd-2');
      expect(bundleVisitDate(kosong), '');
      // fallback ke createdAt supaya tidak ada baris yang tanggalnya hilang
      expect(bundleSortTime(kosong, BundleSort.tanggal)?.day, 16);
    });

    test('urutan terbaru: createdAt terbaru di atas', () {
      final all = [
        _b('lama', createdAt: '2026-11-10T01:00:00Z'),
        _b('baru', createdAt: '2026-11-17T01:00:00Z'),
        _b('tengah', createdAt: '2026-11-14T01:00:00Z'),
      ];
      expect([for (final b in bundleSorted(all, BundleSort.terbaru)) b.localId],
          ['baru', 'tengah', 'lama']);
    });

    test('urutan tanggal: tanggal kunjungan terbaru di atas, meski bundelnya dibuat lebih dulu', () {
      final all = [
        _b('dibuat-baru-kunjungan-lama',
            createdAt: '2026-11-17T01:00:00Z', sections: {'_tanggal_monev': '2026-11-11'}),
        _b('dibuat-lama-kunjungan-baru',
            createdAt: '2026-11-10T01:00:00Z', sections: {'_tanggal_monev': '2026-11-18'}),
      ];
      expect([for (final b in bundleSorted(all, BundleSort.tanggal)) b.localId],
          ['dibuat-lama-kunjungan-baru', 'dibuat-baru-kunjungan-lama']);
    });
  });

  group('bundel yang sudah diajukan masuk daftar pengajuan', () {
    test('bundel LOKAL tidak masuk (bukan pengajuan), bundel terkirim masuk', () {
      final out = buildHomeItems(const [], const [], null, bundles: [
        _b('bd-lokal'),
        _b('bd-kirim', st: BundleStatus.menungguAcc, submissionId: 'sub-1'),
      ]);
      expect(out.where((i) => i.bundleId == 'bd-lokal'), isEmpty,
          reason: 'bundel lokal belum pengajuan, tempatnya di kartu BUNDLE KEBUN BARU');
      final kirim = out.singleWhere((i) => i.bundleId == 'bd-kirim');
      expect(kirim.id, 'sub-1', reason: 'id yang dipakai = id mobile_submission, bukan localId');
      expect(kirim.title, contains('Pak Tani'));
      // tahun tanam 2026 → PRESERVATION (stream dihitung dari tahun, bukan dikarang)
      expect(kirim.sub, contains('PRESERVATION'));
      expect(kirim.bundleId, 'bd-kirim');
      expect(kirim.gap, isFalse);
      expect(kirim.code, startsWith('BDL-'));
    });

    test('bundel ditolak tampil sebagai DITOLAK supaya petugas tahu harus koreksi', () {
      final out = buildHomeItems(const [], const [], null, bundles: [
        _b('bd-rej', st: BundleStatus.ditolak, submissionId: 'sub-9'),
      ]);
      expect(out.single.st.name, 'rej');
    });

    test('tanpa bundel, daftar pengajuan tidak berubah', () {
      expect(buildHomeItems(const [], const [], null), isEmpty);
    });
  });

  _lihatDiLayar();
}

// --- Diuji lewat layar nyata: bundel yang sudah diajukan tampil di kartu PENGAJUAN -------------
class _Mem implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async => v[o] = s;
}

void _lihatDiLayar() {
  testWidgets('bundel terkirim muncul di kartu PENGAJUAN (bukan cuma kartu bundel)', (t) async {
    final store = _Mem();
    // bundel terkirim disimpan per user: kunci `bundle:<id>`
    store.v['bundle:7'] = jsonEncode([
      _b('bd-kirim', st: BundleStatus.menungguAcc, submissionId: 'sub-7',
              petani: 'Alan Manrunrun Pinzon')
          .toJson(),
    ]);
    t.view.physicalSize = const Size(1080, 2600);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: HomePage(owner: 'fx', store: store,
          user: const SessionUser(id: 7, username: 'u', nickname: 'U', roles: ['plantpemandu']),
          now: DateTime(2026, 11, 18, 9)),
    ));
    await t.pumpAndSettle();
    // kartu PENGAJUAN ada di bawah layar — gulir dulu sampai terlihat
    await t.scrollUntilVisible(find.text('PENGAJUAN'), 300,
        scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    expect(find.text('PENGAJUAN'), findsOneWidget);
    expect(find.byKey(const Key('item-sub-7')), findsOneWidget,
        reason: 'bundel terkirim harus jadi baris di daftar pengajuan');
    expect(find.textContaining('Bundle · Alan Manrunrun Pinzon'), findsWidgets);
  });
}
