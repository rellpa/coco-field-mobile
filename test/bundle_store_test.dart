// Tes bundel kebun baru (doc 140 langkah 2): simpanan lokal + penggabungan ke daftar kebun.
// Fokus: (a) bentuk baris bundel sama dengan baris kebun server, (b) bundel tampil paling atas,
// (c) TANPA bundel hasilnya persis daftar server, (d) stream dihitung dari tahun tanam SEBELUM
// kebun lahir — sama dengan deriveStream server.
import 'dart:convert';

import 'package:coco/acquisition_rules.dart' show StreamCandidate;
import 'package:coco/bundle_store.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/monev.dart' show monevAvail;
import 'package:flutter_test/flutter_test.dart';

class _Mem implements DraftStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String owner) async => m[owner];
  @override
  Future<void> write(String owner, String value) async => m[owner] = value;
}

KebunBundle _b(String id, {String tahun = '2026', BundleStatus st = BundleStatus.lokal,
    String createdAt = '', Map<String, dynamic>? acq}) =>
    KebunBundle(
      localId: id,
      status: st,
      createdAt: createdAt.isEmpty ? '2026-11-16T04:00:00Z' : createdAt,
      acquisition: acq ??
          {
            'petani': {'mode': 'SIDX', 'nama': 'Pak Tani'},
            'kebun': {'tahun_tanam': tahun, 'kampung': 'Sukamaju'},
          },
    );

Map<String, dynamic> _row(String id) => {'id': id, 'label': 'KB-$id · x · y', 'stream': 'PRESERVATION',
    'streamCurrent': 'PRESERVATION', 'devFinal': false, 'contDone': false};

