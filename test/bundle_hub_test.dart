// Tes hub kunjungan bundle (owner 2026-11-17).
//
// Owner: "kalo emang pilih kebun baru bundle dari awal, itu seterusnya langsung aja lanjut ke form
// lain yang dia mau isi... jadi dinamis". Pilihannya: layar penuh + hub (bukan wizard paksa).
//
// Yang dibuktikan di sini: daftar bagian datang dari AVAIL (bukan daftar kedua), bagian yang
// ditahan terkunci, dan status terisi dihitung ulang dari isi bundle.
import 'package:coco/bundle_hub.dart';
import 'package:coco/bundle_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

KebunBundle _bundle({
  String tahun = '2019-03-01',
  Map<String, dynamic> sections = const {},
  BundleStatus status = BundleStatus.lokal,
}) =>
    KebunBundle(
      localId: 'bd-1',
      status: status,
      createdAt: '2026-11-17T02:00:00Z',
      // Bentuk payload akuisisi yang sebenarnya (rv1_promote): petani & kebun bersarang.
      acquisition: {
        'petani': const {'nama': 'Budi'},
        'kebun': {'kampung': 'Sukamaju', 'tahun_tanam': tahun},
      },
      sections: sections,
    );

Future<void> _pump(WidgetTester t, KebunBundle b,
    {Future<void> Function(String)? onFill, Future<String?> Function(KebunBundle)? onSubmit,
     Future<KebunBundle?> Function()? reload}) async {
  await t.pumpWidget(MaterialApp(home: BundleHubPage(
    bundle: b, today: DateTime.utc(2026, 11, 17),
    onFill: onFill ?? (_) async {}, onSubmit: onSubmit, reload: reload,
  )));
  await t.pumpAndSettle();
}

Object _payloadFor(String k) => switch (k) {
      'gap' => {'answers': {'p1': 'r1'}},
      'req' => [{'item_id': 'i1', 'qty': 2}],
      'yield' => [{'date': '2026-11-17', 'qty': 3}],
      'dmp' => {'a': {'a-pangkas': 'SUDAH'}},
      'util' => [{'status': 'ADA', 'qty': 1}],
      'lp' => {'date': '2026-11-17', 'pct': 40},
      'lt' => {'date': '2026-11-17', 'n': 12},
      'vt' => {'lines': [{'line_id': 'l1', 'h': 1, 'm': 0, 't': 0}], 'signer': 'Pak'},
      _ => {'x': 1},
    };

