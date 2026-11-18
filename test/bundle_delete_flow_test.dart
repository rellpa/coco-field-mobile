// Alur nyata yang dilaporkan owner 2026-11-19:
//
//   buka kunjungan bundel → buka modul (mis. Lubang tanam) → ketuk hapus → harus ada konfirmasi →
//   setelah dikonfirmasi, bagian itu benar-benar hilang dari bundel.
//
// Dua bug yang dikunci:
//   1. Tombol hapus di form modul tidak punya konfirmasi sama sekali.
//   2. `_delete` memakai `d.activeSections`, yaitu irisan `sections` dengan `monevAvail[stream]`.
//      Untuk kebun bundel irisan itu bisa kosong, sehingga TIDAK ADA kunci yang dihapus dari bundel
//      dan tombol terasa "tidak bekerja" walaupun draft HP hilang.
import 'dart:typed_data';

import 'package:coco/bundle_send.dart';
import 'package:coco/bundle_store.dart';
import 'package:coco/evidence.dart';
import 'package:coco/main.dart';
import 'package:coco/monev.dart';
import 'package:coco/monev_page.dart';
import 'package:coco/polygon_editor.dart' show GpsFix, LocationSource;
import 'package:coco/server.dart';
import 'package:coco/session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements DraftStore {
  final v = <String, String>{};
  @override
  Future<String?> read(String o) async => v[o];
  @override
  Future<void> write(String o, String s) async => v[o] = s;
}

class _Ev implements EvidenceStore {
  @override
  Future<void> put(String d, EvidenceFile f, Uint8List b) async {}
  @override
  Future<Uint8List?> read(String d, EvidenceFile f) async => null;
  @override
  Future<void> prune(String d, Set<String> keep) async {}
  @override
  Future<void> removeOrphans(Set<String> live) async {}
}

class _Loc implements LocationSource {
  @override
  Future<GpsFix> current() async => const GpsFix(2.15, 117.49, 3);
}

class _Picker implements EvidencePicker {
  @override
  Future<PickedBytes?> camera() async => null;
  @override
  Future<List<PickedBytes>> files({required int max}) async => [];
}

class _Srv implements ApiTransport {
  @override
  Future<ApiResponse> upload(String path,
          {required String filename, required String mime, required List<int> bytes, String? token}) async =>
      ApiResponse(200, {'data': {'id': 'a1'}});

  @override
  Future<ApiResponse> send(String method, String path,
      {Map<String, String> query = const {}, Object? body, String? token,
      Map<String, String> headers = const {}}) async {
    final rows = switch (path) {
      'master_distribution_item:list' => [
          {'id': 'i1', 'kode_item': 'SUL02', 'item_label': 'Bibit', 'categoryId': 'c1',
            'defaultUnitId': 'u1', 'is_active': true, 'sort_order': 1},
        ],
      'master_distribution_item_category:list' => [
          {'id': 'c1', 'category_label': 'Bibit', 'kode_kategori': 'SEED', 'is_active': true},
        ],
      'master_unit:list' => [
          {'id': 'u1', 'unit_label': 'Batang', 'unit_code': 'BTG'},
        ],
      'master_dampingan_activity:list' => [
          {'id': 'a1', 'activity_label': 'Pangkas', 'activity_code': 'PANGKAS',
            'stream_id': '59283c64-1e8e-4594-b6fc-06d7dca14e6a', 'input_type': 'STATUS', 'sort_order': 1},
        ],
      _ => const <Map<String, dynamic>>[],
    };
    return ApiResponse(200, {'data': rows, 'meta': {'count': rows.length}});
  }
}

/// Bundel dengan isi `lt` — persis keadaan setelah "Simpan & kembali" (doc 156).
KebunBundle _b({bool submitted = false}) => KebunBundle(
      localId: 'bd-e2e',
      status: submitted ? BundleStatus.menungguAcc : BundleStatus.lokal,
      createdAt: '2026-11-18T02:00:00Z',
      // `sections` sengaja TIDAK memuat stream yang cocok: ini yang membuat `activeSections`
      // kosong pada kasus nyata, sehingga penghapusan lama tidak menyentuh bundel.
      sections: {'lt': {'date': '2026-11-18', 'n': 12}},
      acquisition: {
        'petani': {'nama': 'Alan Manrunrun Pinzon'},
        'kebun': {'tahun_tanam': '2018', 'kampung': 'Meraang'},
      },
    );

