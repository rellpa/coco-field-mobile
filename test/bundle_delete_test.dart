// Bug owner 2026-11-19:
//
//   "aku nemu bug untuk hapus draftnya. ini tidak bekerja, dan seharusnya untuk yg statusnya sudah
//    'menunggu review' tidak bisa dihapus karena sudah masuk di Nocobase."
//
// Dua hal yang dikunci di sini:
//   1. Hapus draft modul pada kebun bundel HARUS ikut menghapus bagian itu dari bundel. Dulu hanya
//      draft HP yang dihapus, sedangkan isinya sudah diserap ke bundel (doc 156) — jadi kembali ke
//      hub, bagiannya masih tercentang dan tombolnya terlihat "tidak bekerja".
//   2. Bundel berstatus MENUNGGU_ACC tidak boleh dihapus dari HP: pengajuannya sudah ada di
//      `mobile_submission` dan sedang direview. Bundel DITOLAK / LOKAL tetap boleh dihapus.
import 'dart:typed_data';

import 'package:coco/bundle_hub.dart';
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
  Future<GpsFix> current() async => const GpsFix(2.1559, 117.4986, 4);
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
      ApiResponse(200, {'data': {'id': 'att-1'}});

  @override
  Future<ApiResponse> send(String method, String path,
      {Map<String, String> query = const {}, Object? body, String? token,
      Map<String, String> headers = const {}}) async {
    final rows = switch (path) {
      'master_distribution_item:list' => [
          {'id': 'it-sul', 'kode_item': 'SUL02', 'item_label': 'Bibit SUL 02', 'categoryId': 'c-seed',
            'defaultUnitId': 'u-bibit', 'is_active': true, 'sort_order': 1},
        ],
      'master_distribution_item_category:list' => [
          {'id': 'c-seed', 'category_label': 'Bibit', 'kode_kategori': 'SEED', 'is_active': true},
        ],
      'master_unit:list' => [
          {'id': 'u-bibit', 'unit_label': 'Batang', 'unit_code': 'BTG'},
        ],
      'master_dampingan_activity:list' => [
          {'id': 'a-pangkas', 'activity_label': 'Pangkas', 'activity_code': 'PANGKAS',
            'stream_id': '59283c64-1e8e-4594-b6fc-06d7dca14e6a', 'input_type': 'STATUS', 'sort_order': 1},
        ],
      _ => const <Map<String, dynamic>>[],
    };
    return ApiResponse(200, {'data': rows, 'meta': {'count': rows.length}});
  }
}

KebunBundle _b(String id, {BundleStatus st = BundleStatus.lokal, Map<String, dynamic>? sections}) => KebunBundle(
      localId: id,
      status: st,
      createdAt: '2026-11-18T03:00:00Z',
      sections: sections,
      acquisition: {
        'petani': {'nama': 'Alan Manrunrun Pinzon'},
        'kebun': {'tahun_tanam': '2018', 'kampung': 'Meraang'},
      },
    );