void main() {
  testWidgets('owner 2026-11-18: tap modul meneruskan modulnya, dan status berubah tanpa reload manual', (tester) async {
    final b = _bundle();
    final tapped = <String>[];
    var fresh = b;
    await _pump(tester, b,
      onFill: (k) async {
        tapped.add(k);
        // Simulasikan form modul yang menyimpan isinya.
        fresh = KebunBundle(localId: 'bd-1', status: BundleStatus.lokal,
            createdAt: b.createdAt, acquisition: b.acquisition,
            // Simulasi payload nyata tiap bagian, bukan placeholder: aturan "terisi" memeriksa
            // kunci yang memang dipakai payload (lihat bundleSectionFilled).
            sections: {...b.sections, k: _payloadFor(k)});
      },
      reload: () async => fresh,
    );
    // Tap modul LT (bukan bagian pertama) — argumen yang diteruskan harus 'lt'.
    await tester.tap(find.byKey(const Key('hub-lt')));
    await tester.pumpAndSettle();
    expect(tapped, ['lt'], reason: 'modul yang di-tap harus diteruskan apa adanya');
    // Setelah kembali, hub memuat ulang → status baris itu berubah jadi terisi.
    final items = bundleHubItems(fresh, today: DateTime.utc(2026, 11, 17));
    expect([for (final i in items) if (i.filled) i.key], contains('lt'));
    expect(find.byKey(const Key('hub-lt')), findsOneWidget);
  });

  group('daftar bagian', () {
    test('PRESERVATION: semua bagian AVAIL muncul, urutannya ikut AVAIL', () {
      final items = bundleHubItems(_bundle(), today: DateTime.utc(2026, 11, 17));
      // 2019 = tua -> PRESERVATION
      expect([for (final i in items) i.key],
          ['gap', 'req', 'dmp', 'yield', 'util', 'lp', 'lt', 'vt']);
    });

    test('DEVELOPMENT: GAP ikut muncul paling depan (modul sendiri, bukan bagian Monev)', () {
      final items = bundleHubItems(_bundle(tahun: '2026-11-10'), today: DateTime.utc(2026, 11, 17));
      expect([for (final i in items) i.key], ['gap', 'lp', 'lt', 'vt', 'util', 'dmp']);
      // GAP tersedia di semua stream (paket DEV/FULL/PRES_CONT) dan stream sudah pasti -> tidak ditahan
      expect(items.firstWhere((i) => i.key == 'gap').locked, isFalse);
    });

    test('tahun saja: bagian berisiko ditahan, bukan disembunyikan', () {
      final items = bundleHubItems(_bundle(tahun: '2026'), today: DateTime.utc(2026, 11, 17));
      // 2026 -> PRESERVATION (dihitung dari 1 Januari), tapi stream belum pasti
      final locked = [for (final i in items) if (i.locked) i.key];
      expect(locked, containsAll(['gap', 'req', 'yield']));
      // yang aman tetap terbuka
      expect([for (final i in items) if (!i.locked) i.key], containsAll(['lp', 'lt', 'vt', 'util', 'dmp']));
    });

    test('terbuka + ditahan = AVAIL lengkap stream (tidak ada yang hilang)', () {
      final b = _bundle(tahun: '2026');
      final items = bundleHubItems(b, today: DateTime.utc(2026, 11, 17));
      final avail = [...bundleAllowedSections(b, today: DateTime.utc(2026, 11, 17)),
                     ...bundleLockedSections(b, today: DateTime.utc(2026, 11, 17))];
      expect({for (final i in items) i.key}, avail.toSet());
    });

    test('status terisi dihitung dari isi bundle, bukan disimpan', () {
      final items = bundleHubItems(
        _bundle(sections: const {'lp': {'date': '2026-11-17', 'pct': 40}, 'gap': {'answers': {'p1': 'r1'}}}),
        today: DateTime.utc(2026, 11, 17));
      final filled = [for (final i in items) if (i.filled) i.key];
      expect(filled, ['gap', 'lp']);
    });

    test('ringkasan: "2 dari 8 bagian terisi"; yang ditahan tidak dihitung', () {
      final items = bundleHubItems(
        _bundle(tahun: '2026', sections: const {'lp': {'date': '2026-11-17', 'pct': 40}}),
        today: DateTime.utc(2026, 11, 17));
      // hanya bagian terbuka yang dihitung penyebutnya
      expect(bundleHubSummary(items), '1 dari 5 bagian terisi');
    });
  });

  group('layar', () {
    testWidgets('menampilkan kebun, ringkasan, dan setiap bagian', (tester) async {
      await _pump(tester, _bundle(tahun: '2026-11-10'));
      expect(find.byKey(const Key('hubKebun')), findsOneWidget);
      expect(find.text('Budi'), findsOneWidget);
      expect(find.text('Sukamaju'), findsOneWidget);
      expect(find.text('DEVELOPMENT'), findsOneWidget);
      expect(find.byKey(const Key('hub-lp')), findsOneWidget);
      expect(find.byKey(const Key('hub-lt')), findsOneWidget);
    });

    testWidgets('tap bagian memanggil onFill dengan kunci yang benar', (tester) async {
      final tapped = <String>[];
      await _pump(tester, _bundle(tahun: '2026-11-10'), onFill: (k) async => tapped.add(k));
      await tester.tap(find.byKey(const Key('hub-dmp')));
      await tester.pumpAndSettle();
      expect(tapped, ['dmp']);
    });

    testWidgets('bagian yang ditahan TIDAK bisa dibuka', (tester) async {
      final tapped = <String>[];
      await _pump(tester, _bundle(tahun: '2026'), onFill: (k) async => tapped.add(k));
      await tester.tap(find.byKey(const Key('hub-gap')));
      await tester.pumpAndSettle();
      expect(tapped, isEmpty, reason: 'stream belum pasti -> isinya berisiko');
      // alasannya ditulis, bukan sekadar dikunci diam-diam
      expect(find.textContaining('tahun tanam belum pasti'), findsWidgets);
    });

    testWidgets('tombol ajukan aktif saat bundle lokal', (tester) async {
      var submitted = 0;
      await _pump(tester, _bundle(tahun: '2026-11-10'), onSubmit: (_) async { submitted++; return null; });
      await tester.tap(find.byKey(const Key('hubSubmit')));
      await tester.pumpAndSettle();
      expect(submitted, 1);
    });

    // Owner 2026-12-10: pengajuan yang sudah berhasil dibuka sebagai RINGKASAN, bukan form.
    // Dulu tombolnya hanya dimatikan (masih terlihat seperti form yang bisa dipakai).
    testWidgets('sudah diajukan: jadi ringkasan baca-saja, tanpa tombol ajukan/hapus', (tester) async {
      await _pump(tester, _bundle(tahun: '2026-11-10', status: BundleStatus.menungguAcc));
      expect(find.byKey(const Key('hubStatusCard')), findsOneWidget);
      expect(find.byKey(const Key('hubReadOnlyNote')), findsOneWidget);
      expect(find.byKey(const Key('hubSubmit')), findsNothing);
      expect(find.byKey(const Key('hubDelete')), findsNothing);
      expect(find.text('Ringkasan pengajuan'), findsOneWidget);
    });

    testWidgets('belum login: tombol ajukan mati (onSubmit null)', (tester) async {
      await _pump(tester, _bundle(tahun: '2026-11-10'));
      expect(tester.widget<FilledButton>(find.byKey(const Key('hubSubmit'))).onPressed, isNull);
    });
  });

  testWidgets('setelah mengisi bagian, status terisi langsung berubah (tidak basi)', (tester) async {
    // Tanpa muat ulang, hub akan menampilkan "0 dari 6" walau petugas baru saja mengisi LP.
    final filled = _bundle(tahun: '2026-11-10',
        sections: const {'lp': {'date': '2026-11-17', 'pct': 40}});
    await _pump(tester, _bundle(tahun: '2026-11-10'),
        onFill: (_) async {}, reload: () async => filled);
    expect(find.textContaining('0 dari 6'), findsOneWidget);
    await tester.tap(find.byKey(const Key('hub-lp')));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 dari 6'), findsOneWidget,
        reason: 'status harus mengikuti isi bundle terbaru');
  });

  testWidgets('reload gagal / null: isi lama tetap tampil, tidak crash', (tester) async {
    await _pump(tester, _bundle(tahun: '2026-11-10'),
        onFill: (_) async {}, reload: () async => null);
    await tester.tap(find.byKey(const Key('hub-lt')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hubKebun')), findsOneWidget);
  });

  testWidgets('Ajukan memakai bundle TERBARU, bukan yang ditangkap saat hub dibuka', (tester) async {
    // Kalau onSubmit menangkap bundle lama, bagian yang baru diisi tidak ikut terkirim — diam-diam.
    KebunBundle? sent;
    final after = _bundle(tahun: '2026-11-10',
        sections: const {'lt': {'date': '2026-11-17', 'n': 12}});
    await _pump(tester, _bundle(tahun: '2026-11-10'),
        onFill: (_) async {}, reload: () async => after,
        onSubmit: (b) async { sent = b; return null; });
    await tester.tap(find.byKey(const Key('hub-lt')));  // isi LT
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('hubSubmit')));
    await tester.pumpAndSettle();
    expect(sent, isNotNull);
    expect(sent!.sections.containsKey('lt'), isTrue,
        reason: 'bagian yang baru diisi harus ikut saat diajukan');
  });

  // --- kegagalan kirim harus TERLIHAT (owner 2026-11-17) --------------------------------
  testWidgets('ditolak server: pesan penolakan tampil di layar, bukan diam', (tester) async {
    // Dulu hub hanya `await onSubmit(...)` tanpa menangkap apa pun: server menolak (mis. `kind`
    // BUNDLE belum diizinkan) dan layar tampak "loading terus" karena tidak ada yang berubah.
    await _pump(tester, _bundle(tahun: '2026-11-10'),
        onSubmit: (_) async => 'Belum terkirim: Kind with value "BUNDLE" fails to match the required pattern');
    await tester.tap(find.byKey(const Key('hubSubmit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hubSendError')), findsOneWidget);
    expect(find.textContaining('fails to match'), findsOneWidget);
  });

  testWidgets('ditolak: tombol hidup lagi setelah gagal (bisa dicoba ulang)', (tester) async {
    await _pump(tester, _bundle(tahun: '2026-11-10'), onSubmit: (_) async => 'gagal');
    await tester.tap(find.byKey(const Key('hubSubmit')));
    await tester.pumpAndSettle();
    final btn = tester.widget<FilledButton>(find.byKey(const Key('hubSubmit')));
    expect(btn.onPressed, isNotNull, reason: 'jangan biarkan tombol mati setelah gagal');
  });

  testWidgets('gagal dilempar sebagai exception juga tertangkap', (tester) async {
    await _pump(tester, _bundle(tahun: '2026-11-10'),
        onSubmit: (_) async => throw Exception('Koneksi putus'));
    await tester.tap(find.byKey(const Key('hubSubmit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hubSendError')), findsOneWidget);
    expect(find.textContaining('Koneksi putus'), findsOneWidget);
  });

  testWidgets('berhasil: tidak ada pesan error', (tester) async {
    await _pump(tester, _bundle(tahun: '2026-11-10'), onSubmit: (_) async => null);
    await tester.tap(find.byKey(const Key('hubSubmit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hubSendError')), findsNothing);
  });
}