Future<void> _pump(WidgetTester t, _Store st, String kebunId, {int uid = 7}) async {
  t.view.physicalSize = const Size(900, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final api = NocoApi(_Srv())..token = 'tok';
  final svc = SubmitService(api: api, store: st, userId: uid);
  await svc.load();
  await t.pumpWidget(MaterialApp(home: MonevPage(
    store: st,
    user: SessionUser(id: uid, username: 'pp', roles: const ['plantpemandu']),
    kebun: [MonevKebun(id: kebunId, label: 'Alan', stream: 'PRESERVATION', streamCurrent: 'PRESERVATION')],
    gap: null, api: api, submit: svc, picker: _Picker(), evidenceStore: _Ev(),
    now: DateTime.utc(2026, 11, 18, 4), location: _Loc(), mapTiles: false,
    kebunId: kebunId, section: 'lt',
  )));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('hapus dari form modul: konfirmasi muncul, bagian hilang dari bundel', (t) async {
    final st = _Store();
    final bs = BundleStore(store: st, userId: 7);
    await bs.put(_b());
    await _pump(t, st, 'bd-e2e');

    // Bagian awalnya tercatat.
    expect(bundleFilledSections((await bs.load()).single), contains('lt'));

    await t.tap(find.byKey(const Key('monevDelete')));
    await t.pumpAndSettle();

    // (1) Konfirmasi WAJIB ada — dulu tombol langsung menghapus tanpa bertanya.
    expect(find.text('Hapus draft ini?'), findsOneWidget);
    expect(find.byKey(const Key('monevConfirmDelete')), findsOneWidget);

    // Batal → tidak ada yang berubah.
    await t.tap(find.text('Batal'));
    await t.pumpAndSettle();
    expect(bundleFilledSections((await bs.load()).single), contains('lt'),
        reason: 'Batal tidak boleh menghapus apa pun');

    // Konfirmasi → bagian benar-benar hilang dari bundel.
    await t.tap(find.byKey(const Key('monevDelete')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('monevConfirmDelete')));
    await t.pumpAndSettle();

    final after = (await bs.load()).single;
    expect(after.sections.containsKey('lt'), isFalse,
        reason: 'kalau kunci bagian tidak dihapus, kembali ke hub masih tercentang — '
            'inilah keluhan "masih belum bisa hapus"');
    expect(bundleFilledSections(after), isEmpty);
  });

  testWidgets('bundel sudah menunggu review: hapus hanya memberi alasan, tanpa tombol Hapus', (t) async {
    final st = _Store();
    final bs = BundleStore(store: st, userId: 7);
    await bs.put(_b(submitted: true));
    await _pump(t, st, 'bd-e2e');

    await t.tap(find.byKey(const Key('monevDelete')));
    await t.pumpAndSettle();

    expect(find.text('Tidak bisa dihapus'), findsOneWidget);
    expect(find.byKey(const Key('monevConfirmDelete')), findsNothing);
    expect(find.textContaining('NocoBase'), findsWidgets);

    await t.tap(find.text('Mengerti'));
    await t.pumpAndSettle();
    expect(bundleFilledSections((await bs.load()).single), contains('lt'),
        reason: 'sudah masuk NocoBase → tidak boleh berkurang dari HP');
  });

  testWidgets('hanya bagian milik draft ini yang dihapus, bagian lain tetap', (t) async {
    final st = _Store();
    final bs = BundleStore(store: st, userId: 7);
    // Bundle punya DUA bagian: `lt` (yang sedang dibuka/dihapus) dan `gap` (bagian lain).
    await bs.put(KebunBundle(
      localId: 'bd-mix',
      createdAt: '2026-11-18T02:00:00Z',
      sections: {'lt': {'date': '2026-11-18', 'n': 12}, 'gap': {'answers': {'p1': 'r1'}}},
      acquisition: {
        'petani': {'nama': 'Alan'},
        'kebun': {'tahun_tanam': '2018', 'kampung': 'Meraang'},
      },
    ));
    await _pump(t, st, 'bd-mix');

    await t.tap(find.byKey(const Key('monevDelete')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('monevConfirmDelete')));
    await t.pumpAndSettle();

    final after = (await bs.load()).single;
    expect(after.sections.containsKey('lt'), isFalse, reason: 'bagian yang dihapus harus hilang');
    expect(after.sections.containsKey('gap'), isTrue,
        reason: 'bagian lain tidak boleh ikut terhapus — GAP bukan milik modul ini');
  });
}
