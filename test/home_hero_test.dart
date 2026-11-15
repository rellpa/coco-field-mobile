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
  testWidgets('kartu Hari ini: ajakan saat cache tugas belum ada', (tester) async {
    await pumpHome(tester, MemStore(), user: me);
    expect(find.text('Hari ini'), findsOneWidget);
    expect(find.text('Data tugas belum tersimpan'), findsOneWidget);
    expect(find.text('Buka Tugas saya'), findsOneWidget);
  });

  testWidgets('kartu Hari ini: hitung tugas hari ini dari cache DOP', (tester) async {
    final store = MemStore();
    await DopStore(store, me.id).writeTasks([
      task('t1', 'DOP-001', '2026-11-16'),
      task('t2', 'SL-002', '2026-11-16', act: 'SL'),
      task('t3', 'DOP-003', '2026-11-16', status: 'DONE_MANUAL'),
      task('t4', 'DOP-004', '2026-11-17'),
    ], '2026-11-16T08:00:00Z');
    await pumpHome(tester, store, user: me);
    expect(find.text('2 tugas'), findsOneWidget, reason: 'hanya OPEN + hari ini');
    expect(find.textContaining('DOP-001'), findsOneWidget);
    expect(find.textContaining('SL-002'), findsOneWidget);
    expect(find.text('Lihat semua · 0 tugas lain'), findsNothing);
    expect(find.text('Buka Tugas saya'), findsOneWidget);
  });

  testWidgets('kartu Hari ini: sisa tugas lain disebut di footer', (tester) async {
    final store = MemStore();
    await DopStore(store, me.id).writeTasks([
      task('t1', 'DOP-001', '2026-11-16'),
      task('t2', 'DOP-002', '2026-11-16'),
      task('t3', 'DOP-003', '2026-11-16'),
    ], 'at');
    await pumpHome(tester, store, user: me);
    expect(find.text('3 tugas'), findsOneWidget);
    expect(find.text('Lihat semua · 1 tugas lain'), findsOneWidget);
  });

  testWidgets('kartu Hari ini tidak muncul di mode contoh (belum login)', (tester) async {
    await pumpHome(tester, MemStore());
    expect(find.text('Hari ini'), findsNothing);
    expect(find.text('Akuisisi kebun'), findsOneWidget);
  });
}