void main() {
  final now = DateTime.utc(2026, 11, 16);

  test('tanpa bundel: daftar server tidak berubah sama sekali', () {
    final server = [_row('a'), _row('b'), _row('c')];
    final out = mergeKebunWithBundles(server, const [], today: now);
    expect(out, server);
    // bukan objek yang sama (tidak ada mutasi balik ke pemanggil)
    out.removeLast();
    expect(server.length, 3);
  });

  test('bundel tampil paling atas, daftar server tetap utuh & berurutan', () {
    final server = [_row('a'), _row('b')];
    final out = mergeKebunWithBundles(server, [_b('bd-1')], today: now);
    expect(out.length, 3);
    expect(out.first['id'], 'bd-1');
    expect(out.first['bundle'], isTrue);
    expect([for (final r in out.skip(1)) r['id']], ['a', 'b']);
  });

  test('baris bundel berbentuk sama dengan baris kebun (pemakai lama tidak perlu tahu)', () {
    final out = bundleKebunRow(_b('bd-9'), today: now);
    for (final k in ['id', 'label', 'stream', 'streamCurrent', 'devFinal', 'contDone']) {
      expect(out.containsKey(k), isTrue, reason: 'harus punya $k');
    }
    expect(out['id'], 'bd-9');
    expect(out['label'], 'BUNDLE · belum diajukan · Pak Tani · Sukamaju');
    expect(out['devFinal'], isFalse);
    expect(out['contDone'], isFalse);
  });

  test('status bundel jadi label kode di baris pertama', () {
    expect(bundleKebunRow(_b('bd-1', st: BundleStatus.lokal))['label'],
        startsWith('BUNDLE · belum diajukan'));
    expect(bundleKebunRow(_b('bd-2', st: BundleStatus.menungguAcc))['label'],
        startsWith('MENUNGGU ACC'));
    expect(bundleKebunRow(_b('bd-3', st: BundleStatus.ditolak))['label'],
        startsWith('DITOLAK · perbaiki'));
  });

  test('urutan bundel: ditolak dulu, lalu lokal, menunggu ACC paling akhir', () {
    final out = mergeKebunWithBundles(const [], [
      _b('bd-acc', st: BundleStatus.menungguAcc, createdAt: '2026-11-16T09:00:00Z'),
      _b('bd-lok1', createdAt: '2026-11-16T01:00:00Z'),
      _b('bd-tol', st: BundleStatus.ditolak, createdAt: '2026-11-16T02:00:00Z'),
      _b('bd-lok2', createdAt: '2026-11-16T05:00:00Z'),
    ], today: now);
    expect([for (final r in out) r['id']], ['bd-tol', 'bd-lok2', 'bd-lok1', 'bd-acc']);
  });

  test('stream bundel dihitung dari tahun tanam SEBELUM kebun lahir', () {
    // Sama dengan deriveStream server: <6 bln DEV, <36 bln PRES, selebihnya REHAB.
    // PENTING: tahun saja dihitung dari 1 Januari, jadi '2026' pada Nov 2026 = 10 bulan
    // -> PRESERVATION, bukan DEVELOPMENT. Tanggal tepat dipakai bila perlu <6 bulan.
    expect(bundleStreamCode('2026-11-01', today: now), 'DEVELOPMENT');
    expect(bundleStreamCode('2026', today: now), 'PRESERVATION');
    expect(bundleStreamCode('2025', today: now), 'PRESERVATION');
    expect(bundleStreamCode('2020', today: now), 'REHABILITATION');
    expect(bundleStreamCode('', today: now), 'UNKNOWN');
    expect(bundleStreamCode('bukan tahun', today: now), 'UNKNOWN');
    expect(bundleStreamCode('2030', today: now), 'UNKNOWN'); // masa depan
    expect(_b('bd-x', tahun: '2025').stream(today: now), StreamCandidate.preservation);
  });

  test('simpanan: tulis, baca, ganti, hapus (per user)', () async {
    final mem = _Mem();
    final s = BundleStore(store: mem, userId: 7);
    expect(await s.load(), isEmpty);

    await s.put(_b('bd-1'));
    await s.put(_b('bd-2'));
    expect((await s.load()).length, 2);

    // put dengan localId sama = ganti, bukan duplikat
    final upd = _b('bd-1', st: BundleStatus.ditolak);
    await s.put(upd);
    final all = await s.load();
    expect(all.length, 2);
    expect(all.firstWhere((x) => x.localId == 'bd-1').status, BundleStatus.ditolak);

    // user lain tidak melihat bundel user ini
    expect(await BundleStore(store: mem, userId: 8).load(), isEmpty);

    await s.remove('bd-2');
    expect([for (final b in await s.load()) b.localId], ['bd-1']);
    expect(await s.get('bd-1'), isNotNull);
    expect(await s.get('bd-2'), isNull);
  });

  test('simpanan: data rusak tidak mematikan daftar kebun', () async {
    final mem = _Mem();
    await mem.write('bundle:7', '{bukan json');
    expect(await BundleStore(store: mem, userId: 7).load(), isEmpty);

    await mem.write('bundle:7', jsonEncode(['bukan map', {'localId': 'bukan-prefix'}]));
    expect(await BundleStore(store: mem, userId: 7).load(), isEmpty);

    // entri sah tetap terbaca walau ada sampah di sebelahnya
    await mem.write('bundle:7', jsonEncode(['sampah', _b('bd-ok').toJson()]));
    final all = await BundleStore(store: mem, userId: 7).load();
    expect([for (final b in all) b.localId], ['bd-ok']);
  });

  test('bundel bolak-balik JSON tanpa kehilangan isi', () {
    final b = _b('bd-1', tahun: '2026-11-01')
      ..sections['gap'] = {'scope': 'DEV', 'scores': [1, 2, 3]}
      ..sections['lp'] = {'luas': 1.5}
      ..sections['req'] = [
        {'item': 'kompos', 'n': 5}
      ];
    // tahun tepat <6 bulan -> Development (kebun baru); ini yang dipakai untuk bundel.

    final back = KebunBundle.fromJson(jsonDecode(jsonEncode(b.toJson())));
    expect(back, isNotNull);
    expect(back!.localId, b.localId);
    expect(back.status, b.status);
    expect(back.acquisition, b.acquisition);
    expect(back.sections, b.sections);
    expect(back.filledSections..sort(), ['gap', 'lp', 'req']);
    expect(back.stream().name.toUpperCase(), 'DEVELOPMENT');
  });

  test('bundel lama/asing ditolak saat dibaca', () {
    expect(KebunBundle.fromJson(null), isNull);
    expect(KebunBundle.fromJson({'version': 2, 'localId': 'bd-1'}), isNull);
    expect(KebunBundle.fromJson({'version': 1, 'localId': 'uuid-server'}), isNull);
  });

  test('id bundel tidak pernah dianggap id kebun server', () {
    expect(isBundleKebunId('bd-123'), isTrue);
    expect(isBundleKebunId('2364898a-df96-4bdf-a628-d0f9b4499487'), isFalse);
  });

  // --- poin 3 (owner 2026-11-16): bagian yang bergantung presisi ditahan ---------------
  group('bagian ditahan saat stream belum pasti', () {
    final today = DateTime.utc(2026, 11, 16);
    KebunBundle mk(String tahun) => KebunBundle(
          localId: 'bd-t', status: BundleStatus.lokal,
          createdAt: '2026-11-16T04:00:00Z',
          acquisition: {
            'kebun': {'tahun_tanam': tahun},
          },
        );

    test('tahun lampau: semua bagian stream terbuka', () {
      final b = mk('2018'); // REHABILITATION
      expect(b.stream(today: today), StreamCandidate.rehabilitation);
      expect(b.streamIsCertain(today: today), isTrue);
      final ok = bundleAllowedSections(b, today: today);
      final locked = bundleLockedSections(b, today: today);
      expect(locked, isEmpty);
      // semua yang AVAIL untuk stream itu boleh
      expect(ok, monevAvail['REHABILITATION']);
      expect(ok, containsAll(['gap', 'req', 'yield']));
    });

    test('tahun berjalan (presisi tahun): gap/req/yield ditahan', () {
      final b = mk('2026');
      expect(b.stream(today: today), StreamCandidate.preservation); // terbaca lebih tua
      expect(b.streamIsCertain(today: today), isFalse);
      final ok = bundleAllowedSections(b, today: today);
      final locked = bundleLockedSections(b, today: today);
      expect(ok, containsAll(['dmp', 'lp', 'lt', 'util', 'vt']));
      expect(ok, isNot(contains('gap')));
      expect(locked, containsAll(['gap', 'req', 'yield']));
      // tidak ada bagian yang hilang: terbuka + ditahan = AVAIL lengkap stream-nya
      expect(([...ok, ...locked]..sort()), ([...monevAvail['PRESERVATION']!]..sort()));
    });

    test('tanggal lengkap tahun berjalan: semua terbuka (Development)', () {
      final b = mk('2026-11-10');
      expect(b.stream(today: today), StreamCandidate.development);
      expect(b.streamIsCertain(today: today), isTrue);
      final ok = bundleAllowedSections(b, today: today);
      expect(bundleLockedSections(b, today: today), isEmpty);
      // DEVELOPMENT: bagian Monev-nya tanpa GAP + GAP di depan (modul berdiri sendiri, semua stream)
      expect(ok, ['gap', ...monevAvail['DEVELOPMENT']!]);
    });

    test('tahun kosong/keliru: hanya bagian aman', () {
      for (final v in ['', 'bukan tahun']) {
        final b = mk(v);
        expect(b.streamIsCertain(today: today), isFalse, reason: v);
        expect((bundleAllowedSections(b, today: today)..sort()),
            ([...bundleSafeSections]..sort()), reason: v);
      }
    });

    test('bundleSafeSections benar-benar irisan semua stream (bukan daftar karangan)', () {
      final inter = monevAvail.values
          .map((v) => v.toSet())
          .reduce((a, b) => a.intersection(b))
          .toList()
        ..sort();
      expect(([...bundleSafeSections]..sort()), inter);
      // dan bagian berisiko = sisa AVAIL, saat ini gap/req/yield
      expect((bundleRiskySections()..sort()), ['gap', 'req', 'yield']);
    });
  });
}