void main() {
  group('bundleCanDelete / bundleDeleteBlocker', () {
    test('LOKAL boleh dihapus', () {
      expect(bundleCanDelete(_b('bd-a')), isTrue);
      expect(bundleDeleteBlocker(_b('bd-a')), isNull);
    });

    test('DITOLAK boleh dihapus — isinya tidak dipakai lagi di server', () {
      expect(bundleCanDelete(_b('bd-b', st: BundleStatus.ditolak)), isTrue);
      expect(bundleDeleteBlocker(_b('bd-b', st: BundleStatus.ditolak)), isNull);
    });

    test('MENUNGGU_ACC TIDAK boleh dihapus, dan alasannya terbaca petugas', () {
      final b = _b('bd-c', st: BundleStatus.menungguAcc);
      expect(bundleCanDelete(b), isFalse);
      expect(bundleDeleteBlocker(b), contains('NocoBase'));
      expect(bundleDeleteBlocker(b)!.toLowerCase(), contains('tidak bisa dihapus'));
    });
  });

  group('bundleRemoveSection', () {
    test('menghapus satu bagian saja, bagian lain tetap', () {
      final b = _b('bd-1', sections: {'lp': {'pct': 40}, 'lt': {'n': 12}});
      expect(bundleRemoveSection(b, 'lt'), isTrue);
      expect(b.sections.containsKey('lt'), isFalse);
      expect(b.sections.containsKey('lp'), isTrue);
      expect(bundleFilledSections(b), ['lp']);
    });

    test('bagian yang tidak ada isinya mengembalikan false', () {
      final b = _b('bd-2');
      expect(bundleRemoveSection(b, 'lt'), isFalse);
      expect(bundleRemoveSection(b, 'zzz'), isFalse, reason: 'kunci tak dikenal tidak disentuh');
    });

    test('tanggal kunjungan ikut dibuang saat bagian terakhir dihapus', () {
      final b = _b('bd-3', sections: {'lt': {'n': 5}, '_tanggal_monev': '2026-11-18'});
      bundleRemoveSection(b, 'lt');
      expect(b.sections.containsKey('_tanggal_monev'), isFalse,
          reason: 'jangan menyisakan kunjungan kosong bertanggal');
    });

    test('tanggal kunjungan TETAP saat masih ada bagian lain', () {
      final b = _b('bd-4', sections: {'lp': {'pct': 10}, 'lt': {'n': 5}, '_tanggal_monev': '2026-11-18'});
      bundleRemoveSection(b, 'lt');
      expect(b.sections['_tanggal_monev'], '2026-11-18');
    });
  });

  group('Hapus draft modul pada kebun bundel', () {
    testWidgets('hapus draft juga menghapus bagian dari bundel', (t) async {
      t.view.physicalSize = const Size(900, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final st = _Store();
      final api = NocoApi(_Srv())..token = 'tok';
      final svc = SubmitService(api: api, store: st, userId: 7);
      await svc.load();
      final bs = BundleStore(store: st, userId: 7);
      await bs.put(_b('bd-del', sections: {'lt': {'date': '2026-11-18', 'n': 40}}));

      await t.pumpWidget(MaterialApp(home: MonevPage(
        store: st,
        user: const SessionUser(id: 7, username: 'pp', roles: ['plantpemandu']),
        kebun: const [
          MonevKebun(id: 'bd-del', label: 'Alan', stream: 'PRESERVATION', streamCurrent: 'PRESERVATION'),
        ],
        gap: null, api: api, submit: svc, picker: _Picker(), evidenceStore: _Ev(),
        now: DateTime.utc(2026, 11, 18, 4), location: _Loc(), mapTiles: false,
        kebunId: 'bd-del', section: 'lt',
      )));
      await t.pumpAndSettle();

      expect(find.byKey(const Key('monevDelete')), findsOneWidget);
      await t.tap(find.byKey(const Key('monevDelete')));
      await t.pumpAndSettle();
      // Konfirmasi wajib ada (owner 2026-11-19) — tanpa ini tidak ada yang dihapus.
      expect(find.byKey(const Key('monevConfirmDelete')), findsOneWidget);
      await t.tap(find.byKey(const Key('monevConfirmDelete')));
      await t.pumpAndSettle();

      final after = (await bs.load()).single;
      expect(after.sections.containsKey('lt'), isFalse,
          reason: 'kalau bagian ini tidak ikut dihapus, hub tetap menampilkannya tercentang '
              'dan tombol hapus terlihat tidak bekerja');
      expect(bundleHubItems(after).singleWhere((i) => i.key == 'lt').filled, isFalse);
    });

    testWidgets('bundel MENUNGGU_ACC: tombol hapus mati dan alasannya tampil', (t) async {
      t.view.physicalSize = const Size(900, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final st = _Store();
      final api = NocoApi(_Srv())..token = 'tok';
      final svc = SubmitService(api: api, store: st, userId: 7);
      await svc.load();
      final bs = BundleStore(store: st, userId: 7);
      await bs.put(_b('bd-acc', st: BundleStatus.menungguAcc,
          sections: {'lt': {'date': '2026-11-18', 'n': 40}}));

      await t.pumpWidget(MaterialApp(home: MonevPage(
        store: st,
        user: const SessionUser(id: 7, username: 'pp', roles: ['plantpemandu']),
        kebun: const [
          MonevKebun(id: 'bd-acc', label: 'Alan', stream: 'PRESERVATION', streamCurrent: 'PRESERVATION'),
        ],
        gap: null, api: api, submit: svc, picker: _Picker(), evidenceStore: _Ev(),
        now: DateTime.utc(2026, 11, 18, 4), location: _Loc(), mapTiles: false,
        kebunId: 'bd-acc', section: 'lt',
      )));
      await t.pumpAndSettle();

      // Tombol TETAP bisa diketuk, tapi yang muncul adalah alasannya — bukan menghapus, dan bukan
      // diam saja. Tombol mati tanpa penjelasan terbaca sebagai "aplikasi rusak" oleh petugas.
      await t.tap(find.byKey(const Key('monevDelete')));
      await t.pumpAndSettle();
      expect(find.text('Tidak bisa dihapus'), findsOneWidget);
      expect(find.textContaining('NocoBase'), findsWidgets);
      expect(find.byKey(const Key('monevConfirmDelete')), findsNothing,
          reason: 'tidak boleh ada tombol Hapus untuk yang sudah masuk NocoBase');
      await t.tap(find.text('Mengerti'));
      await t.pumpAndSettle();

      // Dan isinya tetap utuh.
      final before = (await bs.load()).single;
      expect(before.sections.containsKey('lt'), isTrue);
    });
  });

  group('Hapus draft saat activeSections kosong (kasus nyata owner)', () {
    // Inilah bug yang dilaporkan setelah perbaikan pertama: `_delete` memakai `activeSections`,
    // padahal itu irisan `sections` dengan `monevAvail[stream]`. Kalau irisan itu kosong, tidak ada
    // satu pun kunci yang dihapus dari bundel -> bundel tetap utuh -> "masih belum bisa hapus".
    test('setiap kunci di sections ikut dibersihkan, bukan hanya yang aktif', () {
      final b = _b('bd-mix', sections: {'lp': {'pct': 30}, 'lt': {'n': 8}});
      // Petugas menghapus modul lp; `sections` adalah pilihan mentah.
      expect(bundleRemoveSection(b, 'lp'), isTrue);
      expect(b.sections.containsKey('lp'), isFalse);
      expect(b.sections.containsKey('lt'), isTrue, reason: 'bagian lain tidak boleh ikut hilang');
    });
  });

  group('Hub: tombol hapus kunjungan', () {
    Future<void> pump(WidgetTester t, KebunBundle b, {Future<void> Function(KebunBundle)? onDelete}) =>
        t.pumpWidget(MaterialApp(home: BundleHubPage(
          bundle: b,
          onFill: (_) async {},
          reload: () async => b,
          onDelete: onDelete,
          today: DateTime.utc(2026, 11, 18),
        )));

    testWidgets('bundle LOKAL: bisa dihapus setelah konfirmasi', (t) async {
      KebunBundle? deleted;
      await pump(t, _b('bd-lokal'), onDelete: (b) async => deleted = b);
      await t.pumpAndSettle();

      await t.scrollUntilVisible(find.byKey(const Key('hubDelete')), 200,
          scrollable: find.byType(Scrollable).first);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('hubDelete')), findsOneWidget);
      expect(find.byKey(const Key('hubDeleteBlocker')), findsNothing);

      await t.tap(find.byKey(const Key('hubDelete')));
      await t.pumpAndSettle();
      expect(find.text('Hapus kunjungan ini?'), findsOneWidget);

      await t.tap(find.byKey(const Key('hubConfirmDelete')));
      await t.pumpAndSettle();
      expect(deleted?.localId, 'bd-lokal');
    });

    testWidgets('bundle MENUNGGU_ACC: tombol mati + alasan tampil, tidak bisa dihapus', (t) async {
      KebunBundle? deleted;
      await pump(t, _b('bd-tunggu', st: BundleStatus.menungguAcc),
          onDelete: (b) async => deleted = b);
      await t.pumpAndSettle();

      await t.scrollUntilVisible(find.byKey(const Key('hubDeleteBlocker')), 200,
          scrollable: find.byType(Scrollable).first);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('hubDeleteBlocker')), findsOneWidget);

      await t.tap(find.byKey(const Key('hubDelete')));
      await t.pumpAndSettle();
      expect(deleted, isNull, reason: 'tidak boleh terhapus walaupun diketuk');
      expect(find.text('Hapus kunjungan ini?'), findsNothing);
      expect(find.text('Tidak bisa dihapus'), findsOneWidget,
          reason: 'alasannya harus terbaca, bukan diam saja');
    });

    testWidgets('tanpa onDelete, tombol hapus tidak dirender', (t) async {
      await pump(t, _b('bd-x'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('hubDelete')), findsNothing);
    });
  });
}
