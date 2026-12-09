// Tes bug owner 2026-11-23 dari device mobile (Android APK + iOS web shortcut):
//
//   1. "akuisisi bundle ... 'Gagal menyimpan di HP. Null check operator used on a null value'"
//      → penyerapan modul ke bundel memanggil `payload(const {})`; `uploaded[e.id]!` meledak setiap
//        kali modul punya evidence. Isian modul jadi tidak pernah tersimpan → field keulang terus.
//   2. "jam di card pengajuan ... harusnya 08:44 tapi yang tertampil 00:44"
//      → waktu disimpan UTC dan `timeLabel` memakai jam mentah; header & halaman Akun sudah
//        `.toLocal()`.
//   3. "hapus draft pengajuan gabisa kehapus ... cuma dibawa ke homepage"
//      → halaman detail tidak punya jalur hapus sama sekali.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coco/bundle_send.dart';
import 'package:coco/bundle_store.dart';
import 'package:coco/evidence.dart';
import 'package:coco/home_page.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/monev.dart';
import 'package:coco/server.dart' show SessionUser;

class _Store implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async => v[o] = s;
}

const _me = SessionUser(id: 7, username: 'wiwin', nickname: 'Wiwin', roles: ['plantpemandu']);

void main() {
  group('penyerapan modul ke bundel tidak meledak walau evidence belum di-upload', () {
    test('payload dengan peta upload kosong tetap jalan (dulu: Null check operator)', () {
      final d = MonevDraft.create(
        const MonevKebun(id: 'bd-x', label: 'Alan', stream: 'PRESERVATION', streamCurrent: 'PRESERVATION'),
        today: '2026-11-23',
        gapVersion: 0,
      );
      d.sections = {'lt'};
      d.lt.n = 40;
      // Evidence ada di HP tapi BELUM di-upload (memang begitu saat penyerapan offline).
      d.evidence = [
        const EvidenceFile(id: 'ev1', name: 'foto.jpg', sizeBytes: 10, sha256: 'x',
            mime: 'image/jpeg', source: 'camera'),
      ];

      // INTI TES: dulu baris ini melempar "Null check operator used on a null value".
      final p = d.payload(const {}, userId: _me.id, username: _me.username);
      expect(p['sections'], contains('lt'));
      // Evidence yang belum ter-upload tidak boleh menghasilkan id palsu.
      expect(p['lampiran'], isEmpty);
    });

    test('penyerapan benar-benar mengisi bagian bundel', () async {
      final st = _Store();
      final bs = BundleStore(store: st, userId: _me.id);
      await bs.put(KebunBundle(localId: 'bd-y', createdAt: '2026-11-23T00:00:00Z', acquisition: {
        'petani': {'nama': 'Alan'},
      }));
      final d = MonevDraft.create(
        const MonevKebun(id: 'bd-y', label: 'Alan', stream: 'PRESERVATION', streamCurrent: 'PRESERVATION'),
        today: '2026-11-23',
        gapVersion: 0,
      );
      d.sections = {'lt'};
      d.lt.n = 12;
      d.evidence = [
        const EvidenceFile(id: 'ev1', name: 'foto.jpg', sizeBytes: 10, sha256: 'x',
            mime: 'image/jpeg', source: 'camera'),
      ];

      final b = (await bs.get('bd-y'))!;
      bundleAbsorbMonev(b, d.payload(const {}, userId: _me.id, username: _me.username), now: 'now');
      await bs.put(b);

      final saved = (await bs.get('bd-y'))!;
      expect(saved.sections.containsKey('lt'), isTrue, reason: 'isian modul harus sampai ke bundel');
      expect((saved.sections['lt'] as Map)['n'], 12);
    });
  });

  group('jam kartu pengajuan memakai waktu lokal (WITA), bukan UTC', () {
    test('08:44 WITA tidak tampil sebagai 00:44', () {
      // 08:44 WITA = 00:44 UTC. Itu yang dikirim server sebagai `at`.
      final utc = DateTime.utc(2026, 11, 23, 0, 44);
      final now = DateTime(2026, 11, 23, 12, 0);
      final label = timeLabel(utc, now);
      expect(label, startsWith('Hari ini'));
      expect(label, endsWith('.44'), reason: 'menit tidak berubah, jam harus +8');
      // 00:44 UTC = 08:44 WITA di zona perangkat uji (WITA). Bila mesin uji bukan WITA, cukup
      // pastikan labelnya SAMA dengan hasil `.toLocal()` — bukan jam mentah UTC.
      final expectHm = '${utc.toLocal().hour.toString().padLeft(2, '0')}.44';
      expect(label, endsWith(expectHm));
      expect(label.contains('00.44') && utc.toLocal().hour != 0, isFalse,
          reason: 'jam UTC mentah tidak boleh tampil');
    });

    test('tanggal tetap benar setelah konversi zona', () {
      final now = DateTime(2026, 11, 23, 12);
      expect(timeLabel(DateTime.utc(2026, 11, 23, 1), now), startsWith('Hari ini'));
    });
  });

  group('hapus draft pengajuan dari daftar benar-benar menghapus', () {
    testWidgets('draft akuisisi hilang dari HP setelah dikonfirmasi', (t) async {
      t.view.physicalSize = const Size(1080, 2600);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);

      final st = _Store();
      // Satu draft akuisisi tersimpan di HP.
      st.v['fx'] = '{"drafts":[{"petani":"Alan Manrunrun","kampung":"Meraang","kampungId":"k1",'
          '"jenisId":"j1","tahun":"2018","petaniMode":"lama","petaniId":"p1"}],"savedAt":"2026-11-23T00:00:00Z"}';

      await t.pumpWidget(MaterialApp(
        home: HomePage(owner: 'fx', store: st, user: _me, now: DateTime(2026, 11, 23, 12)),
      ));
      await t.pumpAndSettle();

      // Buka kartu draft → halaman detail.
      final card = find.textContaining('Akuisisi · Alan');
      expect(card, findsOneWidget);
      await t.tap(card);
      await t.pumpAndSettle();

      // Tombol hapus HARUS ada di halaman detail (dulu tidak ada sama sekali).
      expect(find.byKey(const Key('detailDelete')), findsOneWidget);
      await t.tap(find.byKey(const Key('detailDelete')));
      await t.pumpAndSettle();

      expect(find.text('Hapus draft akuisisi ini?'), findsOneWidget);
      await t.tap(find.byKey(const Key('itemConfirmDelete')));
      await t.pumpAndSettle();

      // INTI TES: simpanan HP tidak lagi memuat draft itu.
      final raw = await st.read('fx');
      expect(raw ?? '', isNot(contains('Alan Manrunrun')),
          reason: 'dulu tombol hanya kembali ke beranda, draft tetap ada di HP');
    });
  });
}
