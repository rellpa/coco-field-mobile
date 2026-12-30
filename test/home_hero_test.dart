import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coco/dop.dart';
import 'package:coco/home_page.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/server.dart' show SessionUser;

class MemStore implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async {
    v[o] = s;
  }
}

const me = SessionUser(id: 7, username: 'wiwin', nickname: 'Wiwin Kurnia', roles: ['plantpemandu']);
final now = DateTime(2026, 11, 16, 9, 15);

DopTask task(String id, String code, String day, {String act = 'MONEV', String status = 'OPEN'}) => DopTask(
  id: id,
  code: code,
  tanggal: day,
  activityType: act,
  status: status,
  assigneeId: me.id,
  kebunIds: const ['k1'],
);

Future<void> pumpHome(WidgetTester tester, MemStore store, {SessionUser? user}) async {
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: HomePage(owner: 'fx', store: store, user: user, now: now),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('kartu TASK: ajakan saat cache tugas belum ada', (tester) async {
    await pumpHome(tester, MemStore(), user: me);
    expect(find.text('Daftar Tugas'), findsOneWidget);
    expect(find.text('Data tugas belum tersimpan'), findsOneWidget);
    expect(find.text('Filter & semua tugas'), findsOneWidget);
  });

  testWidgets('kartu TASK: timeline padat — grup hari + hitungan perlu tindakan', (tester) async {
    final store = MemStore();
    await DopStore(store, me.id).writeTasks([
      task('t1', 'DOP-001', '2026-11-16'),
      task('t2', 'SL-002', '2026-11-16', act: 'SL'),
      task('t3', 'DOP-003', '2026-11-16', status: 'DONE_MANUAL'),
      task('t4', 'DOP-004', '2026-11-17'),
    ], '2026-11-16T08:00:00Z');
    await pumpHome(tester, store, user: me);
    expect(find.text('3 perlu tindakan'), findsOneWidget, reason: 'OPEN saja (t1,t2,t4)');
    expect(find.text('HARI INI'), findsOneWidget);
    expect(find.text('BESOK'), findsOneWidget, reason: 'tugas 17 Nov kini ikut tampil di daftar penuh');
    expect(find.text('SELESAI'), findsOneWidget, reason: 'yang selesai hari ini tetap memberi umpan balik');
    expect(find.text('TERLEWAT'), findsNothing);
    expect(find.textContaining('DOP-001'), findsOneWidget);
    expect(find.textContaining('SL-002'), findsOneWidget);
    expect(find.textContaining('DOP-004'), findsOneWidget);
    expect(find.text('Filter & semua tugas'), findsOneWidget);
  });

  testWidgets('kartu TASK: tugas terlewat naik ke grup paling atas + dihitung', (tester) async {
    final store = MemStore();
    await DopStore(store, me.id).writeTasks([
      task('t1', 'DOP-001', '2026-11-16'),
      task('t2', 'DOP-900', '2026-11-10'),
    ], 'at');
    await pumpHome(tester, store, user: me);
    expect(find.text('TERLEWAT'), findsOneWidget);
    expect(find.text('· 1'), findsWidgets, reason: 'hitungan di header grup');
    expect(find.text('2 perlu tindakan'), findsOneWidget);
    // Tugas terlewat tampil sebelum grup Hari ini.
    final terlewat = tester.getTopLeft(find.text('TERLEWAT')).dy;
    final hariIni = tester.getTopLeft(find.text('HARI INI')).dy;
    expect(terlewat, lessThan(hariIni));
  });

  testWidgets('kartu TASK: ikon aksi muncul di setiap tugas yang bisa dikerjakan', (tester) async {
    final store = MemStore();
    await DopStore(store, me.id).writeTasks([
      task('t1', 'DOP-001', '2026-11-16'),
      task('t2', 'DOP-002', '2026-11-16'),
      task('t3', 'DOP-003', '2026-11-17'),
    ], 'at');
    await pumpHome(tester, store, user: me);
    expect(find.byKey(const Key('homeWork_DOP-001')), findsOneWidget);
    expect(find.byKey(const Key('homeWork_DOP-002')), findsOneWidget,
        reason: 'bukan cuma tugas pertama — semua yang bisa dikerjakan');
    expect(find.byKey(const Key('homeWork_DOP-003')), findsNothing,
        reason: 'jadwal besok: aturan dopActionPair belum mengizinkan');
    expect(find.byKey(const Key('homeDone_DOP-001')), findsOneWidget);
    expect(find.byTooltip('Kerjakan'), findsNWidgets(2));
    expect(find.byTooltip('Tandai selesai'), findsNWidgets(2));
    // Baris tetap bisa diketuk ke detail walau ikon aksi ada di kanan (satu baris).
    await tester.tap(find.byKey(const Key('homeTask_DOP-003')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('homeTaskMeta')), findsOneWidget);
  });

  testWidgets('kartu TASK: semua baris hari ini tampil (bukan cuma 2)', (tester) async {
    final store = MemStore();
    await DopStore(store, me.id).writeTasks([
      task('t1', 'DOP-001', '2026-11-16'),
      task('t2', 'DOP-002', '2026-11-16'),
      task('t3', 'DOP-003', '2026-11-16'),
    ], 'at');
    await pumpHome(tester, store, user: me);
    expect(find.text('3 perlu tindakan'), findsOneWidget);
    expect(find.textContaining('DOP-003'), findsOneWidget);
    expect(find.text('Filter & semua tugas'), findsOneWidget);
  });

  testWidgets('beranda: FAB ber-ikon jadi pintu modul; TASK tidak muncul di mode contoh', (tester) async {
    await pumpHome(tester, MemStore());
    expect(find.text('Hari ini'), findsNothing);
    expect(find.text('Akuisisi kebun'), findsNothing, reason: 'kartu MODUL dipindah ke dalam sheet FAB');
    expect(find.byKey(const Key('fabBuatBaru')), findsOneWidget);
    expect(find.byTooltip('Buat data baru'), findsOneWidget, reason: 'FAB tanpa teks, cuma ikon');
    await tester.tap(find.byKey(const Key('fabBuatBaru')));
    await tester.pumpAndSettle();
    expect(find.text('Buat data baru'), findsOneWidget);
    expect(find.text('Akuisisi kebun'), findsOneWidget);
    expect(find.byKey(const Key('menuGap')), findsOneWidget);
    expect(find.byKey(const Key('menuMonev')), findsOneWidget);
    // List ke bawah: baris modul tersusun vertikal (bukan grid 2 kolom).
    final akuisisi = tester.getTopLeft(find.byKey(const Key('menuAkuisisi')));
    final gap = tester.getTopLeft(find.byKey(const Key('menuGap')));
    expect(gap.dy, greaterThan(akuisisi.dy), reason: 'modul kedua ada di bawah modul pertama');
    expect((gap.dx - akuisisi.dx).abs(), lessThan(2), reason: 'rata kiri, bukan di sebelahnya');
  });
}