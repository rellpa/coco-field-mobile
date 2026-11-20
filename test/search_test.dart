import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:coco/dop.dart';
import 'package:coco/home_page.dart' show HomeItem, HomePage;
import 'package:coco/main.dart' show DraftStore;
import 'package:coco/search_page.dart';
import 'package:coco/server.dart' show SessionUser;
import 'package:coco/session.dart' show BootstrapData;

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

DopTask task(String id, String code, String day, {String act = 'MONEV', List<String> kebun = const ['k1']}) =>
    DopTask(id: id, code: code, tanggal: day, activityType: act, status: 'OPEN', assigneeId: me.id,
        kebunIds: kebun);

BootstrapData boot({List<Map<String, dynamic>> kebun = const [], List<Map<String, dynamic>> petani = const []}) =>
    BootstrapData(userId: me.id, fetchedAt: '2026-10-01T08:00:00Z', kampung: const [], jenisLahan: const [],
        petani: petani, kebun: kebun);

void _view(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Future<void> pumpSearch(WidgetTester tester, MemStore store, {BootstrapData? data,
    Future<void> Function(DopTask)? onOpenTask, void Function(HomeItem)? onOpenItem}) async {
  _view(tester);
  await tester.pumpWidget(MaterialApp(home: SearchPage(
    owner: 'fx', store: store, user: me, data: data, onOpenTask: onOpenTask, onOpenItem: onOpenItem,
  )));
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String q) async {
  await tester.enterText(find.byKey(const Key('searchInput')), q);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('F3: layar Cari menyaring tugas dari cache by kode', (tester) async {
    final store = MemStore();
    await DopStore(store, me.id).writeTasks([
      task('t1', 'DOP-1042', '2026-11-16'),
      task('t2', 'DOP-1043', '2026-11-16'),
    ], '2026-11-16T01:00:00Z');
    await pumpSearch(tester, store);
    expect(find.textContaining('DOP-1042'), findsOneWidget);
    expect(find.textContaining('DOP-1043'), findsOneWidget);
    await _type(tester, 'dop-1042');
    expect(find.byKey(const Key('searchResult_1')), findsOneWidget);
    expect(find.textContaining('DOP-1042'), findsOneWidget);
    expect(find.textContaining('DOP-1043'), findsNothing);
    expect(find.byKey(const Key('searchEmpty')), findsNothing);
  });

  testWidgets('F3: menyaring kebun/petani by nama', (tester) async {
    final store = MemStore();
    final data = boot(
      kebun: [
        {'id': 'KBN-1030', 'label': 'KBN-1030 · Sari'},
        {'id': 'KBN-1012', 'label': 'KBN-1012 · Bonto'},
      ],
      petani: [
        {'id': 'PTN-0231', 'nama_lengkap': 'Sari Dewi'},
        {'id': 'PTN-0189', 'nama_lengkap': 'Siti Aminah'},
      ],
    );
    await pumpSearch(tester, store, data: data);
    await _type(tester, 'sari');
    expect(find.text('Sari Dewi'), findsOneWidget);
    expect(find.textContaining('KBN-1030 · Sari'), findsOneWidget);
    expect(find.text('Siti Aminah'), findsNothing, reason: 'petani tanpa kata kunci disembunyikan');
    expect(find.textContaining('KBN-1012'), findsNothing, reason: 'kebun tanpa kata kunci disembunyikan');
  });

  testWidgets('F3: chip jenis menyaring jenis hasil', (tester) async {
    final store = MemStore();
    await DopStore(store, me.id).writeTasks([task('t1', 'DOP-1', '2026-11-16')], 'at');
    final data = boot(
      kebun: [{'id': 'KBN-1', 'label': 'KBN-1 · Kebun'}],
      petani: [{'id': 'PTN-1', 'nama_lengkap': 'Petani Satu'}],
    );
    await pumpSearch(tester, store, data: data);
    expect(find.text('TUGAS'), findsOneWidget);
    expect(find.text('KEBUN'), findsOneWidget);
    expect(find.text('PETANI'), findsOneWidget);
    await tester.tap(find.byKey(const Key('searchKind_tugas')));
    await tester.pumpAndSettle();
    expect(find.text('TUGAS'), findsOneWidget);
    expect(find.text('KEBUN'), findsNothing);
    expect(find.text('PETANI'), findsNothing);
    expect(find.text('Petani Satu'), findsNothing);
  });

  testWidgets('F3: pencarian + chip jenis menyaring bersamaan', (tester) async {
    final store = MemStore();
    await DopStore(store, me.id).writeTasks([
      task('t1', 'DOP-1042', '2026-11-16', kebun: ['kb-1']),
      task('t2', 'DOP-2000', '2026-11-16', kebun: ['kb-2']),
    ], 'at');
    final data = boot(
      kebun: [{'id': 'kb-1', 'label': 'KB-001 · Budi'}, {'id': 'kb-2', 'label': 'KB-002 · Melati'}],
      petani: [{'id': 'PTN-9', 'nama_lengkap': 'Budi Santoso'}],
    );
    await pumpSearch(tester, store, data: data);
    await _type(tester, 'budi');
    expect(find.textContaining('DOP-1042'), findsOneWidget, reason: 'cocok nama kebun');
    expect(find.text('Budi Santoso'), findsOneWidget, reason: 'cocok nama petani');
    expect(find.textContaining('DOP-2000'), findsNothing);
    await tester.tap(find.byKey(const Key('searchKind_tugas')));
    await tester.pumpAndSettle();
    expect(find.textContaining('DOP-1042'), findsOneWidget);
    expect(find.text('Budi Santoso'), findsNothing, reason: 'chip tugas menyembunyikan petani');
  });

  testWidgets('F3: hasil kosong menampilkan searchEmpty', (tester) async {
    final store = MemStore();
    await DopStore(store, me.id).writeTasks([task('t1', 'DOP-1', '2026-11-16')], 'at');
    await pumpSearch(tester, store);
    await _type(tester, 'tidak-ada-sama-sekali');
    expect(find.byKey(const Key('searchEmpty')), findsOneWidget);
    expect(find.text('Tidak ada yang cocok'), findsOneWidget);
    expect(find.byKey(const Key('searchResult_1')), findsNothing);
    expect(find.byKey(const Key('searchCount')), findsOneWidget);
  });

  testWidgets('F4: ikon homeSearchIcon & bar homeSearchBar membuka layar Cari', (tester) async {
    _view(tester);
    final store = MemStore();
    await tester.pumpWidget(MaterialApp(home: HomePage(owner: 'fx', store: store, user: me, now: now)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('homeSearchIcon')), findsOneWidget);
    expect(find.byKey(const Key('homeSearchBar')), findsOneWidget);

    await tester.tap(find.byKey(const Key('homeSearchIcon')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('searchInput')), findsOneWidget, reason: 'ikon AppBar membuka layar Cari');

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('homeSearchBar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('searchInput')), findsOneWidget, reason: 'bar beranda membuka layar Cari');
  });

  testWidgets('F3: chip jenis terakhir diingat di store (searchflt:<uid>)', (tester) async {
    final store = MemStore();
    final data = boot(kebun: [{'id': 'KBN-1', 'label': 'KBN-1 · Kebun'}]);
    await pumpSearch(tester, store, data: data);
    await tester.tap(find.byKey(const Key('searchKind_kebun')));
    await tester.pumpAndSettle();
    expect(store.v['searchflt:7'], 'kebun');
    // Buka lagi (store sama): chip kebun tetap terpilih.
    await pumpSearch(tester, store, data: data);
    expect(tester.widget<ChoiceChip>(find.byKey(const Key('searchKind_kebun'))).selected, isTrue);
  });

  testWidgets('F3: ketuk hasil memakai jalur baca yang sudah ada (tugas & pengajuan)', (tester) async {
    final store = MemStore();
    await DopStore(store, me.id).writeTasks([task('t1', 'DOP-1042', '2026-11-16')], 'at');
    await store.write('fx', jsonEncode({'drafts': [
      {'petani': 'Hasnah', 'kampung': 'Bonto', 'savedAt': '2026-11-15T02:00:00Z'},
    ]}));
    final openedTask = <String>[];
    final openedItem = <String>[];
    await pumpSearch(tester, store,
        onOpenTask: (t) async {
          openedTask.add(t.code);
        },
        onOpenItem: (i) {
          openedItem.add(i.title);
        });
    await tester.tap(find.byKey(const Key('searchResult_1'))); // grup tugas dulu
    await tester.pumpAndSettle();
    expect(openedTask, ['DOP-1042']);
    await tester.tap(find.byKey(const Key('searchResult_2'))); // lalu pengajuan
    await tester.pumpAndSettle();
    expect(openedItem, ['Akuisisi · Hasnah']);
  });
}
