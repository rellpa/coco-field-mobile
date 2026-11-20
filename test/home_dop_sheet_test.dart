import 'dart:convert';

import 'package:coco/dop.dart';
import 'package:coco/home_page.dart';
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/server.dart' show SessionUser;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '_geo_fake.dart';

class _Store implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async => v[o] = s;
}

const me = SessionUser(id: 7, username: 'wiwin', nickname: 'Wiwin Kurnia', roles: ['plantpemandu']);
final now = DateTime(2026, 11, 16, 9, 15);

DopTask task(String code, String day, {String act = 'MONEV', String status = 'OPEN',
    List<String> kebun = const ['k1'], String petani = '', String kampung = '', String catatan = ''}) => DopTask(
  id: 'id-$code', code: code, tanggal: day, activityType: act, status: status, assigneeId: me.id,
  kebunIds: kebun, targetPetaniId: petani, targetKampungId: kampung, catatanTugas: catatan,
);

Future<_Store> _pumpHome(WidgetTester tester, List<DopTask> tasks, {Map<String, String> writes = const {}}) async {
  final store = _Store();
  if (tasks.isNotEmpty) await DopStore(store, me.id).writeTasks(tasks, '2026-11-16T01:00:00Z');
  for (final e in writes.entries) {
    store.v[e.key] = e.value;
  }
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: HomePage(owner: 'fx', store: store, user: me, now: now)));
  await tester.pumpAndSettle();
  return store;
}

Future<void> tapTask(WidgetTester tester, String code) async {
  final row = find.byKey(Key('homeTask_$code'));
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

void main() {
  useNoGps();

  testWidgets('beranda: baris task bisa diklik → detail + tombol Kerjakan/Tandai selesai', (tester) async {
    await _pumpHome(tester, [task('DOP-001', '2026-11-16', catatan: 'cek kebun Pak Budi')]);
    expect(find.text('Buka Tugas saya'), findsNothing, reason: 'tak perlu tombol itu lagi');
    await tapTask(tester, 'DOP-001');
    expect(find.byKey(const Key('homeTaskMeta')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('homeTaskMeta'))).data, 'DOP-001');
    expect(find.text('Catatan tugas: cek kebun Pak Budi'), findsOneWidget);
    expect(find.text('Belum mulai'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('homeWork'))).onPressed, isNotNull);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('homeDone'))).onPressed, isNotNull);
    expect(find.byKey(const Key('homeTaskHint')), findsNothing);
  });

  testWidgets('beranda: task Akuisisi → Kerjakan aktif (dikerjakan dari app, bukan diarahkan ke web)',
      (tester) async {
    await _pumpHome(tester, [task('A1', '2026-11-16', act: 'AKUISISI', kebun: const [], petani: 'p1')]);
    await tapTask(tester, 'A1');
    expect(tester.widget<FilledButton>(find.byKey(const Key('homeWork'))).onPressed, isNotNull);
    expect(find.textContaining('lewat web'), findsNothing);
  });

  testWidgets('beranda: task Lainnya → Kerjakan disabled + alasan tertulis', (tester) async {
    await _pumpHome(tester, [task('L1', '2026-11-16', act: 'LAINNYA')]);
    await tapTask(tester, 'L1');
    expect(tester.widget<FilledButton>(find.byKey(const Key('homeWork'))).onPressed, isNull);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('homeDone'))).onPressed, isNotNull);
    expect(tester.widget<Text>(find.byKey(const Key('homeTaskHint'))).data,
        'Aktivitas Lainnya diselesaikan lewat Tandai selesai.');
  });

  testWidgets('beranda: tandai selesai → catatan wajib, offline disimpan di HP', (tester) async {
    final store = await _pumpHome(tester, [task('DOP-002', '2026-11-16')]);
    await tapTask(tester, 'DOP-002');
    await tester.tap(find.byKey(const Key('homeDone')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dopText')), findsOneWidget, reason: 'sheet tandai selesai sama dengan halaman Tugas saya');
    await tester.tap(find.byKey(const Key('dopSend')));
    await tester.pumpAndSettle();
    expect(find.text('Catatan hasil wajib diisi.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('dopText')), 'kebun sudah dicek');
    await tester.tap(find.byKey(const Key('dopSend')));
    await tester.pumpAndSettle();
    final ok = find.byKey(const Key('dopImpactOk'));
    if (ok.evaluate().isNotEmpty) {
      await tester.tap(ok);
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('DOP-002 disimpan di HP'), findsOneWidget);
    expect(jsonDecode(store.v['dopq:7']!), hasLength(1));
  });
}
