import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coco/data_page.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/offline_map.dart';
import 'package:coco/server.dart' show SessionUser;
import 'package:coco/session.dart' show BootstrapData;

/// Tes pengelola unduhan peta di layar "Data & unduh" (doc 189 blok 4 + permintaan
/// owner 2026-11-23: user bebas memilih paket, ukuran terlihat sebelum mulai).

class MemStore implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async {
    v[o] = s;
  }
}

const me = SessionUser(
  id: 7,
  username: 'wiwin',
  nickname: 'Wiwin',
  roles: ['plantpemandu'],
  kampungId: 'kp1',
);

BootstrapData boot() => BootstrapData(
      userId: me.id,
      fetchedAt: '2026-11-20T02:00:00Z',
      kampung: [
        {'id': 'kp1', 'nama': 'Kampung Satu'},
        {'id': 'kp2', 'nama': 'Kampung Dua'},
      ],
      jenisLahan: const [],
      petani: [
        {'id': 'p1', 'kampung_id': 'kp1', 'latitude': -2.1, 'longitude': 115.2},
        {'id': 'p2', 'kampung_id': 'kp2', 'latitude': -2.3, 'longitude': 115.4},
      ],
      kebun: const [],
    );

Future<void> pump(WidgetTester t, MemStore st, OfflineMapController ctl) async {
  t.view.physicalSize = const Size(1080, 2600);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    home: DataPage(owner: 'u7', store: st, user: me, data: boot(), offlineMap: ctl),
  ));
  await t.pumpAndSettle();
}

/// Ketuk setelah dipastikan terlihat (isi halaman ada di dalam ListView).
Future<void> ketuk(WidgetTester t, String k) async {
  await t.ensureVisible(find.byKey(Key(k)));
  await t.pumpAndSettle();
  await t.tap(find.byKey(Key(k)));
}

/// Gulir sampai blok PETA OFFLINE terbangun (ListView membangun bertahap).
Future<void> kePeta(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    if (find.byKey(const Key('dataMapPaket_0')).evaluate().isNotEmpty) return;
    await t.drag(find.byKey(const Key('dataList')), const Offset(0, -300));
    await t.pumpAndSettle();
  }
}

String? teks(WidgetTester t, String k) {
  final f = find.byKey(Key(k));
  if (f.evaluate().isEmpty) return null;
  final w = t.widget(f);
  return w is Text ? w.data : null;
}

void main() {
  testWidgets('daftar paket: semua area + per kampung, ukuran & pilihan awal terlihat', (t) async {
    final st = MemStore();
    var dipanggil = 0;
    final ctl = OfflineMapController(store: st, userId: me.id, saver: (tile) async {
      dipanggil++;
      return true;
    });
    await pump(t, st, ctl);
    await kePeta(t);

    expect(find.text('Semua area tercover'), findsOneWidget);
    expect(find.text('Kampung Satu'), findsOneWidget);
    expect(find.text('Kampung Dua'), findsOneWidget);
    expect(find.textContaining('sudah tersimpan'), findsNothing, reason: 'belum ada yang diunduh');

    final info = teks(t, 'dataSelInfo') ?? '';
    expect(info, contains('tile'));
    expect(info, contains('Terpilih 1 paket'), reason: 'kampung pengguna terpilih otomatis');
    expect(vOf(t, 'dataMapPaketSize_0'), isNotEmpty);
    expect(dipanggil, 0, reason: 'belum ada unduhan sebelum ditekan');
  });

  testWidgets('pilih semua -> ringkasan 3 paket; kosongkan -> tombol unduh mati', (t) async {
    final st = MemStore();
    final ctl = OfflineMapController(store: st, userId: me.id, saver: (tile) async => true);
    await pump(t, st, ctl);
    await kePeta(t);

    await ketuk(t, 'dataSelAll');
    await t.pumpAndSettle();
    expect(teks(t, 'dataSelInfo') ?? '', contains('Terpilih 3 paket'));

    await ketuk(t, 'dataSelNone');
    await t.pumpAndSettle();
    expect(teks(t, 'dataSelInfo'), 'Belum ada yang dipilih');
    expect(t.widget<FilledButton>(find.byKey(const Key('dataUnduhPick'))).onPressed, isNull);
  });

  testWidgets('unduh terpilih -> tile tersimpan & status paket jadi sudah tersimpan', (t) async {
    final st = MemStore();
    final ubin = <String>{};
    final ctl = OfflineMapController(store: st, userId: me.id, saver: (tile) async {
      ubin.add('${tile.z}/${tile.x}/${tile.y}');
      return true;
    });
    await pump(t, st, ctl);
    await kePeta(t);

    await ketuk(t, 'dataSelAll');
    await t.pumpAndSettle();
    await ketuk(t, 'dataUnduhPick');
    await t.pumpAndSettle();

    expect(ubin.isNotEmpty, isTrue);
    expect(ctl.savedCount, ubin.length);
    expect(vOf(t, 'dataMapPaketSize_0'), 'sudah tersimpan');
    expect(teks(t, 'dataSelInfo') ?? '', contains('0 tile'), reason: 'sisa unduhan habis');
  });
}

/// Nilai teks pada widget berkey (dipakai untuk baris ukuran paket).
String? vOf(WidgetTester t, String k) => teks(t, k);
